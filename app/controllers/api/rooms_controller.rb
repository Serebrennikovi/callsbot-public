# frozen_string_literal: true

module Api
  class RoomsController < BaseController
    NAME_REGEX = /\A[\p{L}\p{N}\s]+\z/
    NAME_MIN_LENGTH = 1
    NAME_MAX_LENGTH = 30

    before_action :authenticate_internal!, only: :info

    # GET /api/rooms/:room_name/info
    def info
      room = Room.find_by(room_name: params[:room_name])

      unless room&.active?
        return render json: { error: "Room not found" }, status: :not_found
      end

      render json: {
        has_host: host_present?(room),
        ai_enabled: room.ai_enabled,
        room_name: room.room_name
      }
    end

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

          is_host = room.host_secret.present? &&
                    ActiveSupport::SecurityUtils.secure_compare(params[:host_secret].to_s, room.host_secret)

          identity = is_host ? "host_#{SecureRandom.alphanumeric(8)}" : "guest_#{SecureRandom.alphanumeric(8)}"
          jwt_token = livekit.generate_token(room.room_name, identity, name, room_admin: is_host)

          @is_host = is_host
          @ai_enabled = room.ai_enabled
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
          identity: identity,
          is_host: @is_host,
          ai_enabled: @ai_enabled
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

      # Auth room-ending for any room that has host_secret (TG and web-hosted rooms).
      if room.host_secret.present?
        unless ActiveSupport::SecurityUtils.secure_compare(params[:host_secret].to_s, room.host_secret)
          return render json: { error: "Unauthorized" }, status: :unauthorized
        end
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

    def valid_name?(name)
      name.present? &&
        name.length >= NAME_MIN_LENGTH &&
        name.length <= NAME_MAX_LENGTH &&
        name.match?(NAME_REGEX)
    end

    def host_present?(room)
      room.host_id.present? || room.host_secret.present?
    end
  end
end
