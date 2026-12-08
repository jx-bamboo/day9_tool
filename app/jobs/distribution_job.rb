class DistributionJob < ApplicationJob
  queue_as :default

  GAS_LIMIT_NATIVE = 21_000

  # BEP-20 不能写死 gas limit：带税 / 自动兑换 / 首次写入接收方余额槽的合约，
  # 单笔 transfer 实际需要 90k+ gas。gas 不够时合约内部调用（如 PancakeSwap
  # swap）会 out-of-gas，整笔交易 revert —— BscScan 上看到的就是
  # "execution reverted / Unable to locate corresponding Transfer Event Logs"。
  # 因此改为逐笔 eth_estimateGas + 缓冲，固定值只作为估算失败时的兜底。
  GAS_LIMIT_ERC20_MIN      = 120_000
  GAS_LIMIT_ERC20_FALLBACK = 200_000
  GAS_LIMIT_ERC20_MAX      = 500_000
  GAS_ESTIMATE_BUFFER      = 1.5

  GAS_BUFFER_RATIO = 1.5
  RECEIPT_TIMEOUT  = 120

  # eth_estimateGas 阶段就 revert：说明这笔交易上链也一定失败
  class EstimateFailed < StandardError; end

  def perform(batch_id, user_id)
    transfers = Transfer.for_batch(batch_id).pending.to_a
    return if transfers.empty?

    from_address = transfers.first.from_address
    token        = transfers.first.token
    user         = User.find_by(id: user_id)

    # 1. 密码检查
    password = Rails.cache.read("dispatch_pwd:#{batch_id}")
    unless password
      return fail_all!(transfers, "执行密码已过期，请重新提交")
    end

    # 2. 解密私钥
    key = begin
      WalletService.decrypt(from_address.keystore, password)
    rescue WalletService::InvalidPassword
      return fail_all!(transfers, "执行密码错误")
    end

    # 3. 余额预检查
    client    = BalanceService.client
    gas_price = rpc_int(client.eth_gas_price)

    check = check_balance(client, from_address, token, transfers, gas_price)
    unless check[:ok]
      return fail_all!(transfers, check[:reason])
    end

    AuditService.log!(
      action: "dispatch_started",
      user: user,
      auditable: from_address,
      metadata: { batch_id: batch_id, count: transfers.count, token: token.symbol, gas_price: gas_price }
    )

    # ========================================================
    # 阶段一：批量广播所有交易（尽快塞进 mempool）
    # ========================================================
    nonce         = rpc_int(client.get_nonce(from_address.address))
    halted_reason = nil
    broadcasted   = []   # [[transfer, tx_hash], ...]

    transfers.each do |transfer|
      if halted_reason
        transfer.update!(status: :failed, error_message: "批次已中止：#{halted_reason}")
        next
      end

      while Rails.cache.read("dispatch_paused:#{batch_id}")
        sleep 2
      end

      begin
        transfer.update!(status: :broadcasting, broadcasted_at: Time.current)

        tx_hash = broadcast_one(client, key, transfer, nonce, gas_price)
        raise "节点未返回交易哈希" if tx_hash.blank?

        nonce += 1
        transfer.update!(tx_hash: tx_hash)
        broadcasted << [ transfer, tx_hash ]

        # 广播间隔 200ms，避免瞬时打爆 RPC 限流
        sleep 0.2

      rescue => e
        msg = e.message.to_s
        Rails.logger.error("[DistributionJob][broadcast] transfer=#{transfer.id} #{e.class}: #{msg}")
        transfer.update!(status: :failed, error_message: "广播失败：#{msg[0, 480]}")

        # 致命错误（余额不足、nonce 异常）→ 剩余全部中止
        halted_reason = msg[0, 200] if fatal_error?(msg)
      end
    end

    # ========================================================
    # 阶段二：统一等待回执（并发轮询）
    # ========================================================
    # 所有交易已在 mempool 里排队，这里只是等确认
    # 用简单的时间片轮询，每轮检查所有 pending 的 tx
    pending_map = broadcasted.to_h { |transfer, tx_hash| [ tx_hash, transfer ] }
    deadline    = Time.current + RECEIPT_TIMEOUT

    until pending_map.empty? || Time.current > deadline
      still_pending = {}

      pending_map.each do |tx_hash, transfer|
        begin
          raw     = client.eth_get_transaction_receipt(tx_hash)
          receipt = raw.is_a?(Hash) ? raw["result"] : raw

          if receipt.is_a?(Hash) && (receipt["blockNumber"].present? || receipt["blockHash"].present?)
            if receipt_status(receipt) == 1
              transfer.update!(status: :confirmed, confirmed_at: Time.current)
            else
              transfer.update!(
                status: :failed,
                error_message: "链上执行 reverted（gas 不足或合约限制，已扣 gas）：tx=#{tx_hash}"
              )
            end
          else
            still_pending[tx_hash] = transfer
          end
        rescue => e
          Rails.logger.warn("[DistributionJob][receipt] tx=#{tx_hash} #{e.class}: #{e.message}")
          still_pending[tx_hash] = transfer   # 单次查询失败不算超时，下一轮再试
        end
      end

      pending_map = still_pending
      break if pending_map.empty?
      sleep 3
    end

    # 超时未确认的，标记 failed
    pending_map.each do |tx_hash, transfer|
      transfer.update!(
        status: :failed,
        error_message: "等待链上确认超时（#{RECEIPT_TIMEOUT}s）：tx=#{tx_hash[0, 12]}…"
      )
    end

    AuditService.log!(
      action: "dispatch_finished",
      user: user,
      auditable: from_address,
      metadata: { batch_id: batch_id, summary: Transfer.batch_summary(batch_id) }
    )
  ensure
    Rails.cache.delete("dispatch_pwd:#{batch_id}")
    Rails.cache.delete("dispatch_paused:#{batch_id}")
  end

  private

  # ========== RPC 返回值统一提取 ==========
  def rpc_hex(raw)
    raw.is_a?(Hash) ? (raw["result"] || raw[:result]) : raw
  end

  def rpc_int(raw)
    hex = rpc_hex(raw)
    return 0 if hex.nil?
    hex.is_a?(String) ? hex.to_i(16) : hex.to_i
  end

  # ========== 余额预检查 ==========
  def check_balance(client, from_address, token, transfers, gas_price)
    bnb_wei = rpc_int(client.get_balance(from_address.address))

    # 用兜底 gas 上限估算 BNB 需求，宁可比实际需要多一点
    per_tx_gas   = token.native? ? GAS_LIMIT_NATIVE : GAS_LIMIT_ERC20_FALLBACK
    total_gas    = per_tx_gas * transfers.count
    gas_cost_wei = (total_gas * gas_price * GAS_BUFFER_RATIO).to_i

    required_wei =
      if token.native?
        gas_cost_wei + transfers.sum(&:amount).to_i
      else
        gas_cost_wei
      end

    if bnb_wei < required_wei
      return {
        ok: false,
        reason: "分发地址 BNB 余额不足：当前 #{fmt_bnb(bnb_wei)} BNB，" \
                "需要约 #{fmt_bnb(required_wei)} BNB（转账金额 + gas 及缓冲）"
      }
    end

    # BEP-20：再校验代币余额，避免整批交易在链上 revert 白烧 gas
    unless token.native?
      check = check_token_balance(from_address, token, transfers)
      return check unless check[:ok]
    end

    { ok: true }
  end

  def check_token_balance(from_address, token, transfers)
    need_wei = transfers.sum { |t| t.amount.to_i }

    have_wei =
      begin
        (BalanceService.fetch_token(from_address.address, token) * token.decimals_factor).to_i
      rescue StandardError => e
        Rails.logger.warn("[DistributionJob][balance] #{token.symbol} 余额查询失败：#{e.class}: #{e.message}")
        return { ok: true }   # 查询失败不阻塞分发，交给链上结果
      end

    return { ok: true } if have_wei >= need_wei

    {
      ok: false,
      reason: "分发地址 #{token.symbol} 余额不足：当前 #{fmt_units(have_wei, token.decimals)} #{token.symbol}，" \
              "本批需要 #{fmt_units(need_wei, token.decimals)} #{token.symbol}"
    }
  end

  # ========== 广播单笔 ==========
  def broadcast_one(client, key, transfer, nonce, gas_price)
    chain_id = transfer.token.chain_id || 56
    from     = key.address.to_s

    tx =
      if transfer.token.native?
        Eth::Tx.new(
          from:      from,
          to:        transfer.to_address.address,
          value:     transfer.amount.to_i,
          data:      "0x",
          gas_limit: GAS_LIMIT_NATIVE,
          gas_price: gas_price,
          nonce:     nonce,
          chain_id:  chain_id
        )
      else
        data = erc20_transfer_data(transfer.to_address.address, transfer.amount.to_i)

        Eth::Tx.new(
          from:      from,
          to:        transfer.token.contract_address,
          value:     0,
          data:      data,
          gas_limit: erc20_gas_limit(client, from, transfer.token, data),
          gas_price: gas_price,
          nonce:     nonce,
          chain_id:  chain_id
        )
      end

    tx.sign(key)
    signed_hex = "0x#{tx.encoded.unpack1('H*')}"

    begin
      rpc_hex(client.eth_send_raw_transaction(signed_hex))
    rescue Eth::Client::RpcError => e
      # 同一笔交易重复提交（重试时上一笔其实已进 mempool）不算失败
      raise unless e.message.to_s.match?(/already known|known transaction|already imported/i)

      "0x#{Eth::Util.bin_to_hex(Eth::Util.keccak256(tx.encoded))}"
    end
  end

  # 逐笔估算 BEP-20 转账 gas，并留足缓冲。
  # 这一步同时能在广播前发现「注定 revert」的交易（余额不足、被限制等）。
  def erc20_gas_limit(client, from, token, data)
    raw      = client.eth_estimate_gas(from: from, to: token.contract_address, data: data, value: 0)
    estimate = rpc_int(raw)

    return GAS_LIMIT_ERC20_FALLBACK if estimate <= 0

    (estimate * GAS_ESTIMATE_BUFFER).ceil.clamp(GAS_LIMIT_ERC20_MIN, GAS_LIMIT_ERC20_MAX)
  rescue Eth::Client::RpcError => e
    raise EstimateFailed, "gas 预估失败，合约会拒绝该笔转账（余额不足 / 被限制）：#{e.message}" if e.message.to_s.match?(/revert/i)

    Rails.logger.warn("[DistributionJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_ERC20_FALLBACK
  rescue StandardError => e
    Rails.logger.warn("[DistributionJob][estimate] #{e.class}: #{e.message}")
    GAS_LIMIT_ERC20_FALLBACK
  end

  def erc20_transfer_data(to_address, amount_wei)
    "0xa9059cbb" \
      "#{to_address.sub(/\A0x/, '').downcase.rjust(64, '0')}" \
      "#{amount_wei.to_i.to_s(16).rjust(64, '0')}"
  end

  # ========== 回执轮询 ==========
  def wait_for_receipt(client, tx_hash, timeout = 120)
    deadline = Time.current + timeout
    while Time.current < deadline
      raw = client.eth_get_transaction_receipt(tx_hash)

      # ★ 提取内层 result（交易未上链时 result 是 nil）
      receipt = raw.is_a?(Hash) ? raw["result"] : raw

      if receipt.is_a?(Hash) && (receipt["blockNumber"].present? || receipt["blockHash"].present?)
        return receipt
      end

      sleep 3
    end
    nil
  end

  def receipt_present?(receipt)
    return false if receipt.nil?
    if receipt.respond_to?(:block_number)
      receipt.block_number.present?
    elsif receipt.is_a?(Hash)
      (receipt["blockNumber"] || receipt[:blockNumber]).present?
    else
      true
    end
  end

  def receipt_status(receipt)
    # receipt 可能是内层 Hash 或外层包装，兼容处理
    inner = receipt.is_a?(Hash) && receipt["result"].is_a?(Hash) ? receipt["result"] : receipt
    raw = inner["status"] || inner[:status]
    return 1 if raw.nil?
    raw.is_a?(String) ? raw.to_i(16) : raw.to_i
  end

  # ========== 致命错误判断 ==========
  def fatal_error?(msg)
    msg.match?(/insufficient funds|nonce too low|replacement transaction underpriced|intrinsic gas too low/i)
  end

  # ========== 工具 ==========
  def fail_all!(transfers, reason)
    transfers.each { |t| t.update!(status: :failed, error_message: reason) }
    Rails.logger.warn("[DistributionJob] batch failed: #{reason}")
  end

  def fmt_bnb(wei)
    (BigDecimal(wei.to_s) / BigDecimal("1e18")).round(6).to_s("F")
  end

  def fmt_units(wei, decimals)
    (BigDecimal(wei.to_s) / (BigDecimal(10)**decimals.to_i)).round(8).to_s("F")
  end
end
