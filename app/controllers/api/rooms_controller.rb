# frozen_string_literal: true

require "faraday"

module Api
  class RoomsController < ApplicationController
    # Skip CSRF verification for JSON API endpoints
    protect_from_forgery with: :null_session

    NAME_REGEX = /\A[\p{L}\p{N}\s]+\z/
    NAME_MIN_LENGTH = 1
    NAME_MAX_LENGTH = 30

    # POST /api/rooms/:room_name/token
    def token
      room = Room.find_by(room_name: params[:room_name])

      unless room&.active?
        return render json: { error: "Room not found or ended" }, status: :not_found
      end

      name = params[:name].to_s.strip

      unless valid_name?(name)
        return render json: { error: "Name is required (1-30 characters, letters, numbers, and spaces only)" }, status: :unprocessable_entity
      end

      begin
        # Lazy creation: ensure LiveKit room exists (idempotent)
        livekit = LivekitService.new
        livekit.create_room(room.room_name, empty_timeout: 300)

        identity = "guest_#{SecureRandom.alphanumeric(8)}"
        jwt_token = livekit.generate_token(room.room_name, identity, name)

        render json: {
          token: jwt_token,
          server_url: ENV["LIVEKIT_WS_URL"],
          identity: identity
        }
      rescue LivekitService::Error, ::Faraday::Error => e
        Rails.logger.error "LiveKit token generation error: #{e.message}"
        render json: { error: "Failed to generate token" }, status: :service_unavailable
      end
    end

    # DELETE /api/rooms/:room_name
    def destroy
      room = Room.find_by(room_name: params[:room_name])

      unless room
        return render json: { error: "Room not found" }, status: :not_found
      end

      begin
        # Delete room on LiveKit (disconnects all participants)
        LivekitService.new.delete_room(room.room_name)
      rescue LivekitService::Error, ::Faraday::Error => e
        Rails.logger.error "LiveKit delete room error: #{e.message}"
        # Continue with DB update even if LiveKit fails (room might already be deleted)
      end

      # Update room status in DB
      room.end!

      render json: { status: "ended" }
    end

    private

    def valid_name?(name)
      name.present? &&
        name.length >= NAME_MIN_LENGTH &&
        name.length <= NAME_MAX_LENGTH &&
        name.match?(NAME_REGEX)
    end
  end
end
