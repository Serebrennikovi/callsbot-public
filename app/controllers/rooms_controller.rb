# frozen_string_literal: true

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
      @room = Room.new(topic: params[:topic])
      return render :new, status: :unprocessable_entity
    end

    @room = Room.new(room_name: room_name, topic: params[:topic], status: "active")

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
  rescue ActiveRecord::RecordNotFound
    render plain: "Room not found", status: :not_found
  end
end
