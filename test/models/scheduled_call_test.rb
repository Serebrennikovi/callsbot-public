# frozen_string_literal: true

require "test_helper"

class ScheduledCallTest < ActiveSupport::TestCase
  def setup
    @sc = ScheduledCall.new(
      user: users(:host),
      room: rooms(:two),
      topic: "Design review",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 111111
    )
  end

  test "valid scheduled call" do
    assert @sc.valid?
  end

  test "topic is required" do
    @sc.topic = nil
    assert_not @sc.valid?
    assert_includes @sc.errors[:topic], "can't be blank"
  end

  test "scheduled_at is required" do
    @sc.scheduled_at = nil
    assert_not @sc.valid?
    assert_includes @sc.errors[:scheduled_at], "can't be blank"
  end

  test "telegram_chat_id is required" do
    @sc.telegram_chat_id = nil
    assert_not @sc.valid?
    assert_includes @sc.errors[:telegram_chat_id], "can't be blank"
  end

  test "scheduled_at must be in the future on create" do
    @sc.scheduled_at = 1.hour.ago
    assert_not @sc.valid?
    assert_includes @sc.errors[:scheduled_at], "must be in the future"
  end

  test "scheduled_at can be in the past on update" do
    @sc.save!
    travel 2.hours do
      # Now scheduled_at is in the past, but update should still work
      @sc.topic = "Updated topic"
      assert @sc.valid?
    end
  end

  test "scheduled_at must be within 30 days" do
    @sc.scheduled_at = 31.days.from_now
    assert_not @sc.valid?
    assert_includes @sc.errors[:scheduled_at], "must be within 30 days"
  end

  test "scheduled_at at exactly 30 days is valid" do
    freeze_time do
      @sc.scheduled_at = 30.days.from_now
      assert @sc.valid?
    end
  end

  test "scheduled_at just past 30 days is invalid" do
    freeze_time do
      @sc.scheduled_at = 30.days.from_now + 1.second
      assert_not @sc.valid?
      assert_includes @sc.errors[:scheduled_at], "must be within 30 days"
    end
  end

  test "belongs_to user" do
    @sc.user = nil
    assert_not @sc.valid?
  end

  test "belongs_to room" do
    @sc.room = nil
    assert_not @sc.valid?
  end

  test "upcoming scope returns future calls ordered by date" do
    upcoming = ScheduledCall.upcoming
    assert_includes upcoming, scheduled_calls(:upcoming)
    assert_not_includes upcoming, scheduled_calls(:past)
  end

  test "upcoming scope orders by scheduled_at ascending" do
    # Create another future call
    later = ScheduledCall.create!(
      user: users(:host),
      room: rooms(:ended),
      topic: "Later call",
      scheduled_at: 5.hours.from_now,
      telegram_chat_id: 111111
    )

    upcoming = ScheduledCall.upcoming.to_a
    earlier_idx = upcoming.index(scheduled_calls(:upcoming))
    later_idx = upcoming.index(later)
    assert earlier_idx < later_idx, "Earlier call should come first"
  end

  test "reminder_sent defaults to false" do
    assert_equal false, @sc.reminder_sent
  end

  test "destroying room destroys scheduled_calls" do
    room = rooms(:one)
    count = room.scheduled_calls.count
    assert count > 0
    assert_difference "ScheduledCall.count", -count do
      room.destroy!
    end
  end
end
