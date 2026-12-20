require "test_helper"

class BatchProgressTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "batch-progress-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    sign_in @user

    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @from = FromAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    @to1 = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    @to2 = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
  end

  test "submit dispatch redirects to the live batch progress page" do
    with_valid_password do
      assert_enqueued_jobs 1, only: DistributionJob do
        post submit_dispatch_transfers_path, params: {
          from_address_id: @from.id, token_id: @token.id,
          to_address_ids: [ @to1.id, @to2.id ],
          amount_mode: "fixed", fixed_amount: "1",
          execution_password: "password123"
        }
      end
    end

    batch_id = Transfer.order(:id).last.batch_id
    assert_equal 2, Transfer.where(batch_id: batch_id).count
    assert_redirected_to batch_transfers_path(batch_id: batch_id)
  end

  test "transfer batch page renders rows and subscribes to the stream" do
    batch_id = "batch-#{SecureRandom.hex(4)}"
    Transfer.create!(
      user: @user, from_address: @from, to_address: @to1, token: @token,
      batch_id: batch_id, amount: 10**18, status: :pending
    )

    get batch_transfers_path(batch_id: batch_id)

    assert_response :success
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_select "tr[id^='transfer_row_']", count: 1
    assert_select "meta[http-equiv='refresh']"
    assert_select "#batch_summary"
  end

  test "trade batch page renders rows and subscribes to the stream" do
    batch_id = "trade-#{SecureRandom.hex(4)}"
    Trade.create!(
      user: @user, address_record: @to1, token: @token,
      side: :buy, amount_mode: :bnb, amount: 10**15,
      batch_id: batch_id, status: :pending
    )

    get batch_trades_path(batch_id: batch_id)

    assert_response :success
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_select "tr[id^='trade_row_']", count: 1
    assert_select "meta[http-equiv='refresh']"
    assert_select "#trade_batch_summary"
  end

  test "consolidation batch page renders rows and subscribes to the stream" do
    batch_id = "cons-#{SecureRandom.hex(4)}"
    Consolidation.create!(
      user: @user, address_record: @to1, token: @token,
      destination_address: "0x#{SecureRandom.hex(20)}",
      batch_id: batch_id, status: :pending
    )

    get batch_consolidations_path(batch_id: batch_id)

    assert_response :success
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_select "tr[id^='consolidation_row_']", count: 1
    assert_select "meta[http-equiv='refresh']"
    assert_select "#consolidation_batch_summary"
  end

  test "unknown batch redirects to the records page" do
    get batch_transfers_path(batch_id: "missing")
    assert_redirected_to transfers_path

    get batch_trades_path(batch_id: "missing")
    assert_redirected_to trades_path

    get batch_consolidations_path(batch_id: "missing")
    assert_redirected_to consolidations_path
  end

  private

  def with_valid_password
    original = WalletService.method(:valid_password?)
    WalletService.define_singleton_method(:valid_password?) { |*| true }
    yield
  ensure
    WalletService.define_singleton_method(:valid_password?, original)
  end
end
