# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"

class FullFlowTest < ActionDispatch::IntegrationTest
  setup do
    # Set up LiveKit env vars for tests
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
    ENV["ROOMS_API_KEY"] = "test_rooms_api_key"
  end

  teardown do
    # MEDIUM FIX: Test isolation — clear Rack::Attack cache in teardown with ensure
    # CLB-T010 review pass 4: setup does NOT protect against failed teardown
    # If test raises exception, next test gets "dirty" cache
    # Rails does not guarantee setup cleanup, use ensure block
    begin
      # MEDIUM FIX: Distinguish between nil (missing) and empty string (CLB-T010 review pass 4)
      # LivekitService:46 uses ENV.fetch which raises KeyError for missing keys
      # If original ENV["KEY"] = "" (empty string) and we delete it, fetch will raise
      @original_env.each do |key, value|
        if value.nil?
          ENV.delete(key)
        elsif value == ""
          ENV[key] = ""  # Restore empty string (not same as delete)
        else
          ENV[key] = value
        end
      end
    ensure
      # Clear rack-attack cache AFTER test (even if test raised exception)
      Rack::Attack.cache.store.clear if Rack::Attack.cache.store.respond_to?(:clear)
    end
  end

  # AC: Integration happy path: create room → open join page → get token → verify response
  test "full happy path: create room, open join page, get token" do
    # HIGH FIX + MEDIUM FIX: Use REAL generate_token instead of mock to verify:
    # 1. room_admin: false keyword argument (HIGH — Minitest::Mock doesn't verify keywords)
    # 2. JWT signature correctness (MEDIUM — mock token had invalid signature)
    # Real generate_token uses test ENV secrets (line 23) and produces valid JWT

    # Mock only create_room (external API), use real generate_token (internal logic)
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_test_full_flow", sid: "RM_123")

    # CRITICAL FIX: Verify empty_timeout: 300 parameter (CLB-S01:174, sdk_reference.md:296)
    # Integration test must verify critical LiveKit room lifecycle parameter
    # Two create_room calls: (1) RoomsController#create, (2) Api::RoomsController#token (lazy creation)
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300

    # Use real generate_token (no mock) to verify keyword args and signature
    # Save reference to real LivekitService BEFORE stubbing to avoid infinite recursion
    real_livekit = LivekitService.instance

    # Hybrid approach: partial mock (mock create_room, real generate_token)
    partial_mock = Object.new
    partial_mock.define_singleton_method(:create_room) do |*args, **kwargs|
      mock_livekit.create_room(*args, **kwargs)
    end
    partial_mock.define_singleton_method(:generate_token) do |*args, **kwargs|
      real_livekit.generate_token(*args, **kwargs)
    end

    LivekitService.stub :instance, partial_mock do
      # Step 1: Create room via POST /rooms
      post rooms_path, params: { room: { topic: "Full Flow Test" } }
      assert_response :redirect

      # Extract room_name from redirect location
      follow_redirect!
      assert_response :success
      room_name = @request.path.split("/").last

      # Verify room was created in database
      room = Room.find_by(room_name: room_name)
      assert_not_nil room
      assert_equal "active", room.status
      assert_equal "Full Flow Test", room.topic

      # Step 2: Open join page (GET /rooms/:room_name)
      get room_path(room_name)
      assert_response :success
      # Verify React root element is present (not ended room message)
      assert_select "div#livekit-root", 1

      # Step 3: Get token (POST /api/rooms/:room_name/token)
      post token_api_room_path(room_name), params: { name: "Test User" }, as: :json
      assert_response :success

      # MEDIUM FIX: Ensure response is JSON before parsing (CLB-T010 review pass 4)
      # If Rack::Attack returns 429, response.body is plain text, JSON.parse raises
      assert_equal "application/json", response.media_type, "Expected JSON response"
      json_response = JSON.parse(response.body)
      # Verify token is valid JWT (3 parts: header.payload.signature)
      assert_match /\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/, json_response["token"]
      assert_equal "wss://test.livekit.cloud", json_response["server_url"]
      assert json_response["identity"].start_with?("guest_")
    end

    mock_livekit.verify
  end

  # AC: Integration room ended: create → end → try join → shows "ended" message
  test "room ended scenario: cannot join ended room" do
    # Use fixture room that is already ended
    room = rooms(:ended)
    assert_equal "ended", room.status

    # Join page for ended room should show "room has ended" message (200 OK)
    get room_path(room.room_name)
    assert_response :success
    assert_select "h2", text: "This room has ended"

    # MEDIUM FIX: Verify React component is NOT mounted for ended room
    # CLB-S01:200-211 and app/views/rooms/show.html.erb:9-17 specify no React mount for ended rooms
    assert_select "div#livekit-root", count: 0
    assert_select "script[src*='room']", count: 0

    # Try to get token for ended room → 404
    post token_api_room_path(room.room_name), params: { name: "Test User" }, as: :json
    assert_response :not_found
  end

  # AC: Integration invalid name: token с пустым name → 422
  test "invalid name validation: empty name returns 422" do
    room = rooms(:one)

    # HIGH FIX: Verify LivekitService is NOT called during validation failure
    # Original mock had expectations but no verify — allowed false positives
    call_count = 0
    real_livekit = LivekitService.instance  # Save reference BEFORE stubbing

    mock_livekit = Object.new
    mock_livekit.define_singleton_method(:create_room) do |*args, **kwargs|
      call_count += 1
      OpenStruct.new(name: room.room_name, sid: "RM_123")
    end
    # Add generate_token for valid unicode name test (last test case)
    mock_livekit.define_singleton_method(:generate_token) do |*args, **kwargs|
      real_livekit.generate_token(*args, **kwargs)
    end

    LivekitService.stub :instance, mock_livekit do
      # Test empty string
      post token_api_room_path(room.room_name), params: { name: "" }, as: :json
      assert_response :unprocessable_entity
      assert_equal "application/json", response.media_type
      json_response = JSON.parse(response.body)
      assert_includes json_response["error"], "Name"

      # Test whitespace-only name
      post token_api_room_path(room.room_name), params: { name: "   " }, as: :json
      assert_response :unprocessable_entity

      # Test missing name parameter
      post token_api_room_path(room.room_name), params: {}, as: :json
      assert_response :unprocessable_entity

      # MEDIUM FIX: Add edge case tests (CLB-T010 review pass 4)
      # Api::RoomsController:15 NAME_REGEX = /\A[\p{L}\p{N}\s]+\z/
      # (1) Special characters should return 422
      post token_api_room_path(room.room_name), params: { name: "Test@User#" }, as: :json
      assert_response :unprocessable_entity

      # (2) Exceeding max length (30) should return 422
      post token_api_room_path(room.room_name), params: { name: "A" * 31 }, as: :json
      assert_response :unprocessable_entity

      # (3) Unicode letters (Cyrillic) should return 200 (NAME_REGEX allows \p{L})
      # No mock expectation needed — validation passes, but we don't create room in this test
      post token_api_room_path(room.room_name), params: { name: "Пользователь" }, as: :json
      assert_response :success, "Unicode letters should be allowed by NAME_REGEX"
    end

    # Verify LivekitService.create_room was called ONLY for valid unicode name (once)
    assert_equal 1, call_count, "LivekitService.create_room should be called only for valid name (unicode test)"
  end

  # AC: Integration rate limiting: 6-й POST /rooms подряд → 429
  # HIGH FIX: Implement AC4 in scope file (CLB-T010:32 requires test in full_flow_test.rb)
  test "rate limiting: 6th POST /rooms returns 429" do
    # Mock LivekitService for successful room creation
    mock_livekit = Minitest::Mock.new
    5.times do
      mock_room_data = OpenStruct.new(name: "room_#{SecureRandom.hex(8)}", sid: "RM_#{SecureRandom.hex(4)}")
      mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300
    end

    LivekitService.stub :instance, mock_livekit do
      # First 5 requests should succeed (POST /rooms throttle: 5 req/min)
      5.times do |i|
        post rooms_path, params: { room: { topic: "Rate Limit Test #{i + 1}" } }
        assert_response :redirect, "Request #{i + 1} should succeed"
      end

      # 6th request should be rate limited
      # MEDIUM FIX: Rack::Attack returns plain text, not JSON (CLB-T010 review pass 4)
      post rooms_path, params: { room: { topic: "Rate Limit Test 6" } }
      assert_response :too_many_requests
      # rack_attack.rb:77 throttled_responder returns plain text "Too Many Requests\n"
      assert_match /Too Many Requests/, response.body
    end

    mock_livekit.verify
  end

  # AC: Integration room cleanup: create room → удалить на LiveKit → запустить RoomCleanupJob → DB status = ended
  test "room cleanup job flow: sync LiveKit to DB for stale rooms" do
    # HIGH FIX: Rails ignores explicit created_at in create! — use update_column instead
    # ActiveRecord::Timestamp sets created_at BEFORE validations, ignoring params
    # MEDIUM FIX: Test both stale (should end) and fresh (should NOT end) rooms
    # CLB-T010 review: verify RoomCleanupJob respects STALE_THRESHOLD filter
    stale_room = Room.create!(
      room_name: "room_cleanup_stale_#{SecureRandom.hex(8)}",
      status: "active",
      topic: "Stale Room"
    )
    stale_room.update_column(:created_at, 15.minutes.ago)  # Older than STALE_THRESHOLD (10 minutes)

    fresh_room = Room.create!(
      room_name: "room_cleanup_fresh_#{SecureRandom.hex(8)}",
      status: "active",
      topic: "Fresh Room"
    )
    fresh_room.update_column(:created_at, 5.minutes.ago)  # Younger than STALE_THRESHOLD — should NOT be processed

    # CRITICAL FIX: Mock list_rooms returns SDK-compatible structure with .rooms attribute
    # LivekitService:132 calls unwrap!(response).rooms — mock must match this API
    # RoomCleanupJob:57 calls livekit_rooms.map(&:name) — mock must return objects with .name
    mock_livekit = Minitest::Mock.new
    # Empty rooms array = neither room exists on LiveKit (simulating deletion)
    mock_livekit.expect :list_rooms, OpenStruct.new(rooms: [])

    LivekitService.stub :instance, mock_livekit do
      # Run the cleanup job
      RoomCleanupJob.perform_now

      # Verify stale room was marked as ended
      stale_room.reload
      assert_equal "ended", stale_room.status
      assert_not_nil stale_room.ended_at

      # Verify fresh room was NOT touched (not old enough for cleanup)
      fresh_room.reload
      assert_equal "active", fresh_room.status, "Fresh room should not be processed by cleanup job"
      assert_nil fresh_room.ended_at
    end

    mock_livekit.verify
  end

  # MEDIUM FIX: Add missing test for DELETE idempotency (CLB-T010 review pass 4)
  # Api::RoomsController#destroy:98-100 returns idempotent 200 response if room already ended
  test "DELETE room idempotency: deleting already ended room returns 200" do
    room = rooms(:ended)
    assert_equal "ended", room.status

    # First DELETE should succeed (even though room already ended)
    # API key is set in setup (line 25): ENV["ROOMS_API_KEY"] = "test_rooms_api_key"
    # Api::RoomsController:121 checks request.headers["X-Api-Key"]
    delete api_room_path(room.room_name),
      headers: { "X-Api-Key" => "test_rooms_api_key" },
      as: :json
    assert_response :success
    json_response = JSON.parse(response.body)
    assert_equal "ended", json_response["status"]

    # Second DELETE should also succeed with same response (idempotent)
    delete api_room_path(room.room_name),
      headers: { "X-Api-Key" => "test_rooms_api_key" },
      as: :json
    assert_response :success
    json_response = JSON.parse(response.body)
    assert_equal "ended", json_response["status"]
  end

  # MEDIUM FIX: Add missing test for DB save failure compensation (CLB-T010 review pass 4)
  # RoomsController#create:29-36 deletes LiveKit room if @room.save fails
  # NOTE: Room model has minimal validations (only uniqueness + status), hard to trigger save failure
  # Best test: duplicate room_name (uniqueness violation)
  test "POST /rooms with DB save failure: compensates by deleting LiveKit room" do
    # Create first room to trigger uniqueness validation on second attempt
    existing_room = Room.create!(room_name: "room_duplicate_test", status: "active")

    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_duplicate_test", sid: "RM_123")

    # Expect create_room (will succeed)
    mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300
    # Expect delete_room (compensation after save fails due to uniqueness)
    mock_livekit.expect :delete_room, nil, [ String ]

    LivekitService.stub :instance, mock_livekit do
      # Stub SecureRandom to return predictable room_name
      SecureRandom.stub :alphanumeric, "duplicate_test" do
        post rooms_path, params: { room: { topic: "Duplicate Room" } }
        assert_response :unprocessable_entity
        assert_select "div", text: /Could not create room/
      end
    end

    # Verify both create_room and delete_room were called
    mock_livekit.verify
  end
end
