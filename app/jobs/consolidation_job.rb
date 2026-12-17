# 归拢：把多个地址的 BNB 或 BEP20 余额全部转到指定地址
class ConsolidationJob < ApplicationJob
  include EthHelpers
  queue_as :default

  GAS_LIMIT_NATIVE        = 21_000
  GAS_LIMIT_ERC20_MIN     = 120_000
  GAS_LIMIT_ERC20_FALLBACK = 200_000
  GAS_LIMIT_ERC20_MAX     = 500_000
  GAS_ESTIMATE_BUFFER     = 1.5
  GAS_BUFFER_RATIO        = 1.5
  GAS_PRICE_BUFFER        = 1.2
  RECEIPT_TIMEOUT         = 240

  class EstimateFailed < StandardError; end

  def perform(batch_id, user_id)
    items = Consolidation.for_batch(batch_id).pending.to_a
    return if items.empty?

    password = Rails.cache.read("consolidate_pwd:#{batch_id}")
    unless password
      return fail_all!(items, "执行密码已过期，请重新提交")
    end

    user      = User.find_by(id: user_id)
    client    = BalanceService.client
    gas_price = (rpc_int(client.eth_gas_price) * GAS_PRICE_BUFFER).to_i

    AuditService.log!(
      action: "consolidation_started",
      user: user,
      metadata: {
        batch_id: batch_id, count: items.size,
        token: items.first.token.symbol,
        destination: items.first.destination_address
      }
    )

    broadcasted = {}

    items.each do |item|
      begin
        key   = decrypt_key(item, password)
        from  = key.address.to_s
        token = item.token
        chain_id = token.chain_id || 56

        raise "目标地址不能与源地址相同" if from.downcase == item.destination_address.downcase

        if token.native?
          balance = rpc_int(client.get_balance(from))
          reserve = (GAS_LIMIT_NATIVE * gas_price * GAS_BUFFER_RATIO).to_i
          value   = balance - reserve
          raise "BNB 余额不足以支付 gas：当前 #{fmt_bnb(balance)} BNB" if value <= 0

          nonce = rpc_int(client.get_nonce(from))
          item.update!(status: :broadcasting, broadcasted_at: Time.current, amount: value)
          hash = build_and_send(
            client, key,
            to: item.destination_address, value: value, data: "0x",
            gas_limit: GAS_LIMIT_NATIVE, gas_price: gas_price,
            chain_id: chain_id, nonce: nonce
          )
          item.update!(tx_hash: hash)
        else
          svc    = SwapService.new(client: client, chain_id: chain_id)
          amount = svc.balance_of(token.contract_address, from).to_i
          raise "代币余额为 0，无需归拢" if amount <= 0

          data      = erc20_transfer_data(item.destination_address, amount)
          gas_limit = erc20_gas_limit(client, from, token, data)
          bnb_balance = rpc_int(client.get_balance(from))
          need        = (gas_limit * gas_price).to_i
          if bnb_balance < need
            raise "BNB 余额不足支付 gas：当前 #{fmt_bnb(bnb_balance)} BNB，需要约 #{fmt_bnb(need)} BNB"
          end

          nonce = rpc_int(client.get_nonce(from))
          item.update!(status: :broadcasting, broadcasted_at: Time.current, amount: amount)
          hash = build_and_send(
            client, key,
            to: token.contract_address, value: 0, data: data,
            gas_limit: gas_limit, gas_price: gas_price,
            chain_id: chain_id, nonce: nonce
          )
          item.update!(tx_hash: hash)
        end

        broadcasted[item] = item.tx_hash
        sleep 0.2
      rescue => e
        msg = e.message.to_s
        Rails.logger.error("[ConsolidationJob] item=#{item.id} #{e.class}: #{msg}")
        fail_item!(item, msg)
      end
    end

    wait_receipts(client, broadcasted)

    AuditService.log!(
      action: "consolidation_finished",
      user: user,
      metadata: { batch_id: batch_id, summary: Consolidation.for_batch(batch_id).group(:status).count }
    )
  ensure
    Rails.cache.delete("consolidate_pwd:#{batch_id}")
  end

  private

  def erc20_gas_limit(client, from, token, data)
    raw      = client.eth_estimate_gas(from: from, to: token.contract_address, data: data, value: 0)
    estimate = rpc_int(raw)
    return GAS_LIMIT_ERC20_FALLBACK if estimate <= 0

    (estimate * GAS_ESTIMATE_BUFFER).ceil.clamp(GAS_LIMIT_ERC20_MIN, GAS_LIMIT_ERC20_MAX)
  rescue Eth::Client::RpcError => e
    raise EstimateFailed, "gas 预估失败，合约会拒绝该笔转账：#{e.message}" if e.message.to_s.match?(/revert/i)

    Rails.logger.warn("[ConsolidationJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_ERC20_FALLBACK
  rescue StandardError => e
    Rails.logger.warn("[ConsolidationJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_ERC20_FALLBACK
  end

  def wait_receipts(client, pending_map)
    return if pending_map.empty?

    remaining = pending_map.dup
    deadline  = Time.current + RECEIPT_TIMEOUT

    until remaining.empty? || Time.current > deadline
      finished = []
      remaining.each do |item, hash|
        receipt = fetch_receipt(client, hash)
        next unless receipt

        if receipt_status(receipt) == 1
          item.update!(status: :confirmed, confirmed_at: Time.current)
        else
          fail_item!(item, "链上执行 reverted（tx 已上链但失败）：tx=#{hash}")
        end
        finished << item
      end
      finished.each { |item| remaining.delete(item) }
      break if remaining.empty?

      sleep 3
    end

    remaining.each do |item, hash|
      fail_item!(item, "等待链上确认超时：tx=#{hash}")
    end
  end

  def fail_item!(item, reason)
    item.update!(status: :failed, error_message: reason.to_s[0, 480])
  rescue StandardError => e
    Rails.logger.error("[ConsolidationJob][fail] item=#{item.id} #{e.class}: #{e.message}")
  end

  def fail_all!(items, reason)
    items.each { |item| fail_item!(item, reason) }
  end
end
