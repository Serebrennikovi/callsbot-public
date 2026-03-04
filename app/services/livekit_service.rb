# frozen_string_literal: true

require "livekit"

# Service wrapper for LiveKit Server SDK
# Provides methods for room management and token generation
#
# SDK v0.9 uses Twirp and returns Twirp::ClientResp with .data and .error
# All RPC calls are wrapped with timeout and error handling
class LivekitService
  class Error < StandardError; end

  # Default timeout for LiveKit API calls (seconds)
  DEFAULT_TIMEOUT = 5

  # Thread-safe singleton instance for connection reuse
  # Uses double-checked locking that works correctly on MRI (GIL) and JRuby/TruffleRuby
  @instance_mutex = Mutex.new

  def self.instance
    # First check without lock (fast path)
    instance = @instance
    return instance if instance

    @instance_mutex.synchronize do
      # Re-check inside lock to prevent double initialization
      @instance ||= new
    end
  end

  # Reset singleton instance (for testing only)
  def self.reset_instance!
    @instance_mutex.synchronize do
      @instance = nil
    end
    # Also clean up thread-local client
    Thread.current[:livekit_room_client] = nil
  end

  # Faraday timeout configuration (seconds)
  # These protect health checks from hanging indefinitely
  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 5

  def initialize
    @api_key = ENV.fetch("LIVEKIT_API_KEY")
    @api_secret = ENV.fetch("LIVEKIT_API_SECRET")
    @livekit_url = ENV.fetch("LIVEKIT_URL")

    # Note: @room_client is NOT thread-safe for concurrent requests.
    # For thread safety, we use thread-local clients (see room_client method).
    # This shared client is kept for backwards compatibility but should not be used
    # in multi-threaded contexts (Puma + Sidekiq).
    @mutex = Mutex.new
  end

  # Thread-local room client to prevent race conditions with shared Faraday connection
  # Each thread gets its own RoomServiceClient instance
  #
  # Timeout configuration: The LiveKit Ruby SDK (livekit-server-sdk v0.9.x) uses
  # Twirp for RPC, which internally uses Faraday. We configure Net::HTTP adapter
  # with explicit timeouts by monkey-patching the Faraday connection after creation.
  # This provides fail-fast behavior (5s timeout) instead of relying on Ruby's
  # unreliable Timeout.timeout or Net::HTTP's default 60s timeout.
  def room_client
    Thread.current[:livekit_room_client] ||= begin
      client = LiveKit::RoomServiceClient.new(
        @livekit_url,
        api_key: @api_key,
        api_secret: @api_secret
      )

      # Monkey-patch: Configure Faraday connection with explicit timeouts
      # The SDK's Twirp::Client exposes #conn (Faraday::Connection)
      # We set open_timeout and timeout (read_timeout) to fail fast
      if client.respond_to?(:conn) && client.conn.is_a?(Faraday::Connection)
        client.conn.options.timeout = READ_TIMEOUT  # read timeout
        client.conn.options.open_timeout = OPEN_TIMEOUT  # connection timeout
      end

      client
    end
  end

  # Creates a room on LiveKit server (idempotent - returns existing room if already exists)
  # @param room_name [String] The unique room name
  # @param empty_timeout [Integer] Timeout in seconds after room becomes empty (default: 300)
  # @return [LiveKit::Proto::Room] The created or existing room
  # @raise [LivekitService::Error] if LiveKit returns an error or times out
  def create_room(room_name, empty_timeout: 300)
    response = with_timeout { room_client.create_room(room_name, empty_timeout: empty_timeout) }
    unwrap!(response)
  rescue Faraday::Error => e
    raise Error, "LiveKit create_room failed: #{e.message}"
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
  # @raise [LivekitService::Error] if LiveKit returns an error or times out
  def delete_room(room_name)
    response = with_timeout { room_client.delete_room(room: room_name) }
    unwrap!(response)
  rescue Faraday::Error => e
    raise Error, "LiveKit delete_room failed: #{e.message}"
  end

  # Lists all active rooms on the LiveKit server
  # @return [Array<LiveKit::Proto::Room>] List of active rooms
  # @raise [LivekitService::Error] if LiveKit returns an error or times out
  def list_rooms
    response = with_timeout { room_client.list_rooms }
    unwrap!(response).rooms
  rescue Faraday::Error => e
    raise Error, "LiveKit list_rooms failed: #{e.message}"
  end

  private

  # Wraps SDK calls with a timeout to prevent blocking workers
  # Uses Timeout.timeout which raises Timeout::Error (subclass of StandardError)
  def with_timeout(seconds: DEFAULT_TIMEOUT, &block)
    Timeout.timeout(seconds, &block)
  rescue Timeout::Error
    raise Error, "LiveKit request timed out after #{seconds}s"
  end

  # Unwraps Twirp::ClientResp — raises Error if response contains error
  # @param response [Twirp::ClientResp] Response from Twirp RPC call
  # @return [Object] The unwrapped .data payload
  # @raise [LivekitService::Error] if response contains a Twirp error
  def unwrap!(response)
    raise Error, "LiveKit error: #{response.error}" if response.error
    response.data
  end
end
