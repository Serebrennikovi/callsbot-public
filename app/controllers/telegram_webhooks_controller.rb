# frozen_string_literal: true

class TelegramWebhooksController < ApplicationController
  # Allow all clients (Telegram servers are not browsers)
  allow_browser versions: :all
  # No CSRF for webhook endpoint — authenticated via secret token header
  protect_from_forgery with: :null_session

  before_action :authenticate_webhook!

  # POST /telegram/webhook
  def create
    update_id = params[:update_id]

    if update_id.present?
      # Idempotency: SETNX tg_update:{update_id} 1 EX 60
      # Returns true if set (new), nil if key already existed
      already_processed = REDIS.set("tg_update:#{update_id}", 1, ex: 60, nx: true).nil?
      if already_processed
        head :ok
        return
      end
    end

    begin
      handler = TelegramCommandHandler.new
      if params[:message].present?
        handler.handle(params[:message].to_unsafe_h)
      elsif params[:callback_query].present?
        handler.handle_callback(params[:callback_query].to_unsafe_h)
      end
    rescue => e
      Rails.logger.error "TelegramWebhooksController error: #{e.class} - #{e.message}"
    end

    head :ok
  end

  private

  def authenticate_webhook!
    token = request.headers["X-Telegram-Bot-Api-Secret-Token"]
    expected = ENV["TELEGRAM_WEBHOOK_SECRET"]

    unless expected.present?
      Rails.logger.error "TELEGRAM_WEBHOOK_SECRET not configured"
      head :unauthorized
      return
    end

    unless ActiveSupport::SecurityUtils.secure_compare(token.to_s, expected)
      head :unauthorized
    end
  end
end
