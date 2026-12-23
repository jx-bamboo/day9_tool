require "net/http"
require "json"
require "uri"
require "bigdecimal"

# Etherscan V2 多链 API 获取地址 BNB / BEP20 余额（链 ID 由当前 RPC 网络决定）
class EtherscanBalanceService
  BASE_URL = "https://api.etherscan.io/v2/api".freeze
  OPEN_TIMEOUT = 8
  READ_TIMEOUT = 10

  Result = Struct.new(:ok, :bnb, :balances, :unavailable, :error, keyword_init: true) do
    def ok? = !!ok
  end

  class << self
    def api_key
      Rails.application.credentials.dig(:etherscan, :api_key_token)
    end

    def fetch(address, tokens:, chain_id: nil)
      key = api_key
      return Result.new(ok: false, unavailable: true, error: "Etherscan API Key 未配置") if key.blank?

      chain_id ||= BalanceService.client.chain_id
      tokens = Array(tokens)

      bnb_data = request(
        chainid: chain_id, module: "account", action: "balance",
        address: address, tag: "latest", apikey: key
      )
      return failure_from(bnb_data) unless success?(bnb_data)

      bnb = BigDecimal(bnb_data["result"].to_s) / (BigDecimal(10)**18)
      balances = {}

      tokens.each do |token|
        data = request(
          chainid: chain_id, module: "account", action: "tokenbalance",
          contractaddress: token.contract_address, address: address,
          tag: "latest", apikey: key
        )
        return failure_from(data) unless success?(data)

        balances[token.symbol] = BigDecimal(data["result"].to_s) / (BigDecimal(10)**token.decimals.to_i)
      end

      Result.new(ok: true, bnb: bnb, balances: balances, unavailable: false)
    rescue StandardError => e
      Result.new(ok: false, unavailable: true, error: "#{e.class}: #{e.message}")
    end

    private

    def request(params)
      uri = URI(BASE_URL)
      uri.query = URI.encode_www_form(params)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                                 open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(Net::HTTP::Get.new(uri))
      end
      JSON.parse(response.body.to_s)
    rescue StandardError => e
      Rails.logger.warn("[EtherscanBalanceService] #{e.class}: #{e.message}")
      nil
    end

    def success?(data)
      data.is_a?(Hash) && data["status"].to_s == "1"
    end

    def failure_from(data)
      message =
        if data.is_a?(Hash)
          "#{data['message']} #{data['result']}".strip
        else
          "Etherscan API 无响应"
        end
      Result.new(ok: false, unavailable: true, error: message[0, 300])
    end
  end
end
