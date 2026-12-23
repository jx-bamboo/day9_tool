require "test_helper"

class BalanceBackupControllersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "balance-test-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    sign_in @user

    @token = Token.create!(
      user_id: @user.id, contract_address: "0x#{SecureRandom.hex(20)}",
      name: "天秤", symbol: "TST", decimals: 18, chain_id: 56, token_type: :bep20
    )
    @to = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
    @from = FromAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", keystore: "keystore")
  end

  test "refreshing to addresses queues a batch and redirects to progress" do
    assert_difference("BalanceRefresh.count", 1) do
      assert_enqueued_jobs 1, only: BalanceRefreshJob do
        post refresh_balances_to_addresses_path
      end
    end

    refresh = BalanceRefresh.order(:id).last
    assert_equal "to", refresh.address_type
    assert_equal 1, refresh.total_count
    assert_redirected_to balance_refresh_path(refresh)
  end

  test "refreshing from a single address stores the selected ids" do
    post refresh_balances_from_addresses_path(ids: [ @from.id ])

    refresh = BalanceRefresh.order(:id).last
    assert_equal "from", refresh.address_type
    assert_equal [ @from.id ], refresh.address_ids
    assert_equal 1, refresh.total_count
    assert_redirected_to balance_refresh_path(refresh)
  end

  test "refreshing ignores other users addresses" do
    other = User.create!(
      email: "balance-other-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    ToAddress.create!(user: other, address: "0x#{SecureRandom.hex(20)}")

    post refresh_balances_to_addresses_path

    assert_equal 1, BalanceRefresh.order(:id).last.total_count
  end

  test "refresh progress page renders and auto refreshes while running" do
    refresh = @user.balance_refreshes.create!(address_type: "to", total_count: 5, done_count: 2, status: :running)

    get balance_refresh_path(refresh)

    assert_response :success
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_select "meta[http-equiv='refresh']"
    assert_match(%r{2 / 5}, response.body)
  end

  test "refresh progress page shows failures" do
    refresh = @user.balance_refreshes.create!(
      address_type: "to", total_count: 1, done_count: 1, failed_count: 1, status: :completed,
      failures: [ { "address" => @to.address, "error" => "rpc down" } ]
    )

    get balance_refresh_path(refresh)

    assert_response :success
    assert_select "meta[http-equiv='refresh']", count: 0
    assert_includes response.body, @to.address
    assert_includes response.body, "rpc down"
  end

  test "starting a keystore backup queues a job and redirects to progress" do
    assert_difference("KeystoreBackup.count", 1) do
      assert_enqueued_jobs 1, only: KeystoreBackupJob do
        post backup_keystore_to_addresses_path, params: { execution_password: "password123" }
      end
    end

    backup = KeystoreBackup.order(:id).last
    assert_equal "to", backup.address_type
    assert_equal 1, backup.total_count
    assert_redirected_to keystore_backup_path(backup)
  end

  test "keystore backup progress page shows a download link when ready" do
    backup = @user.keystore_backups.create!(
      address_type: "to", total_count: 1, done_count: 1, status: :completed,
      csv_data: "address,private_key_hex,label\n0xabc,0x123,test\n",
      filename: "to_addresses.csv", expires_at: 30.minutes.from_now
    )

    get keystore_backup_path(backup)

    assert_response :success
    assert_includes response.body, "下载 CSV"
  end

  test "downloading a backup returns the csv once and deletes the server copy" do
    backup = @user.keystore_backups.create!(
      address_type: "to", total_count: 1, done_count: 1, status: :completed,
      csv_data: "address,private_key_hex,label\n0xabc,0x123,test\n",
      filename: "to_addresses.csv", expires_at: 30.minutes.from_now
    )

    get download_keystore_backup_path(backup)

    assert_response :success
    assert_match(/text\/csv/, response.headers["Content-Type"].to_s)
    assert_includes response.body, "0xabc,0x123,test"
    assert AuditLog.exists?(action: "keystore_backup_downloaded")

    backup.reload
    assert_nil backup.csv_data
    assert backup.downloaded_at.present?
  end

  test "downloading an expired backup is rejected" do
    backup = @user.keystore_backups.create!(
      address_type: "to", total_count: 1, done_count: 1, status: :completed,
      csv_data: "address,private_key_hex,label\n",
      expires_at: 1.minute.ago
    )

    get download_keystore_backup_path(backup)

    assert_redirected_to keystore_backup_path(backup)
    assert_nil backup.reload.downloaded_at
  end

  test "other users cannot view the backup progress page" do
    other = User.create!(
      email: "backup-other-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    backup = other.keystore_backups.create!(address_type: "to", total_count: 1)

    get keystore_backup_path(backup)

    assert_response :not_found
  end
end
