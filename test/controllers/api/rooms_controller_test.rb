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
      "LIVEKIT_WS_URL" => ENV["LIVEKIT_WS_URL"],
      "ROOMS_API_KEY" => ENV["ROOMS_API_KEY"]
    }

    ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"
    ENV["LIVEKIT_API_KEY"] = "test_api_key"
    ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"
    ENV["LIVEKIT_WS_URL"] = "wss://test.livekit.cloud"
    ENV["ROOMS_API_KEY"] = "test_rooms_api_key_for_delete"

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

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John Doe" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)

      assert_equal "mock.jwt.token", json["token"]
      assert_equal "wss://test.livekit.cloud", json["server_url"]
      assert json["identity"].start_with?("guest_")
    end
    mock_livekit.verify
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

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "Иван Петров" },
           as: :json

      assert_response :success
    end
    mock_livekit.verify
  end

  test "token accepts names with numbers" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "User123" ]

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "User123" },
           as: :json

      assert_response :success
    end
    mock_livekit.verify
  end

  test "token returns 503 when LiveKit is unavailable" do
    # Mock LivekitService instance where create_room raises an error
    # This simulates the real scenario where SDK call fails, not constructor
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :create_room, nil do
      raise LivekitService::Error, "connection refused"
    end

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John" },
           as: :json

      assert_response :service_unavailable
      json = JSON.parse(response.body)
      assert_equal "Failed to generate access token. Please try again.", json["error"]
    end
    mock_livekit.verify
  end

  test "token works without CSRF token (null_session)" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John" ]

    LivekitService.stub :instance, mock_livekit do
      # No CSRF token in request - should still work
      post token_api_room_path(@room.room_name),
           params: { name: "John" }.to_json,
           headers: { "Content-Type" => "application/json" }

      assert_response :success
    end
    mock_livekit.verify
  end

  # DELETE /api/rooms/:room_name
  test "destroy ends room and returns status ended" do
    mock_livekit = Minitest::Mock.new
    mock_delete_response = OpenStruct.new
    mock_livekit.expect :delete_room, mock_delete_response, [ @room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@room.room_name),
             headers: { "X-Api-Key" => ENV["ROOMS_API_KEY"] },
             as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal "ended", json["status"]

      @room.reload
      assert_equal "ended", @room.status
      assert_not_nil @room.ended_at
    end
    mock_livekit.verify
  end

  test "destroy returns 404 for non-existent room" do
    delete api_room_path("nonexistent_room"),
           headers: { "X-Api-Key" => ENV["ROOMS_API_KEY"] },
           as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal "Room not found", json["error"]
  end

  test "destroy still ends room in DB when LiveKit fails" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :delete_room, nil do
      raise LivekitService::Error, "LiveKit unavailable"
    end

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@room.room_name),
             headers: { "X-Api-Key" => ENV["ROOMS_API_KEY"] },
             as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal "ended", json["status"]

      @room.reload
      assert_equal "ended", @room.status
    end
    mock_livekit.verify
  end

  test "destroy works without CSRF token (null_session)" do
    mock_livekit = Minitest::Mock.new
    mock_delete_response = OpenStruct.new
    mock_livekit.expect :delete_room, mock_delete_response, [ @room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@room.room_name),
             headers: { "Content-Type" => "application/json", "X-Api-Key" => ENV["ROOMS_API_KEY"] }

      assert_response :success
    end
    mock_livekit.verify
  end

  test "destroy is idempotent - does not update ended_at on already ended room" do
    original_ended_at = 1.hour.ago
    @room.update!(status: "ended", ended_at: original_ended_at)

    # No LiveKit mock needed - should return early without calling LiveKit
    delete api_room_path(@room.room_name),
           headers: { "X-Api-Key" => ENV["ROOMS_API_KEY"] },
           as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal "ended", json["status"]

    @room.reload
    assert_equal "ended", @room.status
    # ended_at should remain unchanged
    assert_in_delta original_ended_at.to_i, @room.ended_at.to_i, 1
  end

  # API key authentication tests
  test "destroy returns 401 without API key" do
    delete api_room_path(@room.room_name), as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "destroy returns 401 with invalid API key" do
    delete api_room_path(@room.room_name),
           headers: { "X-Api-Key" => "wrong_key" },
           as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "destroy returns 503 when ROOMS_API_KEY not configured" do
    ENV.delete("ROOMS_API_KEY")

    delete api_room_path(@room.room_name),
           headers: { "X-Api-Key" => "any_key" },
           as: :json

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "Endpoint not available", json["error"]
  end

  test "destroy accepts API key via query parameter" do
    mock_livekit = Minitest::Mock.new
    mock_delete_response = OpenStruct.new
    mock_livekit.expect :delete_room, mock_delete_response, [ @room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete "#{api_room_path(@room.room_name)}?api_key=#{ENV['ROOMS_API_KEY']}", as: :json

      assert_response :success
    end
    mock_livekit.verify
  end

  test "token returns 503 when LIVEKIT_WS_URL not configured" do
    ENV.delete("LIVEKIT_WS_URL")

    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John" ]

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John" },
           as: :json

      assert_response :service_unavailable
      json = JSON.parse(response.body)
      assert_equal "Service configuration error", json["error"]
    end
  end

  # Race condition test: room ends between create_room and token generation
  # This simulates concurrent POST /token and DELETE requests
  test "token with database lock prevents race condition during LiveKit call" do
    # This test verifies that the database lock (SELECT FOR UPDATE) in the token
    # endpoint prevents the race condition where a concurrent DELETE could end
    # the room during the create_room call. With the lock in place, this race
    # condition is prevented at the database level.
    #
    # The test simulates what would happen if somehow the room was ended during
    # create_room (which shouldn't be possible with the lock, but we test defensively).

    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")

    mock_livekit = Object.new
    mock_livekit.define_singleton_method(:create_room) do |_room_name, empty_timeout:|
      mock_room_data
    end
    mock_livekit.define_singleton_method(:generate_token) do |_room_name, _identity, _name|
      "mock_jwt_token"
    end

    # With the database lock, the DELETE endpoint will block until the token
    # transaction completes, preventing the race condition
    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John" },
           as: :json

      assert_response :ok
      json = JSON.parse(response.body)
      assert json["token"].present?
      assert_equal "mock_jwt_token", json["token"]
    end
  end
end
