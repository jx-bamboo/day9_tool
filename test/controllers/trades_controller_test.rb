require "test_helper"

class TradesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "trades-test-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    sign_in @user

    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @native = Token.native_for(56)

    @addresses = 3.times.map do
      ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    end
    @from = FromAddress.create!(
      user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore"
    )
  end

  test "new renders" do
    get new_trade_path
    assert_response :success
  end

  test "index renders" do
    get trades_path
    assert_response :success
  end

  test "buy by bnb creates one trade per selected address and enqueues the job" do
    with_password_check(true) do
      assert_difference("Trade.count", 2) do
        assert_enqueued_jobs 1, only: TradeJob do
          post trades_path, params: {
            address_type: "to", address_count: 2,
            token_id: @token.id, side: "buy", amount_mode: "bnb",
            amount: "0.001", execution_password: "password123"
          }
        end
      end
    end

    assert_redirected_to trades_path
    trades = Trade.order(:id).last(2)
    assert_equal @addresses.first(2).map(&:id), trades.map(&:address_record_id)
    assert trades.all?(&:buy?)
    assert trades.all?(&:bnb?)
    assert trades.all? { |t| t.amount == 10**15 }
    assert_equal 1, trades.map(&:batch_id).uniq.size
  end

  test "sell by token quantity stores token base units" do
    with_password_check(true) do
      post trades_path, params: {
        address_type: "to", address_count: 1,
        token_id: @token.id, side: "sell", amount_mode: "token_qty",
        amount: "400", execution_password: "password123"
      }
    end

    assert_redirected_to trades_path
    trade = Trade.order(:id).last
    assert trade.sell?
    assert trade.token_qty?
    assert_equal 400 * 10**18, trade.amount
  end

  test "blank address count selects all addresses" do
    with_password_check(true) do
      assert_difference("Trade.count", 3) do
        post trades_path, params: {
          address_type: "to", address_count: "",
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end
  end

  test "from address type uses distribution addresses" do
    with_password_check(true) do
      post trades_path, params: {
        address_type: "from", address_count: 1,
        token_id: @token.id, side: "buy", amount_mode: "bnb",
        amount: "0.001", execution_password: "password123"
      }
    end

    trade = Trade.order(:id).last
    assert_equal "FromAddress", trade.address_record_type
    assert_equal @from.id, trade.address_record_id
  end

  test "wrong password is rejected" do
    with_password_check(false) do
      assert_no_difference("Trade.count") do
        post trades_path, params: {
          address_type: "to", address_count: 1,
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end

    assert_redirected_to new_trade_path
  end

  test "native token is rejected" do
    with_password_check(true) do
      assert_no_difference("Trade.count") do
        post trades_path, params: {
          address_type: "to", address_count: 1,
          token_id: @native.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end

    assert_redirected_to new_trade_path
  end

  private

  def with_password_check(result)
    original = WalletService.method(:valid_password?)
    WalletService.define_singleton_method(:valid_password?) { |*| result }
    yield
  ensure
    WalletService.define_singleton_method(:valid_password?, original)
  end
end
