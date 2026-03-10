# frozen_string_literal: true

require "faraday"

class RoomsController < ApplicationController
  def new
    @room = Room.new
  end

  def create
    room_name = "room_#{SecureRandom.alphanumeric(12)}"
    host_secret = SecureRandom.alphanumeric(16)
    livekit_room_created = false

    begin
      LivekitService.instance.create_room(room_name, empty_timeout: 300)
      livekit_room_created = true
    rescue LivekitService::Error, ::Faraday::Error => e
      Rails.logger.error "LiveKit error: #{e.message}"
      flash.now[:alert] = "Could not create room. Please try again."
      @room = Room.new(topic: room_params[:topic])
      return render :new, status: :unprocessable_entity
    end

    @room = Room.new(
      room_name: room_name,
      topic: room_params[:topic],
      status: "active",
      host_secret: host_secret
    )

    if @room.save
      # Web creator becomes room host via host_secret in URL query param.
      redirect_to room_path(@room.room_name, join: "1", hs: @room.host_secret)
    else
      # Compensation: delete LiveKit room if DB save fails
      if livekit_room_created
        begin
          LivekitService.instance.delete_room(room_name)
        rescue LivekitService::Error, ::Faraday::Error => e
          Rails.logger.error "Failed to delete LiveKit room during compensation: #{e.message}"
        end
      end
      flash.now[:alert] = "Could not create room. Please try again."
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @room = Room.find_by!(room_name: params[:room_name])

    unless join_requested?
      @join_url = room_path(@room.room_name, landing_join_params)
      return render :landing
    end

    return render :landing if @room.ended?

    ensure_room_asset_available!
    @ws_url = validated_ws_url!
  rescue LivekitService::Error
    flash.now[:alert] = "Video service temporarily unavailable. Please try again later."
    render html: helpers.content_tag(:div,
      helpers.content_tag(:h2, "Service unavailable", class: "text-2xl font-bold text-gray-800 mb-2") +
      helpers.content_tag(:p, "Video service is temporarily unavailable. Please try again later.", class: "text-gray-600") +
      helpers.link_to("Create a new room", new_room_path, class: "mt-4 inline-block text-blue-600 hover:text-blue-800"),
      class: "min-h-screen flex items-center justify-center bg-gray-100"
    ), status: :service_unavailable, layout: true
  rescue ActiveRecord::RecordNotFound
    render html: helpers.content_tag(:div,
      helpers.content_tag(:h2, "Room not found", class: "text-2xl font-bold text-gray-800 mb-2") +
      helpers.link_to("Create a new room", new_room_path, class: "mt-4 inline-block text-blue-600 hover:text-blue-800"),
      class: "min-h-screen flex items-center justify-center bg-gray-100"
    ), status: :not_found, layout: true
  end

  private

  def room_params
    params.fetch(:room, {}).permit(:topic)
  end

  def join_requested?
    params[:join].to_s == "1"
  end

  def landing_join_params
    join_params = { join: "1" }
    host_secret = params[:hs].to_s
    join_params[:hs] = host_secret if host_secret.present?
    join_params
  end

  def ensure_room_asset_available!
    # Verify room.js asset was precompiled before rendering the React room.
    unless Rails.application.assets&.find_asset("room") ||
           File.exist?(Rails.root.join("public", "assets", "room-*.js").to_s.split("*").first + ".js") ||
           Dir.glob(Rails.root.join("public", "assets", "room-*.js")).any?
      Rails.logger.error "CRITICAL: room.js asset not precompiled, cannot render video room"
      raise LivekitService::Error, "Video room assets not available"
    end
  end

  def validated_ws_url!
    ws_url = ENV["LIVEKIT_WS_URL"]&.strip
    unless ws_url.present?
      Rails.logger.error "LIVEKIT_WS_URL not configured or empty"
      raise LivekitService::Error, "LiveKit WebSocket URL not configured"
    end

    # Validate URL format to catch malformed URLs early (before client tries to connect).
    begin
      uri = URI.parse(ws_url)
      unless uri.is_a?(URI::WS) || uri.is_a?(URI::WSS) || ws_url.start_with?("ws://", "wss://")
        raise URI::InvalidURIError, "URL must use ws:// or wss:// scheme"
      end
    rescue URI::InvalidURIError => e
      Rails.logger.error "LIVEKIT_WS_URL has invalid format: #{e.message}"
      raise LivekitService::Error, "LiveKit WebSocket URL is malformed"
    end

    ws_url
  end
end
