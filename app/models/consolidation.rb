class Consolidation < ApplicationRecord
  belongs_to :user
  belongs_to :address_record, polymorphic: true
  belongs_to :token

  enum :status, { pending: 0, broadcasting: 1, confirmed: 2, failed: 3 }, default: :pending

  validates :destination_address, presence: true,
            format: { with: /\A0x[a-fA-F0-9]{40}\z/ }
  validates :batch_id, presence: true

  scope :recent, -> { order(created_at: :desc) }
  scope :for_batch, ->(bid) { where(batch_id: bid) }

  after_update_commit :broadcast_row, if: :saved_change_to_status?

  def self.batch_summary(batch_id)
    rows = for_batch(batch_id)
    {
      total:        rows.count,
      pending:      rows.pending.count,
      broadcasting: rows.broadcasting.count,
      confirmed:    rows.confirmed.count,
      failed:       rows.failed.count
    }
  end

  def address
    address_record&.address
  end

  private

  def broadcast_row
    Turbo::StreamsChannel.broadcast_replace_to(
      "consolidation_batch_#{batch_id}",
      target: "consolidation_row_#{id}",
      partial: "consolidations/row",
      locals: { item: self }
    )
    Turbo::StreamsChannel.broadcast_replace_to(
      "consolidation_batch_#{batch_id}",
      target: "consolidation_batch_summary",
      partial: "consolidations/batch_summary",
      locals: { summary: self.class.batch_summary(batch_id) }
    )
  rescue => e
    Rails.logger.warn("[Consolidation][broadcast] #{e.class}: #{e.message}")
  end
end
