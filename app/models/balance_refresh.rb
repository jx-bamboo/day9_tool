class BalanceRefresh < ApplicationRecord
  belongs_to :user

  enum :status, { pending: 0, running: 1, completed: 2, failed: 3 }, default: :pending

  validates :address_type, inclusion: { in: %w[to from] }

  def to_address? = address_type == "to"
  def label = to_address? ? "接收地址" : "分发地址"
  def active? = pending? || running?

  def status_label
    {
      "pending" => "排队中",
      "running" => "刷新中",
      "completed" => "已完成",
      "failed" => "失败"
    }[status] || status
  end

  def progress_percent
    return 0 if total_count.to_i.zero?

    ((done_count.to_i * 100.0) / total_count).round.clamp(0, 100)
  end

  # 待刷新的地址（可限定为某几个 id，否则当前用户该类型全部地址）
  def scope
    base = to_address? ? user.to_addresses : user.from_addresses
    ids = Array(address_ids).reject(&:blank?)
    ids.any? ? base.where(id: ids) : base
  end
end
