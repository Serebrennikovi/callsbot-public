# frozen_string_literal: true

require "test_helper"

class ScheduledCallTest < ActiveSupport::TestCase
  def setup
    @user = User.create!(telegram_id: 12345, name: "Test User")
    @room = Room.create!(room_name: "test-room", status: "active")
  end

  test "valid scheduled call" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      topic: "Test Meeting",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert scheduled_call.valid?
  end

  test "invalid without topic" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert_not scheduled_call.valid?
    assert_includes scheduled_call.errors[:topic], "can't be blank"
  end

  test "invalid without scheduled_at" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      topic: "Test",
      telegram_chat_id: 67890
    )
    assert_not scheduled_call.valid?
    assert_includes scheduled_call.errors[:scheduled_at], "can't be blank"
  end

  test "invalid if scheduled_at is in the past on create" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 1.hour.ago,
      telegram_chat_id: 67890
    )
    assert_not scheduled_call.valid?
    assert_includes scheduled_call.errors[:scheduled_at], "must be in the future"
  end

  test "invalid if scheduled_at is more than 30 days in future on create" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 31.days.from_now,
      telegram_chat_id: 67890
    )
    assert_not scheduled_call.valid?
    assert_includes scheduled_call.errors[:scheduled_at], "must be within 30 days from now"
  end

  test "valid if scheduled_at is exactly 30 days from now" do
    scheduled_call = ScheduledCall.new(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 30.days.from_now,
      telegram_chat_id: 67890
    )
    assert scheduled_call.valid?
  end

  test "belongs to user" do
    scheduled_call = ScheduledCall.create!(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert_equal @user, scheduled_call.user
  end

  test "belongs to room" do
    scheduled_call = ScheduledCall.create!(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert_equal @room, scheduled_call.room
  end

  test "reminder_sent defaults to false" do
    scheduled_call = ScheduledCall.create!(
      user: @user,
      room: @room,
      topic: "Test",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert_equal false, scheduled_call.reminder_sent
  end
end
