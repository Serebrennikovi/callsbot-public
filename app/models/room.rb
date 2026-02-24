# frozen_string_literal: true

class Room < ApplicationRecord
  STATUSES = %w[active ended].freeze

  validates :room_name, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :topic, length: { maximum: 200 }, allow_nil: true

  scope :active, -> { where(status: "active") }
  scope :ended, -> { where(status: "ended") }

  def active?
    status == "active"
  end

  def ended?
    status == "ended"
  end

  def end!
    update!(status: "ended", ended_at: Time.current)
  end
end
