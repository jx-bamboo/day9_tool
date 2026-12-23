class User < ApplicationRecord
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable,
         :confirmable, :lockable, :timeoutable, :trackable

  has_many :from_addresses
  has_many :to_addresses
  has_many :transfers
  has_many :trades
  has_many :consolidations
  has_many :address_generations
  has_many :balance_refreshes
  has_many :keystore_backups
  has_many :audit_logs
end
