# frozen_string_literal: true

class DeliverSummaryJob < ApplicationJob
  queue_as :default

  def perform(summary_id)
    summary = CallSummary.includes(room: :host).find_by(id: summary_id)
    unless summary
      Rails.logger.info("[DeliverSummaryJob] CallSummary##{summary_id} not found, skipping")
      return
    end

    room = summary.room
    host = room.host

    unless host
      Rails.logger.info("[DeliverSummaryJob] Room##{room.id} has no host, skipping summary delivery")
      return
    end

    if host.telegram_id.blank?
      Rails.logger.info("[DeliverSummaryJob] Host##{host.id} has no telegram_id, skipping summary delivery")
      return
    end

    message = "📝 Meeting Summary: #{room.topic || "Call"}\n\n#{summary.summary_text}"
    TelegramBotService.new.send_message(chat_id: host.telegram_id, text: message)
  end
end
