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

  test "new renders with address checkboxes" do
    get new_trade_path

    assert_response :success
    assert_select "input[name='to_address_ids[]'][type='checkbox']", count: 3
  end

  test "index renders" do
    get trades_path
    assert_response :success
  end

  test "index filters by status" do
    Trade.create!(
      user: @user, address_record: @addresses.first, token: @token,
      side: :buy, amount_mode: :bnb, amount: 10**15, batch_id: SecureRandom.uuid, status: :failed
    )

    get trades_path(status: "failed")

    assert_response :success
    assert_match(/failed/, response.body)
  end

  test "buy by bnb creates one trade per selected address and enqueues the job" do
    with_password_check(true) do
      assert_difference("Trade.count", 2) do
        assert_enqueued_jobs 1, only: TradeJob do
          post trades_path, params: {
            address_type: "to", select_mode: "first_n", address_count: 2,
            token_id: @token.id, side: "buy", amount_mode: "bnb",
            amount: "0.001", execution_password: "password123"
          }
        end
      end
    end

    trades = Trade.order(:id).last(2)
    assert_redirected_to batch_trades_path(batch_id: trades.first.batch_id)
    assert_equal @addresses.first(2).map(&:id), trades.map(&:address_record_id)
    assert trades.all?(&:buy?)
    assert trades.all?(&:bnb?)
    assert trades.all? { |t| t.amount == 10**15 }
    assert_equal 1, trades.map(&:batch_id).uniq.size
  end

  test "selected address ids are used when picking addresses" do
    picked = [ @addresses.first.id, @addresses.last.id ]

    with_password_check(true) do
      assert_difference("Trade.count", 2) do
        post trades_path, params: {
          address_type: "to", select_mode: "selected",
          to_address_ids: picked,
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end

    assert_equal picked.sort, Trade.order(:id).last(2).map(&:address_record_id).sort
  end

  test "selected mode without any checked address is rejected" do
    with_password_check(true) do
      assert_no_difference("Trade.count") do
        post trades_path, params: {
          address_type: "to", select_mode: "selected",
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end

    assert_redirected_to new_trade_path
  end

  test "all mode ignores rows left in the request" do
    with_password_check(true) do
      assert_difference("Trade.count", 3) do
        post trades_path, params: {
          address_type: "to", select_mode: "all",
          to_address_ids: [ @addresses.first.id ],
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end
  end

  test "sell by token quantity stores token base units" do
    with_password_check(true) do
      post trades_path, params: {
        address_type: "to", select_mode: "first_n", address_count: 1,
        token_id: @token.id, side: "sell", amount_mode: "token_qty",
        amount: "400", execution_password: "password123"
      }
    end

    trade = Trade.order(:id).last
    assert_redirected_to batch_trades_path(batch_id: trade.batch_id)
    assert trade.sell?
    assert trade.token_qty?
    assert_equal 400 * 10**18, trade.amount
  end

  test "blank address count in first_n mode selects all addresses" do
    with_password_check(true) do
      assert_difference("Trade.count", 3) do
        post trades_path, params: {
          address_type: "to", select_mode: "first_n", address_count: "",
          token_id: @token.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end
  end

  test "from address type uses distribution addresses and their ids" do
    with_password_check(true) do
      post trades_path, params: {
        address_type: "from", select_mode: "selected", from_address_ids: [ @from.id ],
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
          address_type: "to", select_mode: "first_n", address_count: 1,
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
          address_type: "to", select_mode: "first_n", address_count: 1,
          token_id: @native.id, side: "buy", amount_mode: "bnb",
          amount: "0.001", execution_password: "password123"
        }
      end
    end

    assert_redirected_to new_trade_path
  end

  test "address list is paginated 50 per page and keeps cross page selection" do
    other = User.create!(
      email: "trade-page-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    sign_in other

    addresses = (1..55).map do |i|
      ToAddress.create!(user: other, address: format("0x%040x", 1000 + i), keystore: "keystore")
    end

    get new_trade_path
    assert_response :success
    assert_select "input[name='to_address_ids[]'][type='checkbox']", count: 50
    assert_includes response.body, addresses[0].short_address
    assert_not_includes response.body, addresses[50].short_address

    selected = [ addresses[0].id, addresses[1].id ]
    get new_trade_path(page: 2, to_address_ids: selected)

    assert_response :success
    assert_select "input[type='hidden'][name='to_address_ids[]']", count: 2
    assert_select "input[name='to_address_ids[]'][type='checkbox']", count: 5
  end

  test "address type switches the list to distribution addresses" do
    get new_trade_path(address_type: "from")

    assert_response :success
    assert_select "input[name='from_address_ids[]'][type='checkbox']", count: 1
    assert_select "input[name='to_address_ids[]']", count: 0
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
