class User < ApplicationRecord
  validates :telegram_id, presence: true, uniqueness: true
  validates :name, presence: true

  has_many :rooms, foreign_key: :host_id, dependent: :nullify
  has_many :scheduled_calls, dependent: :destroy
end
