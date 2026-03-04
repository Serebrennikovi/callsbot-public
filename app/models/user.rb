# frozen_string_literal: true

class User < ApplicationRecord
  has_many :rooms, foreign_key: :host_id, dependent: :nullify, inverse_of: :host
  has_many :scheduled_calls, dependent: :destroy

  validates :telegram_id, presence: true, uniqueness: true
  validates :name, presence: true
  validates :role, inclusion: { in: %w[member admin] }
end
