# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"

class Api::RoomsControllerTest < ActionDispatch::IntegrationTest
  setup do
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

    @room = Room.create!(room_name: "room_abc123", status: "active")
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

  # POST /api/rooms/:room_name/token
  test "token returns JWT for valid name and active room" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John Doe" ]

    LivekitService.stub :new, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John Doe" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)

      assert_equal "mock.jwt.token", json["token"]
      assert_equal "wss://test.livekit.cloud", json["server_url"]
      assert json["identity"].start_with?("guest_")
    end
  end

  test "token returns 404 for non-existent room" do
    post token_api_room_path("nonexistent_room"),
         params: { name: "John" },
         as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal "Room not found or ended", json["error"]
  end

  test "token returns 404 for ended room" do
    @room.update!(status: "ended", ended_at: Time.current)

    post token_api_room_path(@room.room_name),
         params: { name: "John" },
         as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal "Room not found or ended", json["error"]
  end

  test "token returns 422 for empty name" do
    post token_api_room_path(@room.room_name),
         params: { name: "" },
         as: :json

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["error"], "Name is required"
  end

  test "token returns 422 for missing name" do
    post token_api_room_path(@room.room_name),
         params: {},
         as: :json

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["error"], "Name is required"
  end

  test "token returns 422 for name with special characters" do
    post token_api_room_path(@room.room_name),
         params: { name: "John@Doe!" },
         as: :json

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["error"], "Name is required"
  end

  test "token returns 422 for name exceeding 30 characters" do
    long_name = "A" * 31

    post token_api_room_path(@room.room_name),
         params: { name: long_name },
         as: :json

    assert_response :unprocessable_entity
    json = JSON.parse(response.body)
    assert_includes json["error"], "Name is required"
  end

  test "token accepts cyrillic names" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "Иван Петров" ]

    LivekitService.stub :new, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "Иван Петров" },
           as: :json

      assert_response :success
    end
  end

  test "token accepts names with numbers" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "User123" ]

    LivekitService.stub :new, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "User123" },
           as: :json

      assert_response :success
    end
  end

  test "token returns 503 when LiveKit is unavailable" do
    LivekitService.stub :new, -> { raise LivekitService::Error, "connection refused" } do
      post token_api_room_path(@room.room_name),
           params: { name: "John" },
           as: :json

      assert_response :service_unavailable
      json = JSON.parse(response.body)
      assert_equal "Failed to generate token", json["error"]
    end
  end

  test "token works without CSRF token (null_session)" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John" ]

    LivekitService.stub :new, mock_livekit do
      # No CSRF token in request - should still work
      post token_api_room_path(@room.room_name),
           params: { name: "John" }.to_json,
           headers: { "Content-Type" => "application/json" }

      assert_response :success
    end
  end
end
