require "test_helper"

class BalanceRefreshJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "refresh-job-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @a1 = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")
    @a2 = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")
    @web = WebBalanceService::Result.new(ok: false, unavailable: true, error: "Cloudflare 403")
    @eth_unavailable = EtherscanBalanceService::Result.new(ok: false, unavailable: true, error: "Free API access is not supported for this chain")
  end

  test "refreshes the selected addresses and records the api usage" do
    refresh = build_refresh(ids: [ @a1.id, @a2.id ])

    with_api(bnb: ->(_) { BigDecimal("0.5") }, token: ->(_) { BigDecimal("2") }) do
      BalanceRefreshJob.perform_now(refresh.id)
    end

    refresh.reload
    assert refresh.completed?
    assert_equal 2, refresh.total_count
    assert_equal 2, refresh.done_count
    assert_equal 0, refresh.failed_count
    assert_equal 2, refresh.api_count
    assert_equal 0, refresh.web_count
    assert_equal BigDecimal("0.5"), @a1.reload.bnb_balance
    assert_equal "2.0", @a1.token_balances["TST"]
    assert_equal BigDecimal("0.5"), @a2.reload.bnb_balance
    assert AuditLog.exists?(action: "balances_refreshed")
  end

  test "records failed addresses without overwriting their previous balances" do
    @a1.update!(bnb_balance: BigDecimal("9"), token_balances: { "TST" => "9" })
    refresh = build_refresh(ids: [ @a1.id, @a2.id ])

    with_api(
      bnb: ->(address) { address == @a1.address ? raise(IOError, "rpc down") : BigDecimal("0.3") },
      token: ->(_) { BigDecimal("1") }
    ) do
      BalanceRefreshJob.perform_now(refresh.id)
    end

    refresh.reload
    assert refresh.completed?
    assert_equal 2, refresh.done_count
    assert_equal 1, refresh.failed_count
    assert_equal @a1.address, refresh.failures.first["address"]
    assert_match(/rpc down/, refresh.failures.first["error"])
    assert_equal BigDecimal("9"), @a1.reload.bnb_balance
    assert_equal BigDecimal("0.3"), @a2.reload.bnb_balance
  end

  test "uses the etherscan api when the web source fails" do
    refresh = build_refresh(ids: [ @a1.id ])
    eth = EtherscanBalanceService::Result.new(
      ok: true, bnb: BigDecimal("0.2"), balances: { "TST" => BigDecimal("1.5") }, unavailable: false
    )

    orig_web   = WebBalanceService.method(:fetch)
    orig_eth   = EtherscanBalanceService.method(:fetch)
    orig_bnb   = BalanceService.method(:fetch_bnb)
    orig_token = BalanceService.method(:fetch_token)
    web_result = @web

    api_called = false
    WebBalanceService.define_singleton_method(:fetch) { |*_args| web_result }
    EtherscanBalanceService.define_singleton_method(:fetch) { |*_args| eth }
    BalanceService.define_singleton_method(:fetch_bnb) { |*_args| api_called = true; BigDecimal("0") }
    BalanceService.define_singleton_method(:fetch_token) { |*_args| api_called = true; BigDecimal("0") }

    BalanceRefreshJob.perform_now(refresh.id)

    refresh.reload
    assert refresh.completed?
    assert_equal 1, refresh.etherscan_count
    assert_equal 0, refresh.api_count
    assert_not api_called
  ensure
    WebBalanceService.define_singleton_method(:fetch, orig_web)
    EtherscanBalanceService.define_singleton_method(:fetch, orig_eth)
    BalanceService.define_singleton_method(:fetch_bnb, orig_bnb)
    BalanceService.define_singleton_method(:fetch_token, orig_token)
  end

  test "tries the web source once then falls back to the api for the rest of the batch" do
    refresh = build_refresh(ids: [ @a1.id, @a2.id ])
    web_calls = 0
    web_result = @web

    orig_web   = WebBalanceService.method(:fetch)
    orig_eth   = EtherscanBalanceService.method(:fetch)
    orig_bnb   = BalanceService.method(:fetch_bnb)
    orig_token = BalanceService.method(:fetch_token)

    WebBalanceService.define_singleton_method(:fetch) { |*_args| web_calls += 1; web_result }
    EtherscanBalanceService.define_singleton_method(:fetch) { |*_args| @eth_unavailable }
    BalanceService.define_singleton_method(:fetch_bnb) { |_address| BigDecimal("0.1") }
    BalanceService.define_singleton_method(:fetch_token) { |_address, _token| BigDecimal("1") }

    BalanceRefreshJob.perform_now(refresh.id)

    assert_equal 1, web_calls
  ensure
    WebBalanceService.define_singleton_method(:fetch, orig_web)
    EtherscanBalanceService.define_singleton_method(:fetch, orig_eth)
    BalanceService.define_singleton_method(:fetch_bnb, orig_bnb)
    BalanceService.define_singleton_method(:fetch_token, orig_token)
  end

  private

  def build_refresh(ids:)
    @user.balance_refreshes.create!(
      address_type: "to", address_ids: ids, total_count: ids.size, status: :pending
    )
  end

  def with_api(bnb:, token:)
    orig_web   = WebBalanceService.method(:fetch)
    orig_eth   = EtherscanBalanceService.method(:fetch)
    orig_bnb   = BalanceService.method(:fetch_bnb)
    orig_token = BalanceService.method(:fetch_token)

    web_result = @web
    eth_result = @eth_unavailable
    WebBalanceService.define_singleton_method(:fetch) { |*_args| web_result }
    EtherscanBalanceService.define_singleton_method(:fetch) { |*_args| eth_result }
    BalanceService.define_singleton_method(:fetch_bnb) { |address| bnb.call(address) }
    BalanceService.define_singleton_method(:fetch_token) { |_address, _token| token.call(nil) }
    yield
  ensure
    WebBalanceService.define_singleton_method(:fetch, orig_web)
    EtherscanBalanceService.define_singleton_method(:fetch, orig_eth)
    BalanceService.define_singleton_method(:fetch_bnb, orig_bnb)
    BalanceService.define_singleton_method(:fetch_token, orig_token)
  end
end
