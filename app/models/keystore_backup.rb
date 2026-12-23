class KeystoreBackup < ApplicationRecord
  belongs_to :user

  enum :status, { pending: 0, running: 1, completed: 2, failed: 3 }, default: :pending

  encrypts :csv_data

  validates :address_type, inclusion: { in: %w[to from] }

  def to_address? = address_type == "to"
  def label = to_address? ? "接收地址" : "分发地址"
  def active? = pending? || running?

  def expired?
    expires_at.present? && expires_at < Time.current
  end

  def downloadable?
    completed? && csv_data.present? && !expired?
  end

  def status_label
    {
      "pending" => "排队中",
      "running" => "解密中",
      "completed" => "已完成",
      "failed" => "失败"
    }[status] || status
  end

  def progress_percent
    return 0 if total_count.to_i.zero?

    ((done_count.to_i * 100.0) / total_count).round.clamp(0, 100)
  end

  def scope
    base = to_address? ? user.to_addresses : user.from_addresses
    base.where.not(keystore: nil)
  end
end
