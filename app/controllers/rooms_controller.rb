# frozen_string_literal: true

require "faraday"

class RoomsController < ApplicationController
  def new
    @room = Room.new
  end

  def create
    room_name = "room_#{SecureRandom.alphanumeric(12)}"
    livekit_room_created = false

    begin
      LivekitService.new.create_room(room_name, empty_timeout: 300)
      livekit_room_created = true
    rescue LivekitService::Error, ::Faraday::Error => e
      Rails.logger.error "LiveKit error: #{e.message}"
      flash.now[:alert] = "Could not create room. Please try again."
      @room = Room.new(topic: room_params[:topic])
      return render :new, status: :unprocessable_entity
    end

    @room = Room.new(room_name: room_name, topic: room_params[:topic], status: "active")

    if @room.save
      redirect_to room_path(@room.room_name)
    else
      # Compensation: delete LiveKit room if DB save fails
      if livekit_room_created
        begin
          LivekitService.new.delete_room(room_name)
        rescue StandardError => e
          Rails.logger.error "Failed to delete LiveKit room during compensation: #{e.message}"
        end
      end
      flash.now[:alert] = "Could not create room. Please try again."
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @room = Room.find_by!(room_name: params[:room_name])
    @ws_url = ENV.fetch("LIVEKIT_WS_URL")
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
end
