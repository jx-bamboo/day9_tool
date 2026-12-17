# 交易类 Job 共用的 RPC / 打包工具
module EthHelpers
  extend ActiveSupport::Concern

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

  def receipt_status(receipt)
    inner = receipt.is_a?(Hash) && receipt["result"].is_a?(Hash) ? receipt["result"] : receipt
    raw = inner["status"] || inner[:status]
    return 1 if raw.nil?
    raw.is_a?(String) ? raw.to_i(16) : raw.to_i
  end

  # 只返回已上链的回执；未上链返回 nil
  def fetch_receipt(client, tx_hash)
    raw     = client.eth_get_transaction_receipt(tx_hash)
    receipt = raw.is_a?(Hash) ? raw["result"] : raw
    return nil unless receipt.is_a?(Hash)
    return nil unless receipt["blockNumber"].present? || receipt["blockHash"].present?

    receipt
  rescue StandardError => e
    Rails.logger.warn("[EthHelpers][receipt] tx=#{tx_hash} #{e.class}: #{e.message}")
    nil
  end

  def erc20_transfer_data(to_address, amount_wei)
    "0xa9059cbb" \
      "#{to_address.sub(/\A0x/, '').downcase.rjust(64, '0')}" \
      "#{amount_wei.to_i.to_s(16).rjust(64, '0')}"
  end

  def decrypt_key(record, password)
    WalletService.decrypt(record.address_record.keystore, password)
  rescue WalletService::InvalidPassword
    raise "执行密码错误，无法解密该地址私钥"
  end

  def build_and_send(client, key, to:, value:, data:, gas_limit:, gas_price:, chain_id:, nonce:)
    tx = Eth::Tx.new(
      from:      key.address.to_s,
      to:        to,
      value:     value.to_i,
      data:      data,
      gas_limit: gas_limit,
      gas_price: gas_price,
      nonce:     nonce,
      chain_id:  chain_id
    )
    tx.sign(key)
    signed = "0x#{tx.encoded.unpack1('H*')}"

    begin
      rpc_hex(client.eth_send_raw_transaction(signed))
    rescue Eth::Client::RpcError => e
      # 同一笔交易重复提交不算失败
      raise unless e.message.to_s.match?(/already known|known transaction|already imported/i)

      "0x#{Eth::Util.bin_to_hex(Eth::Util.keccak256(tx.encoded))}"
    end
  end

  def fmt_bnb(wei)
    (BigDecimal(wei.to_s) / BigDecimal("1e18")).round(8).to_s("F")
  end

  def fmt_units(wei, decimals)
    (BigDecimal(wei.to_s) / (BigDecimal(10)**decimals.to_i)).round(8).to_s("F")
  end
end
