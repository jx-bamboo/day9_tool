class KeystoreBackupsController < ApplicationController
  before_action :authenticate_user!

  def show
    @backup = current_user.keystore_backups.find(params[:id])
  end

  def download
    backup = current_user.keystore_backups.find(params[:id])

    unless backup.downloadable?
      return redirect_to keystore_backup_path(backup), alert: "备份文件已过期或尚未生成，请重新备份"
    end

    csv      = backup.csv_data
    filename = backup.filename.presence || "keystore_backup.csv"
    backup.update!(csv_data: nil, downloaded_at: Time.current)

    AuditService.log!(
      action: "keystore_backup_downloaded",
      user: current_user,
      metadata: { backup_id: backup.id, address_type: backup.address_type, count: backup.done_count },
      request: request
    )

    send_data csv, filename: filename, type: "text/csv", disposition: "attachment"
  end
end
