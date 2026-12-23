# 批量刷新余额（按批次顺序处理，避免并发压垮 RPC，并实时推送进度）
class BalanceRefreshJob < ApplicationJob
  queue_as :default

  BROADCAST_EVERY = 10
  THROTTLE_SECONDS = 0.1
  MAX_FAILURE_RECORDS = 200

  def perform(refresh_id)
    refresh = BalanceRefresh.find(refresh_id)
    return unless refresh.pending? || refresh.running?

    refresh.update!(status: :running, started_at: Time.current)
    broadcast(refresh)

    scope = refresh.scope
    refresh.update!(total_count: scope.count)

    service = BalanceRefreshService.new(tokens: Token.active)
    failures = []
    web_allowed = true
    etherscan_allowed = true

    scope.find_each do |record|
      result = service.refresh(record, allow_web: web_allowed, allow_etherscan: etherscan_allowed)
      web_allowed = false if result.web_unavailable
      etherscan_allowed = false if result.etherscan_unavailable

      if result.ok?
        Array(result.sources).each do |source|
          case source
          when :web then refresh.increment!(:web_count)
          when :etherscan then refresh.increment!(:etherscan_count)
          else refresh.increment!(:api_count)
          end
        end
      else
        refresh.increment!(:failed_count)
        if failures.size < MAX_FAILURE_RECORDS
          failures << { "address" => record.address, "error" => result.error.to_s[0, 200] }
        end
        refresh.update!(failures: failures)
      end

      refresh.increment!(:done_count)
      if (refresh.done_count % BROADCAST_EVERY).zero? || refresh.done_count >= refresh.total_count
        broadcast(refresh)
      end
      sleep(THROTTLE_SECONDS)
    end

    refresh.update!(status: :completed, finished_at: Time.current, failures: failures)
    AuditService.log!(
      action: "balances_refreshed",
      user: refresh.user,
      metadata: {
        address_type: refresh.address_type, total: refresh.total_count,
        done: refresh.done_count, failed: refresh.failed_count,
        web: refresh.web_count, etherscan: refresh.etherscan_count, api: refresh.api_count
      }
    )
    broadcast(refresh)
  rescue StandardError => e
    Rails.logger.error("[BalanceRefreshJob] refresh=#{refresh_id} #{e.class}: #{e.message}")
    if refresh
      refresh.update!(status: :failed, finished_at: Time.current, error_message: e.message.to_s[0, 480])
      broadcast(refresh)
    end
  end

  private

  def broadcast(refresh)
    Turbo::StreamsChannel.broadcast_replace_to(
      "balance_refresh_#{refresh.id}",
      target: "balance_refresh_progress",
      partial: "balance_refreshes/progress",
      locals: { refresh: refresh }
    )
  rescue StandardError => e
    Rails.logger.warn("[BalanceRefreshJob][broadcast] #{e.class}: #{e.message}")
  end
end
