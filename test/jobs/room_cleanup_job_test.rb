# frozen_string_literal: true

require "test_helper"

class RoomCleanupJobTest < ActiveSupport::TestCase
  def setup
    # Reset LivekitService singleton before each test
    LivekitService.reset_instance!
  end

  def teardown
    LivekitService.reset_instance!
  end

  # Helper to create a mock LiveKit room object
  def mock_livekit_room(name)
    room = Object.new
    room.define_singleton_method(:name) { name }
    room
  end

  # Helper to run test with mock service, ensuring cleanup even on crash
  # Uses ensure block to prevent flaky tests from dirty singleton state
  def with_mock_livekit_service(mock_service, &block)
    LivekitService.instance_variable_set(:@instance, mock_service)
    yield
  ensure
    LivekitService.reset_instance!
  end

  test "active room not on LiveKit is marked as ended" do
    # Create a stale active room (older than 10 minutes)
    room = Room.create!(room_name: "room_orphan123", status: "active", created_at: 15.minutes.ago)

    # Stub LivekitService.instance to return a mock that returns empty list
    mock_service = Object.new
    mock_service.define_singleton_method(:list_rooms) { [] }

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    room.reload
    assert_equal "ended", room.status
    assert_not_nil room.ended_at
  end

  test "active room on LiveKit is not changed" do
    # Create a stale active room
    room = Room.create!(room_name: "room_active123", status: "active", created_at: 15.minutes.ago)

    # LiveKit returns this room (it exists)
    mock_service = Object.new
    lk_room = mock_livekit_room("room_active123")
    mock_service.define_singleton_method(:list_rooms) { [ lk_room ] }

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    room.reload
    assert_equal "active", room.status
    assert_nil room.ended_at
  end

  test "fresh room (less than 10 minutes old) is skipped" do
    # Create a fresh active room (less than 10 minutes old)
    room = Room.create!(room_name: "room_fresh123", status: "active", created_at: 5.minutes.ago)

    # LiveKit should NOT be called because there are no stale rooms
    mock_service = Object.new
    list_rooms_called = false
    mock_service.define_singleton_method(:list_rooms) do
      list_rooms_called = true
      []
    end

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    assert_not list_rooms_called, "list_rooms should not be called for fresh rooms only"
    room.reload
    assert_equal "active", room.status
    assert_nil room.ended_at
  end

  test "already ended room is not processed" do
    # Create a stale ended room
    ended_room = Room.create!(room_name: "room_ended123", status: "ended", ended_at: 20.minutes.ago, created_at: 30.minutes.ago)

    # LiveKit should NOT be called because there are no active rooms
    mock_service = Object.new
    list_rooms_called = false
    mock_service.define_singleton_method(:list_rooms) do
      list_rooms_called = true
      []
    end

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    assert_not list_rooms_called, "list_rooms should not be called when no active stale rooms"
    ended_room.reload
    assert_equal "ended", ended_room.status
  end

  test "multiple rooms with mixed states" do
    # Room 1: stale, not on LiveKit → should be ended
    room_orphan = Room.create!(room_name: "room_orphan456", status: "active", created_at: 20.minutes.ago)

    # Room 2: stale, exists on LiveKit → should stay active
    room_active = Room.create!(room_name: "room_active456", status: "active", created_at: 20.minutes.ago)

    # Room 3: fresh → should be skipped
    room_fresh = Room.create!(room_name: "room_fresh456", status: "active", created_at: 3.minutes.ago)

    # LiveKit only has room_active456
    mock_service = Object.new
    lk_room = mock_livekit_room("room_active456")
    mock_service.define_singleton_method(:list_rooms) { [ lk_room ] }

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    room_orphan.reload
    assert_equal "ended", room_orphan.status
    assert_not_nil room_orphan.ended_at

    room_active.reload
    assert_equal "active", room_active.status
    assert_nil room_active.ended_at

    room_fresh.reload
    assert_equal "active", room_fresh.status
    assert_nil room_fresh.ended_at
  end

  test "LiveKit error does not mark rooms as ended" do
    # Create a stale active room
    room = Room.create!(room_name: "room_error123", status: "active", created_at: 15.minutes.ago)

    # LiveKit raises an error
    mock_service = Object.new
    mock_service.define_singleton_method(:list_rooms) do
      raise LivekitService::Error, "Connection refused"
    end

    # Job should not raise, just log the error
    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    room.reload
    assert_equal "active", room.status, "Room should stay active when LiveKit is unreachable"
    assert_nil room.ended_at
  end

  test "no stale rooms means no LiveKit call" do
    # Create only fresh rooms
    Room.create!(room_name: "room_fresh789", status: "active", created_at: 2.minutes.ago)

    mock_service = Object.new
    list_rooms_called = false
    mock_service.define_singleton_method(:list_rooms) do
      list_rooms_called = true
      []
    end

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    assert_not list_rooms_called, "list_rooms should not be called when no stale rooms exist"
  end

  test "room exactly at threshold boundary is not processed" do
    # The query is "created_at < 10.minutes.ago"
    # A room created exactly 10 minutes ago does NOT match (< not <=)
    freeze_time do
      room = Room.create!(room_name: "room_boundary", status: "active")
      room.update_column(:created_at, 10.minutes.ago)

      mock_service = Object.new
      list_rooms_called = false
      mock_service.define_singleton_method(:list_rooms) do
        list_rooms_called = true
        []
      end

      with_mock_livekit_service(mock_service) do
        RoomCleanupJob.perform_now
      end

      # Room created exactly at threshold should NOT be processed (< not <=)
      assert_not list_rooms_called, "Room at exact boundary should not be processed"
      room.reload
      assert_equal "active", room.status
    end
  end

  test "room just past threshold is processed" do
    freeze_time do
      room = Room.create!(room_name: "room_past_threshold", status: "active")
      room.update_column(:created_at, 10.minutes.ago - 1.second)

      mock_service = Object.new
      mock_service.define_singleton_method(:list_rooms) { [] }

      with_mock_livekit_service(mock_service) do
        RoomCleanupJob.perform_now
      end

      room.reload
      assert_equal "ended", room.status
    end
  end

  test "stale room with future scheduled call is not ended" do
    user = User.create!(telegram_id: 999901, name: "SC User")

    # This room has a future scheduled call — should be excluded from cleanup
    protected_room = Room.create!(room_name: "room_protected_sc", status: "active", created_at: 20.minutes.ago)
    sc = ScheduledCall.new(user: user, room: protected_room, topic: "Future meeting",
                           scheduled_at: 2.hours.from_now, telegram_chat_id: 999901)
    sc.save!

    # This room has no scheduled call — should be ended
    unprotected_room = Room.create!(room_name: "room_unprotected_sc", status: "active", created_at: 20.minutes.ago)

    mock_service = Object.new
    mock_service.define_singleton_method(:list_rooms) { [] }

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    protected_room.reload
    unprotected_room.reload

    assert_equal "active", protected_room.status, "Room with future scheduled call should not be ended"
    assert_nil protected_room.ended_at

    assert_equal "ended", unprotected_room.status, "Room without scheduled call should be ended"
    assert_not_nil unprotected_room.ended_at
  end

  test "stale room with only past scheduled call is ended" do
    user = User.create!(telegram_id: 999902, name: "SC User Past")
    room = Room.create!(room_name: "room_past_sc", status: "active", created_at: 20.minutes.ago)

    # Bypass future validation — past calls don't protect the room
    sc = ScheduledCall.new(user: user, room: room, topic: "Past meeting",
                           scheduled_at: 1.hour.ago, telegram_chat_id: 999902)
    sc.save!(validate: false)

    mock_service = Object.new
    mock_service.define_singleton_method(:list_rooms) { [] }

    with_mock_livekit_service(mock_service) do
      RoomCleanupJob.perform_now
    end

    room.reload
    assert_equal "ended", room.status, "Room with only past scheduled call should be ended"
    assert_not_nil room.ended_at
  end
end
