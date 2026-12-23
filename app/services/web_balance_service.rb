require "net/http"
require "nokogiri"
require "json"
require "uri"
require "bigdecimal"

# 先用 BscScan 网页（Nokogiri 解析）获取余额，失败时由调用方回退到 RPC API
class WebBalanceService
  BASE_URL = "https://bscscan.com".freeze
  USER_AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36".freeze
  OPEN_TIMEOUT = 8
  READ_TIMEOUT = 12

  Result = Struct.new(:ok, :bnb, :balances, :unavailable, :error, keyword_init: true) do
    def ok? = !!ok
  end

  Response = Struct.new(:code, :body, :content_type, keyword_init: true)

  class << self
    def fetch(address, tokens:, base_url: BASE_URL)
      tokens = Array(tokens)

      page = http_get("#{base_url}/address/#{address}")
      if blocked_response?(page)
        return Result.new(ok: false, unavailable: true, error: "BscScan 网页访问被拒绝或无响应（HTTP #{page&.code}）")
      end

      doc = Nokogiri::HTML(page.body.to_s)
      bnb = parse_bnb(doc)

      balances = {}
      if tokens.any?
        holdings = http_get("#{base_url}/tokenholdings?a=#{address}")
        if holdings && holdings.code.to_i == 200 && !blocked_body?(holdings.body)
          balances = parse_token_holdings(holdings.body, tokens)
        end
      end

      if bnb.nil? && balances.empty?
        return Result.new(ok: false, unavailable: true, error: "网页未解析到余额数据")
      end

      Result.new(ok: true, bnb: bnb, balances: balances, unavailable: false)
    rescue StandardError => e
      Result.new(ok: false, unavailable: true, error: "#{e.class}: #{e.message}")
    end

    # ---- 解析方法（便于单独测试） ----

    def parse_bnb(doc)
      candidates = []
      candidates << doc.at_css("#ContentPlaceHolder1_divEthBalance")&.text
      candidates << doc.at_css("#ContentPlaceHolder1_spanEth")&.text
      doc.css("[id*='EthBalance'], [id*='ethBalance']").each { |node| candidates << node.text }

      candidates.compact.each do |text|
        match = text.to_s.tr(",", "").match(/(\d+(?:\.\d+)?)/)
        return BigDecimal(match[1]) if match
      end
      nil
    end

    def parse_token_holdings(data, tokens)
      tokens = Array(tokens)
      text = data.to_s

      entries =
        begin
          extract_entries(JSON.parse(text))
        rescue JSON::ParserError
          extract_entries_from_html(text)
        end

      balances = {}
      entries.each do |entry|
        token = find_token(entry, tokens)
        next unless token

        raw = entry_value(entry, %w[TokenQuantity tokenQuantity quantity balance Balance amount Amount value Value])
        next if raw.blank?

        divisor = entry_value(entry, %w[TokenDivisor tokenDivisor decimals TokenDecimal tokenDecimals divisor]).to_i
        balance = parse_quantity(raw, divisor.zero? ? token.decimals.to_i : divisor)
        balances[token.symbol] = balance if balance
      end
      balances
    end

    private

    def http_get(url)
      uri = URI.parse(url)
      request = Net::HTTP::Get.new(uri)
      request["User-Agent"] = USER_AGENT
      request["Accept"] = "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8"
      request["Accept-Language"] = "en-US,en;q=0.9"

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                 open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(request)
      end

      Response.new(
        code: response.code.to_i,
        body: response.body.to_s,
        content_type: response["content-type"].to_s
      )
    rescue StandardError => e
      Response.new(code: 0, body: "", content_type: "")
    end

    def blocked_response?(response)
      return true if response.nil? || response.code.to_i != 200
      blocked_body?(response.body)
    end

    def blocked_body?(body)
      text = body.to_s
      text.include?("Just a moment") ||
        text.include?("cf-chl") ||
        text.include?("challenge-platform") ||
        text.include?("Attention Required")
    end

    # 递归寻找 token 条目：含 token 符号/地址字段 + 数量字段的 hash
    def extract_entries(obj)
      case obj
      when Hash
        token_entry?(obj) ? [ obj ] : obj.values.flat_map { |value| extract_entries(value) }
      when Array
        direct = obj.select { |item| item.is_a?(Hash) && token_entry?(item) }
        direct.any? ? direct : obj.flat_map { |value| extract_entries(value) }
      else
        []
      end
    end

    def token_entry?(hash)
      keys = hash.keys.map { |key| key.to_s.downcase }
      has_token = keys.any? { |key| key.include?("symbol") || key.include?("address") || key.include?("contract") }
      has_amount = keys.any? { |key| key.include?("quantity") || key.include?("balance") || key.include?("amount") }
      has_token && has_amount
    end

    # 极端情况下接口返回 HTML 时，尽量从表格行解析
    def extract_entries_from_html(html)
      doc = Nokogiri::HTML(html)
      doc.css("tr, li").filter_map do |row|
        link = row.at_css("a[href*='/token/']")
        next unless link

        match = link["href"].to_s.match(%r{/token/(0x[a-fA-F0-9]{40})}i)
        next unless match

        numbers = row.text.tr(",", "").scan(/\d+(?:\.\d+)?/)
        next if numbers.empty?

        { "TokenAddress" => match[1], "TokenQuantity" => numbers.last }
      end
    end

    def find_token(entry, tokens)
      address = entry_value(entry, %w[TokenAddress tokenAddress address contractAddress ContractAddress token_address]).to_s
      symbol  = entry_value(entry, %w[TokenSymbol tokenSymbol symbol Symbol token_symbol]).to_s

      if address.present?
        found = tokens.find { |token| token.contract_address.to_s.downcase == address.downcase }
        return found if found
      end
      return nil if symbol.blank?

      tokens.find { |token| token.symbol.to_s.downcase == symbol.downcase }
    end

    def entry_value(hash, names)
      keys = hash.keys.map(&:to_s)
      names.each do |name|
        exact = keys.find { |key| key.downcase == name.downcase }
        return hash[hash.keys.find { |k| k.to_s == exact }] if exact
      end
      names.each do |name|
        partial = keys.find { |key| key.downcase.include?(name.downcase) }
        return hash[hash.keys.find { |k| k.to_s == partial }] if partial
      end
      nil
    end

    def parse_quantity(raw, decimals)
      text = raw.to_s.strip.delete(",")
      return nil if text.blank?

      if text.include?(".")
        BigDecimal(text)
      else
        BigDecimal(text) / (BigDecimal(10)**decimals.to_i)
      end
    rescue ArgumentError
      nil
    end
  end
end
