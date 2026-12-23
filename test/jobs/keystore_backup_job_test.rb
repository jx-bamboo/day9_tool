require "test_helper"

class KeystoreBackupJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "backup-job-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    @addresses = 2.times.map do
      data = WalletService.import_one(private_key_hex: Eth::Key.new.private_hex, password: "password123")
      ToAddress.create!(user: @user, address: data[:address], keystore: data[:keystore])
    end
  end

  test "decrypts the addresses and stores an expiring csv" do
    backup = @user.keystore_backups.create!(address_type: "to", total_count: 2)

    run_job(backup, password: "password123")

    backup.reload
    assert backup.completed?
    assert_equal 2, backup.done_count
    assert backup.csv_data.present?
    assert_includes backup.csv_data, @addresses.first.address
    assert backup.expires_at.present?
    assert backup.downloadable?
    assert AuditLog.exists?(action: "keystore_backup")
  end

  test "fails with a clear message when the password is wrong" do
    backup = @user.keystore_backups.create!(address_type: "to", total_count: 2)

    run_job(backup, password: "wrong-password")

    backup.reload
    assert backup.failed?
    assert_match(/执行密码错误/, backup.error_message)
    assert_nil backup.csv_data
  end

  test "fails when the cached password has expired" do
    backup = @user.keystore_backups.create!(address_type: "to", total_count: 2)

    run_job(backup, password: nil)

    backup.reload
    assert backup.failed?
    assert_match(/执行密码已过期/, backup.error_message)
  end

  private

  def run_job(backup, password:)
    store = ActiveSupport::Cache::MemoryStore.new
    store.write("keystore_backup_pwd:#{backup.id}", password) if password

    original = Rails.method(:cache)
    Rails.define_singleton_method(:cache) { store }
    KeystoreBackupJob.perform_now(backup.id)
  ensure
    Rails.define_singleton_method(:cache, original)
  end
end
