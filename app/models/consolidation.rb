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

  def address
    address_record&.address
  end
end
