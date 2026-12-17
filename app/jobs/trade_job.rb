# 批量交易：通过 PancakeSwap 路由买入 / 卖出 BEP20 代币
class TradeJob < ApplicationJob
  include EthHelpers
  queue_as :default

  GAS_LIMIT_MIN      = 150_000
  GAS_LIMIT_MAX      = 600_000
  GAS_LIMIT_FALLBACK = 250_000
  GAS_ESTIMATE_BUFFER = 1.5
  APPROVE_GAS_LIMIT  = 80_000
  GAS_PRICE_BUFFER   = 1.2
  RECEIPT_TIMEOUT    = 240
  APPROVE_TIMEOUT    = 180

  class EstimateFailed < StandardError; end

  def perform(batch_id, user_id)
    trades = Trade.for_batch(batch_id).pending.to_a
    return if trades.empty?

    password = Rails.cache.read("trade_pwd:#{batch_id}")
    unless password
      return fail_all!(trades, "执行密码已过期，请重新提交")
    end

    user      = User.find_by(id: user_id)
    client    = BalanceService.client
    gas_price = (rpc_int(client.eth_gas_price) * GAS_PRICE_BUFFER).to_i

    AuditService.log!(
      action: "trade_started",
      user: user,
      metadata: {
        batch_id: batch_id, count: trades.size,
        side: trades.first.side, amount_mode: trades.first.amount_mode,
        token: trades.first.token.symbol
      }
    )

    # 1. 解密私钥（解不开的地址单独记录失败）
    keys = {}
    trades.each do |trade|
      begin
        keys[trade.id] = decrypt_key(trade, password)
      rescue => e
        fail_trade!(trade, e.message)
      end
    end
    trades = trades.select { |t| keys[t.id] }

    # 2. 卖出前先授权 router（并行广播所有授权，再统一等确认）
    sells = trades.select(&:sell?)
    if sells.any?
      approve_trades(sells, client, keys, gas_price)
      trades = trades.reject { |t| t.reload.failed? }
    end

    # 3. 广播所有买卖交易
    broadcasted = {}
    trades.each do |trade|
      begin
        trade.update!(status: :broadcasting, broadcasted_at: Time.current)
        hash = broadcast_swap(client, trade, keys[trade.id], gas_price)
        raise "节点未返回交易哈希" if hash.blank?

        trade.update!(tx_hash: hash)
        broadcasted[trade] = hash
        sleep 0.2
      rescue => e
        msg = e.message.to_s
        Rails.logger.error("[TradeJob][swap] trade=#{trade.id} #{e.class}: #{msg}")
        fail_trade!(trade, msg)
      end
    end

    # 4. 统一等待回执
    wait_receipts(client, broadcasted)

    AuditService.log!(
      action: "trade_finished",
      user: user,
      metadata: { batch_id: batch_id, summary: Trade.for_batch(batch_id).group(:status).count }
    )
  ensure
    Rails.cache.delete("trade_pwd:#{batch_id}")
  end

  private

  def approve_trades(sells, client, keys, gas_price)
    pending = {}

    sells.each do |trade|
      begin
        key = keys[trade.id]
        svc = SwapService.new(client: client, chain_id: trade.token.chain_id || 56)
        token_contract = trade.token.contract_address

        token_in = svc.sell_input(token_contract, trade.amount, trade.amount_mode)
        raise "无法获取报价（交易对可能不存在或代币不可交易）" if token_in.to_i <= 0

        balance = svc.balance_of(token_contract, key.address.to_s)
        if balance < token_in
          raise "代币余额不足：当前 #{fmt_units(balance, trade.token.decimals)}，" \
                "本笔需要 #{fmt_units(token_in, trade.token.decimals)}"
        end

        allowed = svc.allowance(token_contract, key.address.to_s)
        next if allowed >= token_in

        bnb_balance = rpc_int(client.get_balance(key.address.to_s))
        need = APPROVE_GAS_LIMIT * gas_price
        if bnb_balance < need
          raise "BNB 余额不足支付 gas：当前 #{fmt_bnb(bnb_balance)} BNB，需要约 #{fmt_bnb(need)} BNB"
        end

        nonce = rpc_int(client.get_nonce(key.address.to_s))
        hash  = build_and_send(
          client, key,
          to: token_contract, value: 0, data: svc.approve_data(token_contract),
          gas_limit: APPROVE_GAS_LIMIT, gas_price: gas_price,
          chain_id: trade.token.chain_id || 56, nonce: nonce
        )
        trade.update!(approve_tx_hash: hash, status: :broadcasting, broadcasted_at: Time.current)
        pending[trade] = hash
        sleep 0.2
      rescue => e
        msg = e.message.to_s
        Rails.logger.error("[TradeJob][approve] trade=#{trade.id} #{e.class}: #{msg}")
        fail_trade!(trade, msg)
      end
    end

    wait_approvals(client, pending)
  end

  def wait_approvals(client, pending_map)
    return if pending_map.empty?

    remaining = pending_map.dup
    deadline  = Time.current + APPROVE_TIMEOUT

    until remaining.empty? || Time.current > deadline
      finished = []
      remaining.each do |trade, hash|
        receipt = fetch_receipt(client, hash)
        next unless receipt

        unless receipt_status(receipt) == 1
          fail_trade!(trade, "授权交易失败（reverted）：tx=#{hash}")
        end
        finished << trade
      end
      finished.each { |trade| remaining.delete(trade) }
      break if remaining.empty?

      sleep 3
    end

    remaining.each do |trade, hash|
      fail_trade!(trade, "等待授权确认超时：tx=#{hash}")
    end
  end

  def broadcast_swap(client, trade, key, gas_price)
    from      = key.address.to_s
    token     = trade.token
    chain_id  = token.chain_id || 56
    svc       = SwapService.new(client: client, chain_id: chain_id)

    if trade.buy?
      bnb_in, data = svc.buy_calldata(token.contract_address, trade.amount, trade.amount_mode, from)
      value = bnb_in
    else
      _token_in, data = svc.sell_calldata(token.contract_address, trade.amount, trade.amount_mode, from)
      value = 0
    end

    gas_limit  = estimate_gas(client, from, svc.router_address, data, value)
    bnb_balance = rpc_int(client.get_balance(from))
    required    = value + (gas_limit * gas_price)
    if bnb_balance < required
      raise "BNB 余额不足（含 gas）：当前 #{fmt_bnb(bnb_balance)} BNB，需要约 #{fmt_bnb(required)} BNB"
    end

    nonce = rpc_int(client.get_nonce(from))
    build_and_send(
      client, key,
      to: svc.router_address, value: value, data: data,
      gas_limit: gas_limit, gas_price: gas_price, chain_id: chain_id, nonce: nonce
    )
  end

  def estimate_gas(client, from, to, data, value)
    raw      = client.eth_estimate_gas(from: from, to: to, data: data, value: value)
    estimate = rpc_int(raw)
    return GAS_LIMIT_FALLBACK if estimate <= 0

    (estimate * GAS_ESTIMATE_BUFFER).ceil.clamp(GAS_LIMIT_MIN, GAS_LIMIT_MAX)
  rescue Eth::Client::RpcError => e
    raise EstimateFailed, "gas 预估失败，交易会 revert：#{e.message}" if e.message.to_s.match?(/revert/i)

    Rails.logger.warn("[TradeJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_FALLBACK
  rescue StandardError => e
    Rails.logger.warn("[TradeJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_FALLBACK
  end

  def wait_receipts(client, pending_map)
    return if pending_map.empty?

    remaining = pending_map.dup
    deadline  = Time.current + RECEIPT_TIMEOUT

    until remaining.empty? || Time.current > deadline
      finished = []
      remaining.each do |trade, hash|
        receipt = fetch_receipt(client, hash)
        next unless receipt

        if receipt_status(receipt) == 1
          trade.update!(status: :confirmed, confirmed_at: Time.current)
        else
          fail_trade!(trade, "链上执行 reverted（tx 已上链但失败）：tx=#{hash}")
        end
        finished << trade
      end
      finished.each { |trade| remaining.delete(trade) }
      break if remaining.empty?

      sleep 3
    end

    remaining.each do |trade, hash|
      fail_trade!(trade, "等待链上确认超时：tx=#{hash}")
    end
  end

  def fail_trade!(trade, reason)
    trade.update!(status: :failed, error_message: reason.to_s[0, 480])
  rescue StandardError => e
    Rails.logger.error("[TradeJob][fail] trade=#{trade.id} #{e.class}: #{e.message}")
  end

  def fail_all!(trades, reason)
    trades.each { |trade| fail_trade!(trade, reason) }
  end
end
