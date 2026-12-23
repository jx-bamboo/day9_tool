# 后台解密并生成私钥备份 CSV（避免长请求 504），实时推送进度
class KeystoreBackupJob < ApplicationJob
  queue_as :default

  BROADCAST_EVERY = 10
  EXPIRE_AFTER = 30.minutes

  def perform(backup_id)
    backup = KeystoreBackup.find(backup_id)
    return unless backup.pending? || backup.running?

    password = Rails.cache.read("keystore_backup_pwd:#{backup.id}")
    unless password
      fail_backup!(backup, "执行密码已过期，请重新提交备份")
      return
    end

    backup.update!(status: :running, started_at: Time.current)
    broadcast(backup)

    scope = backup.scope
    backup.update!(total_count: scope.count)
    rows = []

    scope.find_each do |record|
      begin
        key = WalletService.decrypt(record.keystore, password)
      rescue WalletService::InvalidPassword
        fail_backup!(backup, "执行密码错误，无法解密地址 #{record.address}")
        return
      end

      rows << [ record.address, key.private_hex, record.label.to_s ]
      backup.increment!(:done_count)
      broadcast(backup) if (backup.done_count % BROADCAST_EVERY).zero?
    end

    csv = KeystoreBackupService.generate_csv(rows)
    prefix = backup.to_address? ? "to_addresses" : "from_addresses"
    backup.update!(
      status: :completed,
      finished_at: Time.current,
      csv_data: csv,
      filename: "#{prefix}_#{Time.current.strftime('%Y%m%d_%H%M%S')}.csv",
      expires_at: EXPIRE_AFTER.from_now
    )

    AuditService.log!(
      action: "keystore_backup",
      user: backup.user,
      metadata: { scope: "#{backup.address_type}_addresses", count: rows.size, backup_id: backup.id }
    )
    broadcast(backup)
  rescue StandardError => e
    Rails.logger.error("[KeystoreBackupJob] backup=#{backup_id} #{e.class}: #{e.message}")
    fail_backup!(backup, e.message) if backup
  ensure
    Rails.cache.delete("keystore_backup_pwd:#{backup_id}")
  end

  private

  def fail_backup!(backup, reason)
    backup.update!(status: :failed, finished_at: Time.current, error_message: reason.to_s[0, 480])
    broadcast(backup)
  end

  def broadcast(backup)
    Turbo::StreamsChannel.broadcast_replace_to(
      "keystore_backup_#{backup.id}",
      target: "keystore_backup_progress",
      partial: "keystore_backups/progress",
      locals: { backup: backup }
    )
  rescue StandardError => e
    Rails.logger.warn("[KeystoreBackupJob][broadcast] #{e.class}: #{e.message}")
  end
end
