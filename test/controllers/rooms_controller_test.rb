# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"

class RoomsControllerTest < ActionDispatch::IntegrationTest
  setup do
    # Clear rack-attack cache to prevent throttling in tests
    Rack::Attack.cache.store.clear if Rack::Attack.cache.store.respond_to?(:clear)

    @original_env = {
      "LIVEKIT_URL" => ENV["LIVEKIT_URL"],
      "LIVEKIT_API_KEY" => ENV["LIVEKIT_API_KEY"],
      "LIVEKIT_API_SECRET" => ENV["LIVEKIT_API_SECRET"],
      "LIVEKIT_WS_URL" => ENV["LIVEKIT_WS_URL"]
    }

    ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"
    ENV["LIVEKIT_API_KEY"] = "test_api_key"
    ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"
    ENV["LIVEKIT_WS_URL"] = "wss://test.livekit.cloud"
  end

  teardown do
    @original_env.each do |key, value|
      if value.nil?
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end
  end

  # GET /rooms/new
  test "new renders the create room form" do
    get new_room_path

    assert_response :success
    assert_select "input[name='room[topic]']"
    assert_select "input[type=submit][value='Create Room']"
  end

  # POST /rooms
  test "create creates room with host_secret and redirects with join and hs params" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300

    LivekitService.stub :instance, mock_livekit do
      assert_difference "Room.count", 1 do
        post rooms_path, params: { room: { topic: "Test Topic" } }
      end
    end

    room = Room.last
    assert_redirected_to room_path(room.room_name, join: "1", hs: room.host_secret)
    assert_equal "Test Topic", room.topic
    assert_equal "active", room.status
    assert room.room_name.start_with?("room_")
    assert_not_nil room.host_secret
    assert_equal 16, room.host_secret.length
  end

  test "create without topic still creates host_secret" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300

    LivekitService.stub :instance, mock_livekit do
      assert_difference "Room.count", 1 do
        post rooms_path
      end
    end

    room = Room.last
    assert_redirected_to room_path(room.room_name, join: "1", hs: room.host_secret)
    assert_nil room.topic
    assert_not_nil room.host_secret
    assert_equal 16, room.host_secret.length
  end

  test "create shows error when LiveKit returns error" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :create_room, nil do raise LivekitService::Error, "API error" end

    LivekitService.stub :instance, mock_livekit do
      assert_no_difference "Room.count" do
        post rooms_path, params: { room: { topic: "Test Topic" } }
      end
    end

    assert_response :unprocessable_entity
    assert_select "div", /Could not create room/
  end

  test "create shows error when LiveKit connection fails" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :create_room, nil do raise ::Faraday::ConnectionFailed, "connection refused" end

    LivekitService.stub :instance, mock_livekit do
      assert_no_difference "Room.count" do
        post rooms_path, params: { room: { topic: "Test Topic" } }
      end
    end

    assert_response :unprocessable_entity
    assert_select "div", /Could not create room/
  end

  test "create performs compensation when DB save fails" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300
    mock_livekit.expect :delete_room, OpenStruct.new, [ String ]

    # Force DB save to fail by making room_name not unique
    Room.create!(room_name: "room_fixed_name", status: "active")

    # Override SecureRandom to return a predictable name that will conflict
    SecureRandom.stub :alphanumeric, "fixed_name" do
      LivekitService.stub :instance, mock_livekit do
        assert_no_difference "Room.count" do
          post rooms_path, params: { room: { topic: "Test Topic" } }
        end
      end
    end

    assert_response :unprocessable_entity
    mock_livekit.verify
  end

  # GET /rooms/:room_name
  test "show renders landing page for active room by default" do
    room = Room.create!(room_name: "room_test123", status: "active", topic: "Test topic")

    get room_path(room.room_name)

    assert_response :success
    assert_select "h1", "Test topic"
    assert_select "a[href=?]", room_path(room.room_name, join: "1"), text: "Join Call"
    assert_select "script[src*='room']", count: 0
    assert_select "div#livekit-root", count: 0
  end

  test "show renders landing page with default title when topic is blank" do
    room = Room.create!(room_name: "room_without_topic", status: "active", topic: nil)

    get room_path(room.room_name)

    assert_response :success
    assert_select "h1", "You've been invited to a video call"
  end

  test "show landing page preserves hs query param in join link" do
    room = Room.create!(room_name: "room_hs123", status: "active", topic: "Topic")

    get room_path(room.room_name, hs: "host_secret_42")

    assert_response :success
    assert_select "a[href=?]", room_path(room.room_name, join: "1", hs: "host_secret_42"), text: "Join Call"
  end

  test "show renders react room for active room when join is requested" do
    room = Room.create!(room_name: "room_join123", status: "active", topic: "Test")

    get room_path(room.room_name, join: "1")

    assert_response :success
    assert_select "div#livekit-root[data-room-name=?]", room.room_name
    assert_select "div#livekit-root[data-ws-url=?]", "wss://test.livekit.cloud"
    assert_select "script[src*='room']"
  end

  test "show renders ended landing for ended room" do
    room = Room.create!(room_name: "room_ended123", status: "ended", ended_at: Time.current)

    get room_path(room.room_name)

    assert_response :success
    assert_select "h1", "This room has ended"
    assert_select "a[href=?]", new_room_path, text: "Create a new room"
    assert_select "script[src*='room']", count: 0
    assert_select "div#livekit-root", count: 0
  end

  test "show with join still renders ended landing for ended room" do
    room = Room.create!(room_name: "room_ended_join123", status: "ended", ended_at: Time.current)

    get room_path(room.room_name, join: "1")

    assert_response :success
    assert_select "h1", "This room has ended"
    assert_select "script[src*='room']", count: 0
    assert_select "div#livekit-root", count: 0
  end

  test "show returns 404 for non-existent room" do
    get room_path("nonexistent_room")

    assert_response :not_found
  end

  test "show with join returns 404 for non-existent room" do
    get room_path("nonexistent_room", join: "1")

    assert_response :not_found
  end

  test "show with join returns 503 when LIVEKIT_WS_URL is missing" do
    room = Room.create!(room_name: "room_missing_ws", status: "active", topic: "Test")
    ENV.delete("LIVEKIT_WS_URL")

    get room_path(room.room_name, join: "1")

    assert_response :service_unavailable
    assert_select "h2", "Service unavailable"
  end
end
