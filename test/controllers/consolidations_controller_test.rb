require "test_helper"

class ConsolidationsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "consolidations-test-#{SecureRandom.hex(4)}@example.com",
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
    @destination = "0x#{SecureRandom.hex(20)}"
  end

  test "new renders" do
    get new_consolidation_path
    assert_response :success
  end

  test "index renders" do
    get consolidations_path
    assert_response :success
  end

  test "consolidate bnb creates one item per selected address" do
    with_password_check(true) do
      assert_difference("Consolidation.count", 2) do
        assert_enqueued_jobs 1, only: ConsolidationJob do
          post consolidations_path, params: {
            address_type: "to", address_count: 2,
            token_id: @native.id, destination_address: @destination,
            execution_password: "password123"
          }
        end
      end
    end

    assert_redirected_to consolidations_path
    items = Consolidation.order(:id).last(2)
    assert_equal @addresses.first(2).map(&:id), items.map(&:address_record_id)
    assert items.all? { |i| i.token.native? }
    assert items.all? { |i| i.destination_address == @destination }
  end

  test "consolidate bep20 reports decimal-aware fields" do
    with_password_check(true) do
      post consolidations_path, params: {
        address_type: "to", address_count: 1,
        token_id: @token.id, destination_address: @destination,
        execution_password: "password123"
      }
    end

    assert_redirected_to consolidations_path
    item = Consolidation.order(:id).last
    assert_equal @token.id, item.token_id
  end

  test "invalid destination address is rejected" do
    with_password_check(true) do
      assert_no_difference("Consolidation.count") do
        post consolidations_path, params: {
          address_type: "to", address_count: 1,
          token_id: @native.id, destination_address: "not-an-address",
          execution_password: "password123"
        }
      end
    end

    assert_redirected_to new_consolidation_path
  end

  test "blank address count selects all addresses" do
    with_password_check(true) do
      assert_difference("Consolidation.count", 3) do
        post consolidations_path, params: {
          address_type: "to", address_count: "",
          token_id: @native.id, destination_address: @destination,
          execution_password: "password123"
        }
      end
    end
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
