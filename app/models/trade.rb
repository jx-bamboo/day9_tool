class Trade < ApplicationRecord
  belongs_to :user
  belongs_to :address_record, polymorphic: true
  belongs_to :token

  enum :side, { buy: 0, sell: 1 }
  # bnb：按 BNB 金额（买入花费 / 卖出目标到账）；token_qty：按代币数量
  enum :amount_mode, { bnb: 0, token_qty: 1 }
  enum :status, { pending: 0, broadcasting: 1, confirmed: 2, failed: 3 }, default: :pending

  validates :amount, numericality: { greater_than: 0 }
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
      "trade_batch_#{batch_id}",
      target: "trade_row_#{id}",
      partial: "trades/row",
      locals: { trade: self }
    )
    Turbo::StreamsChannel.broadcast_replace_to(
      "trade_batch_#{batch_id}",
      target: "trade_batch_summary",
      partial: "trades/batch_summary",
      locals: { summary: self.class.batch_summary(batch_id) }
    )
  rescue => e
    Rails.logger.warn("[Trade][broadcast] #{e.class}: #{e.message}")
  end
end
