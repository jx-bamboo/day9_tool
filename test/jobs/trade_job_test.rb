require "test_helper"

class TradeJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  class FakeClient
    attr_reader :sent

    def initialize(gas_price: 50_000_000, balance: 0, quote: 10**18, token_balance: 0, receipt_status: nil)
      @gas_price      = gas_price
      @balance        = balance
      @quote          = quote
      @token_balance  = token_balance
      @receipt_status = receipt_status
      @sent           = []
    end

    def chain_id = 56
    def eth_gas_price = { "result" => format("0x%x", @gas_price) }
    def get_balance(_address) = @balance
    def get_nonce(_address) = 0
    def eth_estimate_gas(**_params) = { "result" => "0x30d40" } # 200_000

    def eth_send_raw_transaction(signed)
      @sent << signed
      { "result" => format("0x%064x", @sent.size) }
    end

    def eth_get_transaction_receipt(_hash)
      return { "result" => nil } unless @receipt_status

      { "result" => {
        "status" => format("0x%x", @receipt_status),
        "blockNumber" => "0x1",
        "blockHash" => "0x#{"cd" * 32}"
      } }
    end

    def call(_contract, function, *_args)
      case function
      when "getAmountsOut", "getAmountsIn" then [ @quote, @quote ]
      when "balanceOf" then @token_balance
      when "allowance" then 0
      else 0
      end
    end
  end

  setup do
    @user = User.create!(
      email: "trade-job-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @to = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
  end

  test "records an address without enough bnb for the buy and gas" do
    trade = build_trade
    run_job(trade, FakeClient.new(balance: 0))

    trade.reload
    assert trade.failed?
    assert_match(/BNB 余额不足/, trade.error_message)
  end

  test "records a keystore that cannot be decrypted with the password" do
    trade = build_trade
    run_job(trade, FakeClient.new, decrypt: ->(*) { raise WalletService::InvalidPassword })

    trade.reload
    assert trade.failed?
    assert_match(/执行密码错误/, trade.error_message)
  end

  test "fails the batch when the cached password has expired" do
    trade = build_trade
    run_job(trade, FakeClient.new, password: nil)

    trade.reload
    assert trade.failed?
    assert_match(/执行密码已过期/, trade.error_message)
  end

  test "records a sell when the address does not hold the token" do
    trade = build_trade(side: :sell, amount_mode: :token_qty)
    run_job(trade, FakeClient.new(token_balance: 0, balance: 10**17))

    trade.reload
    assert trade.failed?
    assert_match(/代币余额不足/, trade.error_message)
  end

  test "confirms a buy when the swap receipt succeeds" do
    trade  = build_trade
    client = FakeClient.new(balance: 10**17, quote: 10**18, receipt_status: 1)
    run_job(trade, client)

    trade.reload
    assert trade.confirmed?
    assert trade.tx_hash.present?
    assert_equal 1, client.sent.size
  end

  test "marks a reverted swap as failed" do
    trade  = build_trade
    client = FakeClient.new(balance: 10**17, quote: 10**18, receipt_status: 0)
    run_job(trade, client)

    trade.reload
    assert trade.failed?
    assert_match(/reverted/, trade.error_message)
  end

  private

  def build_trade(side: :buy, amount_mode: :bnb)
    Trade.create!(
      user: @user, address_record: @to, token: @token,
      side: side, amount_mode: amount_mode, amount: 10**15,
      batch_id: SecureRandom.uuid, status: :pending
    )
  end

  def run_job(trade, client, password: "password123", decrypt: ->(*) { Eth::Key.new })
    store = ActiveSupport::Cache::MemoryStore.new
    store.write("trade_pwd:#{trade.batch_id}", password) if password

    orig_cache   = Rails.method(:cache)
    orig_decrypt = WalletService.method(:decrypt)
    orig_client  = BalanceService.method(:client)

    Rails.define_singleton_method(:cache) { store }
    WalletService.define_singleton_method(:decrypt) { |*args| decrypt.call(*args) }
    BalanceService.define_singleton_method(:client) { client }
    TradeJob.perform_now(trade.batch_id, @user.id)
  ensure
    Rails.define_singleton_method(:cache, orig_cache)
    WalletService.define_singleton_method(:decrypt, orig_decrypt)
    BalanceService.define_singleton_method(:client, orig_client)
  end
end
