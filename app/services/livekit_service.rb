# frozen_string_literal: true

# Service wrapper for LiveKit Server SDK
# Provides methods for room management and token generation
class LivekitService
  class Error < StandardError; end

  def initialize
    @api_key = ENV.fetch("LIVEKIT_API_KEY")
    @api_secret = ENV.fetch("LIVEKIT_API_SECRET")
    @room_client = LiveKit::RoomServiceClient.new(
      ENV.fetch("LIVEKIT_URL"),
      api_key: @api_key,
      api_secret: @api_secret
    )
  end

  # Creates a room on LiveKit server (idempotent - returns existing room if already exists)
  # @param room_name [String] The unique room name
  # @param empty_timeout [Integer] Timeout in seconds after room becomes empty (default: 300)
  # @return [LiveKit::Proto::Room] The created or existing room
  # @raise [LivekitService::Error] if LiveKit returns an error
  def create_room(room_name, empty_timeout: 300)
    response = @room_client.create_room(room_name, empty_timeout: empty_timeout)
    unwrap!(response)
  end

  # Generates a JWT access token for joining a room
  # @param room_name [String] The room name to join
  # @param identity [String] Unique participant identity
  # @param name [String] Display name for the participant
  # @param room_admin [Boolean] Whether participant has admin rights (default: false)
  # @return [String] JWT token
  def generate_token(room_name, identity, name, room_admin: false)
    token = LiveKit::AccessToken.new(api_key: @api_key, api_secret: @api_secret)
    token.identity = identity
    token.name = name
    token.video_grant = LiveKit::VideoGrant.new(
      roomJoin: true,
      room: room_name,
      canPublish: true,
      canSubscribe: true,
      canPublishData: true,
      roomAdmin: room_admin
    )
    token.to_jwt
  end

  # Deletes a room and disconnects all participants
  # @param room_name [String] The room name to delete
  # @return [LiveKit::Proto::DeleteRoomResponse] Empty response on success
  # @raise [LivekitService::Error] if LiveKit returns an error
  def delete_room(room_name)
    response = @room_client.delete_room(room: room_name)
    unwrap!(response)
  end

  # Lists all active rooms on the LiveKit server
  # @return [Array<LiveKit::Proto::Room>] List of active rooms
  # @raise [LivekitService::Error] if LiveKit returns an error
  def list_rooms
    response = @room_client.list_rooms
    unwrap!(response).rooms
  end

  private

  def unwrap!(response)
    raise Error, "LiveKit error: #{response.error}" if response.error
    response.data
  end
end
