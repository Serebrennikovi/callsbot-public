# frozen_string_literal: true

require "test_helper"

class RoomTest < ActiveSupport::TestCase
  def setup
    @room = Room.new(room_name: "room_test123", status: "active")
  end

  # Validation tests
  test "valid room" do
    assert @room.valid?
  end

  test "room_name is required" do
    @room.room_name = nil
    assert_not @room.valid?
    assert_includes @room.errors[:room_name], "can't be blank"
  end

  test "room_name cannot be empty string" do
    @room.room_name = ""
    assert_not @room.valid?
    assert_includes @room.errors[:room_name], "can't be blank"
  end

  test "room_name is unique" do
    @room.save!
    duplicate = Room.new(room_name: "room_test123", status: "active")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:room_name], "has already been taken"
  end

  test "status must be active or ended" do
    @room.status = "invalid"
    assert_not @room.valid?
    assert_includes @room.errors[:status], "is not included in the list"
  end

  test "status active is valid" do
    @room.status = "active"
    assert @room.valid?
  end

  test "status ended is valid" do
    @room.status = "ended"
    assert @room.valid?
  end

  test "status defaults to active" do
    room = Room.new(room_name: "room_default_status")
    assert_equal "active", room.status
  end

  test "topic can be blank" do
    @room.topic = nil
    assert @room.valid?
  end

  test "ended_at can be blank" do
    @room.ended_at = nil
    assert @room.valid?
  end

  # Instance method tests
  test "active? returns true for active room" do
    @room.status = "active"
    assert @room.active?
  end

  test "active? returns false for ended room" do
    @room.status = "ended"
    assert_not @room.active?
  end

  test "ended? returns true for ended room" do
    @room.status = "ended"
    assert @room.ended?
  end

  test "ended? returns false for active room" do
    @room.status = "active"
    assert_not @room.ended?
  end

  test "end! updates status and ended_at" do
    @room.save!
    freeze_time do
      @room.end!
      assert_equal "ended", @room.status
      assert_equal Time.current, @room.ended_at
    end
  end

  # Scope tests
  test "active scope returns only active rooms" do
    @room.save!
    ended_room = Room.create!(room_name: "room_ended123", status: "ended")

    active_rooms = Room.active
    assert_includes active_rooms, @room
    assert_not_includes active_rooms, ended_room
  end

  test "ended scope returns only ended rooms" do
    @room.save!
    ended_room = Room.create!(room_name: "room_ended123", status: "ended")

    ended_rooms = Room.ended
    assert_not_includes ended_rooms, @room
    assert_includes ended_rooms, ended_room
  end
end
