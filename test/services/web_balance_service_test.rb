require "test_helper"

class WebBalanceServiceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @token = Token.new(
      contract_address: "0x3cf98f15368cb6335ec33cbb22cd5fcd122f7777",
      symbol: "天秤", decimals: 18
    )
  end

  test "parses the BNB balance from the address page" do
    doc = Nokogiri::HTML(<<~HTML)
      <div id="ContentPlaceHolder1_divEthBalance">0.009516 BNB</div>
    HTML

    assert_equal BigDecimal("0.009516"), WebBalanceService.parse_bnb(doc)
  end

  test "returns nil when the BNB balance is missing" do
    doc = Nokogiri::HTML("<div>nothing here</div>")

    assert_nil WebBalanceService.parse_bnb(doc)
  end

  test "parses token holdings json" do
    data = {
      status: "1",
      result: [
        {
          TokenAddress: @token.contract_address,
          TokenSymbol: "天秤",
          TokenQuantity: "1500000000000000000",
          TokenDivisor: "18"
        }
      ]
    }.to_json

    balances = WebBalanceService.parse_token_holdings(data, [ @token ])

    assert_equal BigDecimal("1.5"), balances["天秤"]
  end

  test "parses token holdings json nested in another object" do
    data = { data: { tokenlist: [
      { tokenAddress: @token.contract_address, symbol: "天秤", balance: "2.5" }
    ] } }.to_json

    balances = WebBalanceService.parse_token_holdings(data, [ @token ])

    assert_equal BigDecimal("2.5"), balances["天秤"]
  end

  test "detects cloudflare blocking" do
    responses = {
      /address/ => WebBalanceService::Response.new(code: 403, body: "<title>Just a moment...</title>", content_type: "text/html"),
      /tokenholdings/ => WebBalanceService::Response.new(code: 403, body: "Just a moment", content_type: "text/html")
    }

    stub_http(responses) do
      result = WebBalanceService.fetch("0x#{'1' * 40}", tokens: [ @token ])

      assert_not result.ok?
      assert result.unavailable
    end
  end

  test "combines bnb from the address page with token holdings" do
    responses = {
      /address/ => WebBalanceService::Response.new(
        code: 200,
        body: '<div id="ContentPlaceHolder1_divEthBalance">0.5 BNB</div>',
        content_type: "text/html"
      ),
      /tokenholdings/ => WebBalanceService::Response.new(
        code: 200,
        body: { result: [ { TokenAddress: @token.contract_address, TokenSymbol: "天秤", TokenQuantity: "2000000000000000000", TokenDivisor: "18" } ] }.to_json,
        content_type: "application/json"
      )
    }

    stub_http(responses) do
      result = WebBalanceService.fetch("0x#{'1' * 40}", tokens: [ @token ])

      assert result.ok?
      assert_equal BigDecimal("0.5"), result.bnb
      assert_equal BigDecimal("2"), result.balances["天秤"]
    end
  end

  private

  def stub_http(responses)
    original = WebBalanceService.method(:http_get)
    WebBalanceService.define_singleton_method(:http_get) do |url|
      responses.find { |pattern, _| url.match?(pattern) }&.last ||
        WebBalanceService::Response.new(code: 404, body: "", content_type: "")
    end
    yield
  ensure
    WebBalanceService.define_singleton_method(:http_get, original)
  end
end
