# frozen_string_literal: true

class Room < ApplicationRecord
  STATUSES = %w[active ended].freeze

  belongs_to :host, class_name: "User", optional: true
  has_one :call_summary, dependent: :destroy
  has_many :scheduled_calls, dependent: :destroy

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

  # Atomically end the room if it's currently active.
  # Returns true if this call transitioned the room to ended state,
  # false if it was already ended (race condition protection).
  def end!
    # Use update_all with WHERE condition for atomic check-and-update
    # This prevents race conditions where two concurrent requests
    # both check ended? → false and then both update
    updated_count = Room.where(id: id, status: "active")
                        .update_all(status: "ended", ended_at: Time.current)

    if updated_count > 0
      # Reload to reflect changes in this instance
      reload
      true
    else
      # Already ended by another request
      reload
      false
    end
  end
end
