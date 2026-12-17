require "test_helper"

class ConsolidationJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  class FakeClient
    attr_reader :sent

    def initialize(gas_price: 50_000_000, balance: 0, token_balance: 0, receipt_status: nil)
      @gas_price      = gas_price
      @balance        = balance
      @token_balance  = token_balance
      @receipt_status = receipt_status
      @sent           = []
    end

    def chain_id = 56
    def eth_gas_price = { "result" => format("0x%x", @gas_price) }
    def get_balance(_address) = @balance
    def get_nonce(_address) = 0
    def eth_estimate_gas(**_params) = { "result" => "0x30d40" }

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
      function == "balanceOf" ? @token_balance : 0
    end
  end

  setup do
    @user = User.create!(
      email: "consolidation-job-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    @native = Token.native_for(56)
    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @to = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    @destination = "0x#{SecureRandom.hex(20)}"
  end

  test "records an address without enough bnb for gas" do
    item = build_item(@native)
    run_job(item, FakeClient.new(balance: 0))

    item.reload
    assert item.failed?
    assert_match(/BNB 余额不足以支付 gas/, item.error_message)
  end

  test "records an address that holds no token" do
    item = build_item(@token)
    run_job(item, FakeClient.new(balance: 10**17, token_balance: 0))

    item.reload
    assert item.failed?
    assert_match(/代币余额为 0/, item.error_message)
  end

  test "records a token address without bnb for gas" do
    item = build_item(@token)
    run_job(item, FakeClient.new(balance: 0, token_balance: 500 * 10**18))

    item.reload
    assert item.failed?
    assert_match(/BNB 余额不足支付 gas/, item.error_message)
  end

  test "confirms a bnb consolidation and records the transferred amount" do
    item   = build_item(@native)
    client = FakeClient.new(balance: 10**17, receipt_status: 1)
    run_job(item, client)

    item.reload
    assert item.confirmed?
    assert item.tx_hash.present?
    assert item.amount.positive?
    assert_equal 1, client.sent.size
  end

  test "marks a reverted consolidation as failed" do
    item   = build_item(@native)
    client = FakeClient.new(balance: 10**17, receipt_status: 0)
    run_job(item, client)

    item.reload
    assert item.failed?
    assert_match(/reverted/, item.error_message)
  end

  private

  def build_item(token)
    Consolidation.create!(
      user: @user, address_record: @to, token: token,
      destination_address: @destination,
      batch_id: SecureRandom.uuid, status: :pending
    )
  end

  def run_job(item, client)
    store = ActiveSupport::Cache::MemoryStore.new
    store.write("consolidate_pwd:#{item.batch_id}", "password123")

    orig_cache   = Rails.method(:cache)
    orig_decrypt = WalletService.method(:decrypt)
    orig_client  = BalanceService.method(:client)

    Rails.define_singleton_method(:cache) { store }
    WalletService.define_singleton_method(:decrypt) { |*| Eth::Key.new }
    BalanceService.define_singleton_method(:client) { client }
    ConsolidationJob.perform_now(item.batch_id, @user.id)
  ensure
    Rails.define_singleton_method(:cache, orig_cache)
    WalletService.define_singleton_method(:decrypt, orig_decrypt)
    BalanceService.define_singleton_method(:client, orig_client)
  end
end
