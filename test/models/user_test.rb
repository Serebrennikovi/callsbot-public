# frozen_string_literal: true

require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "valid user with all attributes" do
    user = User.new(
      telegram_id: 12345,
      telegram_username: "testuser",
      name: "Test User",
      role: "member",
      language_code: "en"
    )
    assert user.valid?
  end

  test "invalid without telegram_id" do
    user = User.new(name: "Test")
    assert_not user.valid?
    assert_includes user.errors[:telegram_id], "can't be blank"
  end

  test "invalid without name" do
    user = User.new(telegram_id: 12345)
    assert_not user.valid?
    assert_includes user.errors[:name], "can't be blank"
  end

  test "invalid with duplicate telegram_id" do
    User.create!(telegram_id: 12345, name: "First")
    user = User.new(telegram_id: 12345, name: "Second")
    assert_not user.valid?
    assert_includes user.errors[:telegram_id], "has already been taken"
  end

  test "has many rooms through host_id" do
    user = User.create!(telegram_id: 12345, name: "Host")
    room = Room.create!(room_name: "test-room", status: "active", host: user)
    assert_includes user.rooms, room
  end

  test "has many scheduled_calls" do
    user = User.create!(telegram_id: 12345, name: "User")
    room = Room.create!(room_name: "test-room", status: "active")
    scheduled_call = ScheduledCall.create!(
      user: user,
      room: room,
      topic: "Test Call",
      scheduled_at: 1.hour.from_now,
      telegram_chat_id: 67890
    )
    assert_includes user.scheduled_calls, scheduled_call
  end
end
