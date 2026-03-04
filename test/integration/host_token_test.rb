# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"
require "base64"
require "json"

# Integration tests for Host Token and End for Everyone flows (S02).
# Tests hit the Rails API endpoints directly (not via webhook) and verify:
# - Host JWT contains roomAdmin: true
# - Guest JWT contains roomAdmin: false
# - DELETE /api/rooms/:room_name with valid host_secret ends the room
# - DELETE without valid host_secret is rejected with 401
class HostTokenTest < ActionDispatch::IntegrationTest
  setup do
    setup_livekit_env
  end

  teardown do
    teardown_livekit_env
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Decode JWT payload without verifying signature (test-only).
  # Handles URL-safe Base64 with missing padding.
  def jwt_payload(token)
    encoded = token.split(".")[1]
    padded  = encoded + "=" * ((4 - encoded.length % 4) % 4)
    JSON.parse(Base64.urlsafe_decode64(padded))
  end

  # Partial LiveKit mock: real generate_token, mocked create_room
  def partial_livekit_mock(room_name:, real_livekit: LivekitService.instance)
    mock = Minitest::Mock.new
    mock.expect :create_room, OpenStruct.new(name: room_name), [ String ], empty_timeout: 300

    partial = Object.new
    partial.define_singleton_method(:create_room) { |*a, **k| mock.create_room(*a, **k) }
    partial.define_singleton_method(:generate_token) { |*a, **k| real_livekit.generate_token(*a, **k) }

    [ partial, mock ]
  end

  # ---------------------------------------------------------------------------
  # AC: Host token — joining with correct host_secret returns roomAdmin JWT
  # ---------------------------------------------------------------------------

  test "host token: valid host_secret → is_host: true, identity host_, roomAdmin JWT" do
    room = rooms(:one) # host_secret: "secret123"

    partial, mock_lk = partial_livekit_mock(room_name: room.room_name)

    LivekitService.stub :instance, partial do
      post token_api_room_path(room.room_name),
        params: { name: "Room Host", host_secret: "secret123" },
        as: :json
    end

    assert_response :success
    json = JSON.parse(response.body)

    assert json["is_host"], "Response should have is_host: true for correct host_secret"
    assert json["token"].present?, "Token should be present"
    assert json["identity"].start_with?("host_"), "Identity should start with 'host_'"
    assert_equal "wss://test.livekit.cloud", json["server_url"]

    # Verify JWT payload contains roomAdmin: true
    payload     = jwt_payload(json["token"])
    video_grant = payload["video"]
    assert_not_nil video_grant, "JWT should contain video grant"
    assert video_grant["roomAdmin"], "JWT roomAdmin should be true for host"
    assert_equal room.room_name, video_grant["room"], "JWT should reference correct room"

    mock_lk.verify
  end

  # ---------------------------------------------------------------------------
  # AC: Guest token — joining without host_secret returns non-admin JWT
  # ---------------------------------------------------------------------------

  test "guest token: no host_secret → is_host: false, identity guest_, roomAdmin false" do
    room = rooms(:one) # has host_secret, but we don't supply it

    partial, mock_lk = partial_livekit_mock(room_name: room.room_name)

    LivekitService.stub :instance, partial do
      post token_api_room_path(room.room_name),
        params: { name: "Guest User" },
        as: :json
    end

    assert_response :success
    json = JSON.parse(response.body)

    assert_not json["is_host"], "Response should have is_host: false for guest"
    assert json["identity"].start_with?("guest_"), "Identity should start with 'guest_'"

    payload     = jwt_payload(json["token"])
    video_grant = payload["video"]
    assert_not_nil video_grant
    assert_not video_grant["roomAdmin"], "JWT roomAdmin should be false for guest"

    mock_lk.verify
  end

  # ---------------------------------------------------------------------------
  # AC: End for Everyone — host DELETE with valid host_secret ends room
  # ---------------------------------------------------------------------------

  test "End for Everyone: host DELETE with host_secret → room ended, LiveKit deleted" do
    room = rooms(:one) # host_id present, host_secret: "secret123"
    assert_equal "active", room.status

    mock_lk = Minitest::Mock.new
    mock_lk.expect :delete_room, nil, [ room.room_name ]

    LivekitService.stub :instance, mock_lk do
      delete api_room_path(room.room_name),
        params: { host_secret: "secret123" },
        as: :json
    end

    assert_response :success
    json = JSON.parse(response.body)
    assert_equal "ended", json["status"]

    room.reload
    assert_equal "ended", room.status
    assert_not_nil room.ended_at

    mock_lk.verify
  end

  # ---------------------------------------------------------------------------
  # AC: End for Everyone (guest) — wrong host_secret → 401 Unauthorized
  # ---------------------------------------------------------------------------

  test "End for Everyone (guest): wrong host_secret → 401, room stays active" do
    room = rooms(:one)

    delete api_room_path(room.room_name),
      params: { host_secret: "wrongsecret" },
      as: :json

    assert_response :unauthorized
    json = JSON.parse(response.body)
    assert_includes json["error"].downcase, "unauthorized"

    room.reload
    assert_equal "active", room.status, "Room should remain active after rejected DELETE"
  end

  test "End for Everyone (guest): missing host_secret → 401, room stays active" do
    room = rooms(:one)

    delete api_room_path(room.room_name),
      as: :json

    assert_response :unauthorized

    room.reload
    assert_equal "active", room.status
  end
end
