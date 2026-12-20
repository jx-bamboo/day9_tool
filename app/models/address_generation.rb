class AddressGeneration < ApplicationRecord
  belongs_to :user

  enum :status, { pending: 0, running: 1, completed: 2, failed: 3 }, default: :pending

  validates :address_type, inclusion: { in: %w[to from] }
  validates :count, numericality: { greater_than: 0, less_than_or_equal_to: 500 }

  def to_address? = address_type == "to"
  def label = to_address? ? "接收地址" : "分发地址"
  def active? = pending? || running?

  def status_label
    {
      "pending" => "排队中",
      "running" => "生成中",
      "completed" => "已完成",
      "failed" => "失败"
    }[status] || status
  end

  def progress_percent
    return 0 if count.to_i.zero?

    ((generated_count.to_i * 100.0) / count).round.clamp(0, 100)
  end
end
