# frozen_string_literal: true

class ScheduledCall < ApplicationRecord
  belongs_to :user
  belongs_to :room

  validates :topic, presence: true
  validates :scheduled_at, presence: true
  validates :telegram_chat_id, presence: true
  validate :scheduled_at_must_be_in_future, on: :create
  validate :scheduled_at_within_30_days, on: :create

  scope :upcoming, -> { where("scheduled_at > ?", Time.current).order(:scheduled_at) }

  private

  def scheduled_at_must_be_in_future
    return if scheduled_at.blank?

    if scheduled_at <= Time.current
      errors.add(:scheduled_at, "must be in the future")
    end
  end

  def scheduled_at_within_30_days
    return if scheduled_at.blank?

    if scheduled_at > 30.days.from_now
      errors.add(:scheduled_at, "must be within 30 days")
    end
  end
end
