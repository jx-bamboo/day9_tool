require "test_helper"

class SwapServiceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  TokenContract = "0x3cf98f15368cb6335ec33cbb22cd5fcd122f7777"
  Recipient     = "0x4A6E744f39ad16bBadb169095A8771B6f001cEfc"

  class FakeClient
    def initialize(amounts_out: nil, amounts_in: nil, balance: 0, allowance: 0)
      @amounts_out = amounts_out
      @amounts_in  = amounts_in
      @balance     = balance
      @allowance   = allowance
    end

    def call(_contract, function, *_args)
      case function
      when "getAmountsOut" then @amounts_out
      when "getAmountsIn"  then @amounts_in
      when "balanceOf"     then @balance
      when "allowance"     then @allowance
      end
    end
  end

  setup do
    @service = SwapService.new(client: FakeClient.new, chain_id: 56)
  end

  test "uses the PancakeSwap V2 router for bsc mainnet" do
    assert_equal "0x10ED43C718714eb63d5aA57B78B54704E256024E", @service.router_address
  end

  test "buy by bnb returns the bnb amount and swapExactETHForTokens calldata" do
    service = SwapService.new(
      client: FakeClient.new(amounts_out: [ 10**15, 30 * 10**18 ]),
      chain_id: 56
    )

    bnb_in, data = service.buy_calldata(TokenContract, 10**15, "bnb", Recipient)

    assert_equal 10**15, bnb_in
    assert data.start_with?("0xb6f9de95")
  end

  test "buy by token quantity quotes the required bnb" do
    service = SwapService.new(
      client: FakeClient.new(amounts_in: [ 2 * 10**15, 400 * 10**18 ]),
      chain_id: 56
    )

    bnb_in, data = service.buy_calldata(TokenContract, 400 * 10**18, "token_qty", Recipient)

    assert_equal 2 * 10**15, bnb_in
    assert data.start_with?("0xb6f9de95")
  end

  test "sell by token quantity uses swapExactTokensForETH calldata" do
    service = SwapService.new(
      client: FakeClient.new(amounts_out: [ 400 * 10**18, 10**15 ]),
      chain_id: 56
    )

    token_in, data = service.sell_calldata(TokenContract, 400 * 10**18, "token_qty", Recipient)

    assert_equal 400 * 10**18, token_in
    assert data.start_with?("0x791ac947")
  end

  test "sell by bnb target quotes the required token amount" do
    service = SwapService.new(
      client: FakeClient.new(amounts_in: [ 400 * 10**18, 10**15 ]),
      chain_id: 56
    )

    token_in, data = service.sell_calldata(TokenContract, 10**15, "bnb", Recipient)

    assert_equal 400 * 10**18, token_in
    assert data.start_with?("0x791ac947")
  end

  test "raises when a sell quote is unavailable" do
    service = SwapService.new(client: FakeClient.new(amounts_in: nil), chain_id: 56)

    assert_raises(ArgumentError) do
      service.sell_calldata(TokenContract, 10**15, "bnb", Recipient)
    end
  end

  test "raises a clear error when the token has no liquidity pair" do
    service = SwapService.new(client: FakeClient.new(amounts_out: nil, amounts_in: nil), chain_id: 56)

    error = assert_raises(ArgumentError) do
      service.buy_calldata(TokenContract, 10**15, "bnb", Recipient)
    end
    assert_match(/交易对/, error.message)

    error = assert_raises(ArgumentError) do
      service.sell_calldata(TokenContract, 10**18, "token_qty", Recipient)
    end
    assert_match(/交易对/, error.message)
  end

  test "defaults to the router of the connected network" do
    assert_equal "0x9Ac64Cc6e4415144C455BD8E4837Fea55603e5c3",
                 SwapService.new(client: FakeClient.new, chain_id: 97).router_address
  end

  test "approve targets the router with max allowance" do
    data = @service.approve_data(TokenContract)

    assert data.start_with?("0x095ea7b3")
    assert_equal (2**256) - 1, data[74, 64].to_i(16)
  end

  test "reads balance and allowance" do
    service = SwapService.new(
      client: FakeClient.new(balance: 123, allowance: 456),
      chain_id: 56
    )

    assert_equal 123, service.balance_of(TokenContract, Recipient)
    assert_equal 456, service.allowance(TokenContract, Recipient)
  end
end
