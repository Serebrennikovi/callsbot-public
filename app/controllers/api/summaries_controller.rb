# frozen_string_literal: true

module Api
  class SummariesController < BaseController
    before_action :authenticate_internal!

    # POST /api/summaries
    def create
      room = Room.find_by(room_name: params[:room_name])
      unless room
        return render json: { error: "Room not found" }, status: :not_found
      end

      summary = find_or_create_summary(room)

      if summary.previously_new_record?
        DeliverSummaryJob.perform_later(summary.id)
        render json: { id: summary.id }, status: :created
      else
        render json: { id: summary.id }, status: :ok
      end
    rescue ActiveRecord::RecordInvalid => e
      render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end

    private

    def find_or_create_summary(room)
      CallSummary.find_or_create_by!(room_id: room.id) do |summary|
        summary.summary_text = params[:summary_text]
        summary.transcript_text = params[:transcript_text]
      end
    rescue ActiveRecord::RecordNotUnique
      CallSummary.find_by!(room_id: room.id)
    end
  end
end
