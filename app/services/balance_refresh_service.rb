# 刷新单个地址余额：优先网页抓取（BscScan），失败/不完整时回退到 RPC API
class BalanceRefreshService
  MAX_API_RETRIES = 2

  Result = Struct.new(:ok, :source, :web_unavailable, :error, keyword_init: true) do
    def ok? = !!ok
  end

  def initialize(tokens: Token.active)
    @tokens = tokens
  end

  def refresh(record, allow_web: true)
    web_unavailable = false
    web = nil

    if allow_web
      web_result = WebBalanceService.fetch(record.address, tokens: @tokens.bep20)
      if web_result.ok?
        web = web_result
      else
        web_unavailable = true
        Rails.logger.info("[BalanceRefreshService] web failed #{record.address}: #{web_result.error}")
      end
    end

    bnb = web&.bnb
    balances = {}

    @tokens.bep20.each do |token|
      next unless web && web.balances.key?(token.symbol)

      balances[token.symbol] = web.balances[token.symbol].to_s("F")
    end

    missing_bnb = bnb.nil?
    missing_tokens = @tokens.bep20.reject { |token| balances.key?(token.symbol) }

    if missing_bnb || missing_tokens.any?
      begin
        bnb = with_retry { BalanceService.fetch_bnb(record.address) } if missing_bnb
        missing_tokens.each do |token|
          balances[token.symbol] = with_retry { BalanceService.fetch_token(record.address, token) }.to_s("F")
        end
      rescue StandardError => e
        Rails.logger.error("[BalanceRefreshService] api failed #{record.address}: #{e.class}: #{e.message}")
        return Result.new(ok: false, web_unavailable: web_unavailable, error: "#{e.class}: #{e.message}")
      end
    end

    source =
      if web.nil?
        :api
      elsif missing_bnb || missing_tokens.any?
        :mixed
      else
        :web
      end

    record.update!(
      bnb_balance: bnb,
      token_balances: balances,
      balance_checked_at: Time.current
    )

    Result.new(ok: true, source: source, web_unavailable: web_unavailable)
  rescue StandardError => e
    Result.new(ok: false, web_unavailable: web_unavailable, error: "#{e.class}: #{e.message}")
  end

  private

  def with_retry
    attempts = 0
    begin
      yield
    rescue StandardError
      attempts += 1
      sleep(0.3 * attempts)
      retry if attempts <= MAX_API_RETRIES
      raise
    end
  end
end
