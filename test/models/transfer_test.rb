require "test_helper"

class TransferTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "transfer-test-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123",
      confirmed_at: Time.current
    )
    @from  = FromAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    @to    = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")
    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "Test", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @transfer = Transfer.create!(
      user: @user, from_address: @from, to_address: @to, token: @token,
      batch_id: SecureRandom.uuid, amount: 10**18, status: :pending
    )
  end

  test "confirming a transfer hides its recipient address immediately" do
    assert_not @to.hidden?

    @transfer.update!(status: :confirmed)

    assert @to.reload.hidden?
  end

  test "a failed transfer keeps the recipient address visible" do
    @transfer.update!(status: :failed)

    assert_not @to.reload.hidden?
  end

  test "an already hidden recipient stays hidden after another confirmation" do
    @to.update!(hidden: true)

    @transfer.update!(status: :confirmed)

    assert @to.reload.hidden?
  end
end
