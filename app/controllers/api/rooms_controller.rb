# frozen_string_literal: true

module Api
  class RoomsController < ApplicationController
    # Allow ALL browsers/clients (fetch, mobile apps, API consumers)
    # Overrides ApplicationController's allow_browser versions: :modern
    allow_browser versions: :all
    # Skip CSRF verification for JSON API endpoints
    protect_from_forgery with: :null_session

    # Require API key authentication for destructive actions (S01 interim security)
    # In S02, this will be replaced with host token authentication
    before_action :authenticate_api_key!, only: [:destroy]

    NAME_REGEX = /\A[\p{L}\p{N}\s]+\z/
    NAME_MIN_LENGTH = 1
    NAME_MAX_LENGTH = 30

    # POST /api/rooms/:room_name/token
    #
    # Race condition mitigation:
    # Use database lock (SELECT FOR UPDATE) to prevent concurrent DELETE from
    # ending the room while we're creating it on LiveKit. This ensures atomicity
    # of the status check + create_room operation.
    def token
      name = params[:name].to_s.strip

      unless valid_name?(name)
        return render json: { error: "Name is required (1-30 characters, letters, numbers, and spaces only)" }, status: :unprocessable_entity
      end

      begin
        livekit = LivekitService.instance
        jwt_token = nil
        identity = nil

        Room.transaction do
          # Acquire database lock to prevent race with DELETE endpoint
          room = Room.lock.find_by(room_name: params[:room_name])

          unless room&.active?
            return render json: { error: "Room not found or ended" }, status: :not_found
          end

          # Lazy creation: ensure LiveKit room exists (idempotent)
          livekit.create_room(room.room_name, empty_timeout: 300)

          identity = "guest_#{SecureRandom.alphanumeric(8)}"
          jwt_token = livekit.generate_token(room.room_name, identity, name)
        end

        # MEDIUM FIX: Strip whitespace from ENV["LIVEKIT_WS_URL"] (CLB-T010 review pass 4)
        # RoomsController#show:58 strips whitespace, Api::RoomsController must match
        # If ENV has trailing space " wss://test.livekit.cloud ", API would return malformed URL
        server_url = ENV["LIVEKIT_WS_URL"]&.strip
        unless server_url.present?
          Rails.logger.error "LIVEKIT_WS_URL not configured"
          return render json: { error: "Service configuration error" }, status: :service_unavailable
        end

        render json: {
          token: jwt_token,
          server_url: server_url,
          identity: identity
        }
      rescue LivekitService::Error, ::Faraday::Error => e
        Rails.logger.error "LiveKit token generation error: #{e.class} - #{e.message}"

        # Provide more specific error messages based on error type
        error_message = case e
        when Faraday::ConnectionFailed, Faraday::TimeoutError
          "Video service temporarily unavailable. Please try again."
        when LivekitService::Error
          if e.message.include?("timed out")
            "Connection timeout. Please try again."
          elsif e.message.include?("Unauthorized") || e.message.include?("Invalid")
            "Service configuration error. Please contact support."
          else
            "Failed to generate access token. Please try again."
          end
        else
          "Failed to connect to video service. Please try again."
        end

        render json: { error: error_message }, status: :service_unavailable
      end
    end

    # DELETE /api/rooms/:room_name
    def destroy
      room = Room.find_by(room_name: params[:room_name])

      unless room
        return render json: { error: "Room not found" }, status: :not_found
      end

      # Atomically transition room to ended state.
      # end! returns false if room was already ended (race condition protection).
      # This ensures only the first concurrent request performs LiveKit deletion.
      unless room.end!
        # Already ended by another request — return idempotent response
        return render json: { status: "ended" }
      end

      # Room was transitioned to ended by this request — clean up LiveKit
      begin
        LivekitService.instance.delete_room(room.room_name)
      rescue LivekitService::Error, ::Faraday::Error => e
        Rails.logger.error "LiveKit delete room error: #{e.message}"
        # Continue even if LiveKit fails (room might already be deleted)
      end

      render json: { status: "ended" }
    end

    private

    # S01 interim security: API key authentication for DELETE endpoint
    # In S02, this will be replaced with host token authentication (T018)
    def authenticate_api_key!
      api_key = request.headers["X-Api-Key"] || params[:api_key]
      expected_key = ENV["ROOMS_API_KEY"]

      # If API key is not configured, deny all requests (fail-closed)
      unless expected_key.present?
        Rails.logger.error "ROOMS_API_KEY not configured — DELETE endpoint disabled"
        render json: { error: "Endpoint not available" }, status: :service_unavailable
        return
      end

      unless ActiveSupport::SecurityUtils.secure_compare(api_key.to_s, expected_key)
        render json: { error: "Unauthorized" }, status: :unauthorized
        return
      end
    end

    def valid_name?(name)
      name.present? &&
        name.length >= NAME_MIN_LENGTH &&
        name.length <= NAME_MAX_LENGTH &&
        name.match?(NAME_REGEX)
    end
  end
end
