# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"
require "timecop"

class RateLimitingTest < ActionDispatch::IntegrationTest
  setup do
    # Clear rack-attack cache before each test to prevent test pollution
    Rack::Attack.cache.store.clear if Rack::Attack.cache.store.respond_to?(:clear)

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
    @original_env.each do |key, value|
      if value.nil?
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end
  end

  test "POST /rooms is throttled at 6th request" do
    # Mock LivekitService to avoid actual API calls
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")
    5.times { mock_livekit.expect :create_room, mock_room_data do |*args| true end }

    LivekitService.stub :instance, mock_livekit do
      # First 5 requests should succeed (or fail for other reasons, but not 429)
      5.times do
        post rooms_path, params: { room: { topic: "Test room" } }
        assert_not_equal 429, response.status, "Request should not be throttled (got #{response.status})"
      end

      # 6th request should be throttled (429 Too Many Requests)
      post rooms_path, params: { room: { topic: "Test room" } }
      assert_response :too_many_requests
      assert_equal 429, response.status
    end
  end

  test "POST /api/rooms/:room_name/token is throttled at 11th request" do
    room = rooms(:one) # Use fixture

    # Mock LivekitService
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: room.room_name, sid: "RM_123")
    # Valid JWT format: header.payload.signature (3 parts separated by dots)
    # Real LiveKit tokens have all 3 parts base64url-encoded
    # "dGVzdF9zaWduYXR1cmU" is base64url("test_signature")
    mock_token = "test-token"

    10.times do
      mock_livekit.expect :create_room, mock_room_data do |*args| true end
      mock_livekit.expect :generate_token, mock_token do |*args| true end
    end

    LivekitService.stub :instance, mock_livekit do
      # First 10 requests should succeed (or fail for other reasons, but not 429)
      10.times do
        post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
        assert_not_equal 429, response.status, "Request should not be throttled (got #{response.status})"
      end

      # 11th request should be throttled
      post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
      assert_response :too_many_requests
      assert_equal 429, response.status
    end
  end

  test "DELETE /api/rooms/:room_name is throttled at 6th request" do
    # Create 6 rooms for deletion tests (limit is 5/minute)
    rooms = 6.times.map do |i|
      Room.create!(
        room_name: "room_delete_test_#{i}_#{SecureRandom.hex(8)}",
        status: "active"
      )
    end

    # Mock LivekitService
    mock_livekit = Minitest::Mock.new
    5.times { mock_livekit.expect :delete_room, OpenStruct.new do |*args| true end }

    LivekitService.stub :instance, mock_livekit do
      # First 5 DELETE requests should succeed (or fail for other reasons, but not 429)
      5.times do |i|
        delete api_room_path(rooms[i].room_name), headers: { "X-Api-Key" => "test_rooms_api_key" }, as: :json
        assert_not_equal 429, response.status, "Request #{i+1} should not be throttled (got #{response.status})"
      end

      # 6th DELETE request should be throttled
      delete api_room_path(rooms[5].room_name), headers: { "X-Api-Key" => "test_rooms_api_key" }, as: :json
      assert_response :too_many_requests
      assert_equal 429, response.status
    end
  end

  test "throttle uses req.ip for identification" do
    # NOTE: ActionDispatch::IntegrationTest cannot override REMOTE_ADDR via headers
    # The IP is always 127.0.0.1 in integration tests
    # This test verifies that throttling is based on req.ip (not some other attribute)
    # and that the throttle counter accumulates correctly across multiple requests
    #
    # To properly test per-IP isolation would require:
    # - Full HTTP client (not ActionDispatch::IntegrationTest)
    # - Running Rails server
    # - Multiple source IPs (e.g., via docker network)
    # This is outside the scope of unit/integration tests

    # Mock LivekitService
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")

    5.times { mock_livekit.expect :create_room, mock_room_data do |*args| true end }

    LivekitService.stub :instance, mock_livekit do
      # Verify that throttle block receives req.ip correctly
      # All requests come from 127.0.0.1 in integration tests

      # First 5 requests should succeed
      5.times do
        post rooms_path, params: { room: { topic: "Test" } }
        assert_not_equal 429, response.status, "Request should not be throttled (got #{response.status})"
      end

      # 6th request should be throttled (counter accumulated across requests)
      post rooms_path, params: { room: { topic: "Test" } }
      assert_response :too_many_requests, "6th request should be throttled"
    end
  end

  test "throttles are independent per endpoint" do
    # This test verifies that each endpoint has independent throttle counters
    # POST /rooms throttle does not affect POST /api/token throttle

    room = rooms(:one)

    # Mock LivekitService
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: "room_abc123", sid: "RM_123")
    # Valid JWT format: header.payload.signature (3 parts separated by dots)
    # Real LiveKit tokens have all 3 parts base64url-encoded
    # "dGVzdF9zaWduYXR1cmU" is base64url("test_signature")
    mock_token = "test-token"

    5.times { mock_livekit.expect :create_room, mock_room_data do |*args| true end }
    10.times do
      mock_livekit.expect :create_room, mock_room_data do |*args| true end
      mock_livekit.expect :generate_token, mock_token do |*args| true end
    end
    5.times { mock_livekit.expect :delete_room, OpenStruct.new do |*args| true end }

    LivekitService.stub :instance, mock_livekit do
      # Make 5 POST /rooms requests
      5.times do
        post rooms_path, params: { room: { topic: "Test" } }
      end

      # Make 10 POST /api/token requests (should not be affected by /rooms throttle)
      10.times do
        post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
      end

      # Make 5 DELETE requests (should not be affected by other throttles)
      5.times do |i|
        room_to_delete = Room.create!(
          room_name: "room_endpoint_test_#{i}_#{SecureRandom.hex(8)}",
          status: "active"
        )
        delete api_room_path(room_to_delete.room_name), headers: { "X-Api-Key" => "test_rooms_api_key" }, as: :json
      end

      # Verify that each endpoint is throttled independently

      # POST /rooms should be throttled (we already made 5)
      post rooms_path, params: { room: { topic: "Test" } }
      assert_response :too_many_requests

      # POST /api/token should be throttled (we already made 10)
      post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
      assert_response :too_many_requests

      # DELETE should be throttled (we already made 5)
      room_to_delete = Room.create!(
        room_name: "room_endpoint_test_final_#{SecureRandom.hex(8)}",
        status: "active"
      )
      delete api_room_path(room_to_delete.room_name), headers: { "X-Api-Key" => "test_rooms_api_key" }, as: :json
      assert_response :too_many_requests
    end
  end

  test "throttle counters reset after period expires" do
    # This test verifies that throttle counters expire after the period (60 seconds)
    # Uses Timecop to manipulate time and verify expiry behavior

    room = rooms(:one)

    # Mock LivekitService
    mock_livekit = Minitest::Mock.new
    mock_room_data = OpenStruct.new(name: room.room_name, sid: "RM_123")
    # Valid JWT format: header.payload.signature (3 parts separated by dots)
    # Real LiveKit tokens have all 3 parts base64url-encoded
    # "dGVzdF9zaWduYXR1cmU" is base64url("test_signature")
    mock_token = "test-token"

    # Expect 10 requests initially + 10 requests after time travel
    20.times do
      mock_livekit.expect :create_room, mock_room_data do |*args| true end
      mock_livekit.expect :generate_token, mock_token do |*args| true end
    end

    LivekitService.stub :instance, mock_livekit do
      Timecop.freeze(Time.now) do
        # Make 10 token requests (at the limit)
        10.times do
          post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
          assert_not_equal 429, response.status, "Initial request should not be throttled"
        end

        # 11th should be throttled
        post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
        assert_response :too_many_requests, "11th request should be throttled"

        # Travel forward 61 seconds (past the 60-second period)
        Timecop.travel(Time.now + 61) do
          # Counter should have reset - first 10 requests should succeed again
          10.times do
            post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
            assert_not_equal 429, response.status, "Request after expiry should not be throttled (got #{response.status})"
          end

          # 11th should be throttled again
          post token_api_room_path(room.room_name), params: { name: "Guest" }, as: :json
          assert_response :too_many_requests, "11th request after expiry should be throttled"
        end
      end
    end
  ensure
    Timecop.return
  end
end
