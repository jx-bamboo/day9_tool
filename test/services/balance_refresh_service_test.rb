require "test_helper"

class BalanceRefreshServiceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "refresh-service-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @address = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")
    @eth_unavailable = EtherscanBalanceService::Result.new(ok: false, unavailable: true, error: "Free API access is not supported for this chain")
  end

  test "uses web balance without calling the api" do
    web = WebBalanceService::Result.new(ok: true, bnb: BigDecimal("1.5"), balances: { "TST" => BigDecimal("2.5") }, unavailable: false)

    api_called = false
    stub_all(web: web, etherscan: @eth_unavailable, bnb: -> { api_called = true }, token: -> { api_called = true }) do
      result = BalanceRefreshService.new.refresh(@address, allow_web: true)

      assert result.ok?
      assert_equal [ :web ], result.sources
    end

    assert_not api_called
    assert_equal BigDecimal("1.5"), @address.reload.bnb_balance
    assert_equal "2.5", @address.token_balances["TST"]
  end

  test "falls back to the api when the web fetch is unavailable" do
    web = WebBalanceService::Result.new(ok: false, unavailable: true, error: "Cloudflare")

    stub_all(web: web, etherscan: @eth_unavailable, bnb: -> { BigDecimal("0.7") }, token: -> { BigDecimal("3") }) do
      result = BalanceRefreshService.new.refresh(@address, allow_web: true)

      assert result.ok?
      assert result.web_unavailable
      assert_equal [ :api ], result.sources
    end

    assert_equal BigDecimal("0.7"), @address.reload.bnb_balance
    assert_equal "3.0", @address.token_balances["TST"]
  end

  test "uses web bnb and api for missing token balances" do
    web = WebBalanceService::Result.new(ok: true, bnb: BigDecimal("0.4"), balances: {}, unavailable: false)

    stub_all(web: web, etherscan: @eth_unavailable, bnb: -> { BigDecimal("99") }, token: -> { BigDecimal("8") }) do
      result = BalanceRefreshService.new.refresh(@address, allow_web: true)

      assert result.ok?
      assert_equal [ :web, :api ], result.sources
    end

    assert_equal BigDecimal("0.4"), @address.reload.bnb_balance
    assert_equal "8.0", @address.token_balances["TST"]
  end

  test "does not overwrite data when the api fails" do
    @address.update!(bnb_balance: BigDecimal("5"), token_balances: { "TST" => "6" })
    web = WebBalanceService::Result.new(ok: false, unavailable: true, error: "Cloudflare")

    stub_all(web: web, etherscan: @eth_unavailable, bnb: -> { raise IOError, "rpc down" }, token: -> { BigDecimal("0") }) do
      result = BalanceRefreshService.new.refresh(@address, allow_web: true)

      assert_not result.ok?
      assert_match(/rpc down/, result.error)
    end

    @address.reload
    assert_equal BigDecimal("5"), @address.bnb_balance
    assert_equal "6", @address.token_balances["TST"]
  end

  test "uses the etherscan api when web is unavailable" do
    web = WebBalanceService::Result.new(ok: false, unavailable: true, error: "Cloudflare")
    etherscan = EtherscanBalanceService::Result.new(
      ok: true, bnb: BigDecimal("0.9"), balances: { "TST" => BigDecimal("7") }, unavailable: false
    )

    api_called = false
    stub_all(web: web, etherscan: etherscan, bnb: -> { api_called = true }, token: -> { api_called = true }) do
      result = BalanceRefreshService.new.refresh(@address, allow_web: true, allow_etherscan: true)

      assert result.ok?
      assert_equal [ :etherscan ], result.sources
    end

    assert_not api_called
    assert_equal BigDecimal("0.9"), @address.reload.bnb_balance
    assert_equal "7.0", @address.token_balances["TST"]
  end

  private

  def stub_all(web:, etherscan:, bnb:, token:)
    orig_web = WebBalanceService.method(:fetch)
    orig_eth = EtherscanBalanceService.method(:fetch)
    orig_bnb = BalanceService.method(:fetch_bnb)
    orig_token = BalanceService.method(:fetch_token)

    WebBalanceService.define_singleton_method(:fetch) { |*_args| web }
    EtherscanBalanceService.define_singleton_method(:fetch) { |*_args| etherscan }
    BalanceService.define_singleton_method(:fetch_bnb) { |*_args| bnb.call }
    BalanceService.define_singleton_method(:fetch_token) { |*_args| token.call }

    # 重试时不要真的 sleep
    BalanceRefreshService.define_singleton_method(:sleep) { |*| nil } if false
    yield
  ensure
    WebBalanceService.define_singleton_method(:fetch, orig_web)
    EtherscanBalanceService.define_singleton_method(:fetch, orig_eth)
    BalanceService.define_singleton_method(:fetch_bnb, orig_bnb)
    BalanceService.define_singleton_method(:fetch_token, orig_token)
  end
end
