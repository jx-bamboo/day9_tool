require "test_helper"

class EtherscanBalanceServiceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @token = Token.new(
      contract_address: "0x3cf98f15368cb6335ec33cbb22cd5fcd122f7777",
      symbol: "天秤", decimals: 18
    )
  end

  test "parses bnb and token balance from the etherscan api" do
    responses = {
      "balance" => { "status" => "1", "message" => "OK", "result" => "1500000000000000000" },
      "tokenbalance" => { "status" => "1", "message" => "OK", "result" => "2500000000000000000" }
    }

    stub_request(responses) do
      result = EtherscanBalanceService.fetch("0x#{'1' * 40}", tokens: [ @token ], chain_id: 56)

      assert result.ok?
      assert_equal BigDecimal("1.5"), result.bnb
      assert_equal BigDecimal("2.5"), result.balances["天秤"]
    end
  end

  test "marks an unsupported chain as unavailable" do
    responses = {
      "balance" => {
        "status" => "0", "message" => "NOTOK",
        "result" => "Free API access is not supported for this chain."
      }
    }

    stub_request(responses) do
      result = EtherscanBalanceService.fetch("0x#{'1' * 40}", tokens: [ @token ], chain_id: 56)

      assert_not result.ok?
      assert result.unavailable
      assert_match(/not supported/, result.error)
    end
  end

  private

  def stub_request(responses, api_key: "test-key")
    orig_key = EtherscanBalanceService.method(:api_key)
    orig_req = EtherscanBalanceService.method(:request)

    EtherscanBalanceService.define_singleton_method(:api_key) { api_key }
    EtherscanBalanceService.define_singleton_method(:request) do |params|
      responses[params[:action]]
    end
    yield
  ensure
    EtherscanBalanceService.define_singleton_method(:api_key, orig_key)
    EtherscanBalanceService.define_singleton_method(:request, orig_req)
  end
end
