# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"
require "livekit"
require "twirp"

class LivekitServiceTest < ActiveSupport::TestCase
  setup do
    @mock_room_client = Minitest::Mock.new
    @original_env = {
      "LIVEKIT_URL" => ENV["LIVEKIT_URL"],
      "LIVEKIT_API_KEY" => ENV["LIVEKIT_API_KEY"],
      "LIVEKIT_API_SECRET" => ENV["LIVEKIT_API_SECRET"]
    }

    # Set test ENV values
    ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"
    ENV["LIVEKIT_API_KEY"] = "test_api_key"
    ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"

    # Clear thread-local client to ensure clean state for each test
    Thread.current[:livekit_room_client] = nil
  end

  teardown do
    # Restore original ENV values
    @original_env.each do |key, value|
      if value.nil?
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end

    # Clear thread-local client after test
    Thread.current[:livekit_room_client] = nil
  end

  test "initializes with ENV variables" do
    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      assert_not_nil service
    end
  end

  test "create_room calls RoomServiceClient with correct parameters" do
    room_name = "test_room_123"
    empty_timeout = 300

    @mock_room_client.expect :create_room, mock_client_resp(mock_room(room_name)), [ room_name ], empty_timeout: empty_timeout

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      # Set thread-local client to mock to bypass room_client method
      Thread.current[:livekit_room_client] = @mock_room_client
      result = service.create_room(room_name, empty_timeout: empty_timeout)

      assert_equal room_name, result.name
    end

    @mock_room_client.verify
  end

  test "create_room uses default empty_timeout of 300" do
    room_name = "test_room_456"

    @mock_room_client.expect :create_room, mock_client_resp(mock_room(room_name)), [ room_name ], empty_timeout: 300

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      result = service.create_room(room_name)
      assert_equal room_name, result.name
    end

    @mock_room_client.verify
  end

  test "generate_token returns a valid JWT string" do
    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      token = service.generate_token("room_abc", "user_123", "John Doe")

      assert_instance_of String, token
      assert token.split(".").length == 3, "Token should be a valid JWT with 3 parts"
    end
  end

  test "generate_token includes correct identity and name" do
    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      token = service.generate_token("room_abc", "user_123", "John Doe")

      payload = decode_jwt_payload(token)

      assert_equal "user_123", payload["sub"]
      assert_equal "John Doe", payload["name"]
    end
  end

  test "generate_token includes video grant with all required permissions" do
    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      token = service.generate_token("room_abc", "user_123", "John Doe")

      payload = decode_jwt_payload(token)
      video_grant = payload["video"]

      assert video_grant["roomJoin"], "roomJoin should be true"
      assert_equal "room_abc", video_grant["room"]
      assert video_grant["canPublish"], "canPublish should be true"
      assert video_grant["canSubscribe"], "canSubscribe should be true"
      assert video_grant["canPublishData"], "canPublishData should be true"
      refute video_grant["roomAdmin"], "roomAdmin should be false by default"
    end
  end

  test "generate_token with room_admin true sets roomAdmin grant" do
    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      token = service.generate_token("room_abc", "user_123", "John Doe", room_admin: true)

      payload = decode_jwt_payload(token)
      video_grant = payload["video"]

      assert video_grant["roomAdmin"], "roomAdmin should be true when room_admin: true"
    end
  end

  test "delete_room calls RoomServiceClient with correct room name" do
    room_name = "room_to_delete"
    # delete_room returns ClientResp with empty DeleteRoomResponse
    delete_response = OpenStruct.new  # Empty response object
    @mock_room_client.expect :delete_room, mock_client_resp(delete_response), [], room: room_name

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      result = service.delete_room(room_name)
      # Result is the unwrapped empty response
      assert_not_nil result
    end

    @mock_room_client.verify
  end

  test "list_rooms returns array of rooms" do
    rooms = [
      mock_room("room_1"),
      mock_room("room_2")
    ]
    # list_rooms returns ClientResp with ListRoomsResponse containing .rooms array
    list_response = OpenStruct.new(rooms: rooms)
    @mock_room_client.expect :list_rooms, mock_client_resp(list_response)

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      result = service.list_rooms

      assert_equal 2, result.length
      assert_equal "room_1", result[0].name
      assert_equal "room_2", result[1].name
    end

    @mock_room_client.verify
  end

  # --- Error handling tests ---

  test "create_room raises LivekitService::Error on SDK error" do
    error_resp = Twirp::ClientResp.new(error: Twirp::Error.new(:unavailable, "connection refused"))
    @mock_room_client.expect :create_room, error_resp, [ "bad_room" ], empty_timeout: 300

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      # Set thread-local client to mock to bypass room_client method
      Thread.current[:livekit_room_client] = @mock_room_client
      assert_raises(LivekitService::Error) { service.create_room("bad_room") }
    end

    @mock_room_client.verify
  end

  test "delete_room raises LivekitService::Error on SDK error" do
    error_resp = Twirp::ClientResp.new(error: Twirp::Error.new(:not_found, "room not found"))
    @mock_room_client.expect :delete_room, error_resp, [], room: "missing_room"

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      assert_raises(LivekitService::Error) { service.delete_room("missing_room") }
    end

    @mock_room_client.verify
  end

  test "list_rooms raises LivekitService::Error on SDK error" do
    error_resp = Twirp::ClientResp.new(error: Twirp::Error.new(:unavailable, "server down"))
    @mock_room_client.expect :list_rooms, error_resp

    ::LiveKit::RoomServiceClient.stub :new, @mock_room_client do
      service = LivekitService.new
      assert_raises(LivekitService::Error) { service.list_rooms }
    end

    @mock_room_client.verify
  end

  private

  # Creates a mock Twirp::ClientResp wrapping the data
  # This mirrors the real SDK behavior where RPC calls return ClientResp
  def mock_client_resp(data)
    Twirp::ClientResp.new(data: data)
  end

  # Creates a mock Room object (mimics LiveKit::Proto::Room)
  def mock_room(room_name)
    OpenStruct.new(
      name: room_name,
      sid: "RM_#{SecureRandom.hex(8)}",
      empty_timeout: 300,
      creation_time: Time.current.to_i,
      num_participants: 0
    )
  end

  # Decode JWT payload with proper base64url padding
  def decode_jwt_payload(token)
    payload_part = token.split(".")[1]
    # Add proper padding for base64url decoding
    padded = payload_part + "=" * ((4 - payload_part.length % 4) % 4)
    JSON.parse(Base64.urlsafe_decode64(padded))
  end
end
