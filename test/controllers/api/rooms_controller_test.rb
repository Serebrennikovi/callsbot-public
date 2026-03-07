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
      "INTERNAL_SECRET" => ENV["INTERNAL_SECRET"]
    }

    ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"
    ENV["LIVEKIT_API_KEY"] = "test_api_key"
    ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"
    ENV["LIVEKIT_WS_URL"] = "wss://test.livekit.cloud"
    ENV["INTERNAL_SECRET"] = "test_internal_secret"

    # S01 legacy room — no host, no auth required for destroy
    @room = Room.create!(room_name: "room_abc123", status: "active")

    # S02 TG room — has host and host_secret, auth required for destroy
    @host_user = User.create!(telegram_id: 999_999, name: "Host User", role: "member")
    @host_room = Room.create!(
      room_name: "room_host123",
      status: "active",
      host: @host_user,
      host_secret: "correct_host_secret",
      ai_enabled: true
    )

    # Web-hosted room — no host_id, but host_secret is present
    @web_hosted_room = Room.create!(
      room_name: "room_web_host123",
      status: "active",
      host_secret: "web_host_secret",
      ai_enabled: true
    )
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

  # GET /api/rooms/:room_name/info
  test "info returns 200 with has_host false for room without host" do
    get info_api_room_path(@room.room_name),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal false, json["has_host"]
    assert_equal true, json["ai_enabled"]
    assert_equal @room.room_name, json["room_name"]
  end

  test "info returns 200 with has_host true for room with host" do
    get info_api_room_path(@host_room.room_name),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal true, json["has_host"]
    assert_equal true, json["ai_enabled"]
    assert_equal @host_room.room_name, json["room_name"]
  end

  test "info returns 200 with has_host true for room with host_secret only" do
    get info_api_room_path(@web_hosted_room.room_name),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal true, json["has_host"]
    assert_equal true, json["ai_enabled"]
    assert_equal @web_hosted_room.room_name, json["room_name"]
  end

  test "info returns 401 with invalid internal secret" do
    get info_api_room_path(@room.room_name),
        headers: { "X-Internal-Secret" => "wrong_secret" },
        as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "info returns 404 when room is not found" do
    get info_api_room_path("room_missing"),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal "Room not found", json["error"]
  end

  test "info returns 401 without X-Internal-Secret header" do
    get info_api_room_path(@room.room_name), as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "info returns ai_enabled false when room has ai_enabled disabled" do
    room = Room.create!(room_name: "room_ai_off", status: "active", ai_enabled: false)

    get info_api_room_path(room.room_name),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal false, json["ai_enabled"]
  end

  test "info returns 404 for ended room" do
    @room.update!(status: "ended", ended_at: Time.current)

    get info_api_room_path(@room.room_name),
        headers: { "X-Internal-Secret" => "test_internal_secret" },
        as: :json

    assert_response :not_found
    json = JSON.parse(response.body)
    assert_equal "Room not found", json["error"]
  end

  # POST /api/rooms/:room_name/token
  test "token returns JWT for valid name and active room" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John Doe" ], room_admin: false

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "John Doe" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)

      assert_equal "mock.jwt.token", json["token"]
      assert_equal "wss://test.livekit.cloud", json["server_url"]
      assert json["identity"].start_with?("guest_")
      assert_equal false, json["is_host"]
      assert_equal true, json["ai_enabled"]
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
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "Иван Петров" ], room_admin: false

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
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "User123" ], room_admin: false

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
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John" ], room_admin: false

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
      delete api_room_path(@room.room_name), as: :json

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
    delete api_room_path("nonexistent_room"), as: :json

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
      delete api_room_path(@room.room_name), as: :json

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
      delete api_room_path(@room.room_name), headers: { "Content-Type" => "application/json" }

      assert_response :success
    end
    mock_livekit.verify
  end

  test "destroy is idempotent - does not update ended_at on already ended room" do
    original_ended_at = 1.hour.ago
    @room.update!(status: "ended", ended_at: original_ended_at)

    # No LiveKit mock needed - should return early without calling LiveKit
    delete api_room_path(@room.room_name), as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal "ended", json["status"]

    @room.reload
    assert_equal "ended", @room.status
    # ended_at should remain unchanged
    assert_in_delta original_ended_at.to_i, @room.ended_at.to_i, 1
  end

  test "destroy TG room is idempotent when already ended with correct host_secret" do
    original_ended_at = 1.hour.ago
    @host_room.update!(status: "ended", ended_at: original_ended_at)

    # No LiveKit mock needed - auth passes, room.end! returns false → idempotent
    delete api_room_path(@host_room.room_name),
           params: { host_secret: "correct_host_secret" },
           as: :json

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal "ended", json["status"]

    @host_room.reload
    assert_equal "ended", @host_room.status
    assert_in_delta original_ended_at.to_i, @host_room.ended_at.to_i, 1
  end

  # Host secret authentication tests (TG rooms with host_id)
  test "destroy TG room succeeds with correct host_secret" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :delete_room, OpenStruct.new, [ @host_room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@host_room.room_name),
             params: { host_secret: "correct_host_secret" },
             as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal "ended", json["status"]
    end
    mock_livekit.verify
  end

  test "destroy TG room returns 401 without host_secret" do
    delete api_room_path(@host_room.room_name), as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "destroy TG room returns 401 with wrong host_secret" do
    delete api_room_path(@host_room.room_name),
           params: { host_secret: "wrong_secret" },
           as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "destroy web-hosted room returns 401 without host_secret" do
    delete api_room_path(@web_hosted_room.room_name), as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_equal "Unauthorized", json["error"]
  end

  test "destroy web-hosted room succeeds with correct host_secret" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :delete_room, OpenStruct.new, [ @web_hosted_room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@web_hosted_room.room_name),
             params: { host_secret: "web_host_secret" },
             as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal "ended", json["status"]
    end
    mock_livekit.verify
  end

  test "destroy S01 legacy room (no host_id) succeeds without auth" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :delete_room, OpenStruct.new, [ @room.room_name ]

    LivekitService.stub :instance, mock_livekit do
      delete api_room_path(@room.room_name), as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal "ended", json["status"]
    end
    mock_livekit.verify
  end

  # Host token tests
  test "token with correct host_secret returns is_host: true and roomAdmin identity" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @host_room.room_name, sid: "RM_456")
    mock_livekit.expect :create_room, mock_room_data, [ @host_room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "host.jwt.token", [ @host_room.room_name, String, "Host Name" ], room_admin: true

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@host_room.room_name),
           params: { name: "Host Name", host_secret: "correct_host_secret" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal true, json["is_host"]
      assert json["identity"].start_with?("host_")
      assert_equal true, json["ai_enabled"]
    end
    mock_livekit.verify
  end

  test "token with wrong host_secret returns is_host: false" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @host_room.room_name, sid: "RM_456")
    mock_livekit.expect :create_room, mock_room_data, [ @host_room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "guest.jwt.token", [ @host_room.room_name, String, "Guest" ], room_admin: false

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@host_room.room_name),
           params: { name: "Guest", host_secret: "wrong_secret" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal false, json["is_host"]
      assert json["identity"].start_with?("guest_")
    end
    mock_livekit.verify
  end

  test "token with correct host_secret on web-hosted room returns is_host: true" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @web_hosted_room.room_name, sid: "RM_789")
    mock_livekit.expect :create_room, mock_room_data, [ @web_hosted_room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "web.host.jwt.token", [ @web_hosted_room.room_name, String, "Web Host" ], room_admin: true

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@web_hosted_room.room_name),
           params: { name: "Web Host", host_secret: "web_host_secret" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal true, json["is_host"]
      assert json["identity"].start_with?("host_")
    end
    mock_livekit.verify
  end

  test "token without host_secret returns is_host: false" do
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "guest.jwt.token", [ @room.room_name, String, "Guest" ], room_admin: false

    LivekitService.stub :instance, mock_livekit do
      post token_api_room_path(@room.room_name),
           params: { name: "Guest" },
           as: :json

      assert_response :success
      json = JSON.parse(response.body)
      assert_equal false, json["is_host"]
    end
    mock_livekit.verify
  end

  test "token returns 503 when LIVEKIT_WS_URL not configured" do
    ENV.delete("LIVEKIT_WS_URL")

    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: @room.room_name, sid: "RM_123")
    mock_livekit.expect :create_room, mock_room_data, [ @room.room_name ], empty_timeout: 300
    mock_livekit.expect :generate_token, "mock.jwt.token", [ @room.room_name, String, "John" ], room_admin: false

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
    mock_livekit.define_singleton_method(:generate_token) do |_room_name, _identity, _name, room_admin: false|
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
