# frozen_string_literal: true

class TelegramBotService
  def initialize
    @bot = Telegram::Bot::Client.new(ENV.fetch("TELEGRAM_BOT_TOKEN"))
  end

  # --- Telegram API wrappers ---

  def send_message(chat_id:, text:, reply_markup: nil, parse_mode: "HTML")
    params = { chat_id: chat_id, text: text, parse_mode: parse_mode }
    params[:reply_markup] = reply_markup if reply_markup
    @bot.api.send_message(**params)
  end

  def send_typing(chat_id:)
    @bot.api.send_chat_action(chat_id: chat_id, action: "typing")
  end

  def answer_callback_query(callback_query_id:, text: nil)
    params = { callback_query_id: callback_query_id }
    params[:text] = text if text
    @bot.api.answer_callback_query(**params)
  end

  def edit_message_text(chat_id:, message_id:, text:, reply_markup: nil, parse_mode: "HTML")
    params = { chat_id: chat_id, message_id: message_id, text: text, parse_mode: parse_mode }
    params[:reply_markup] = reply_markup if reply_markup
    @bot.api.edit_message_text(**params)
  end

  def edit_message_reply_markup(chat_id:, message_id:, reply_markup:)
    @bot.api.edit_message_reply_markup(
      chat_id: chat_id,
      message_id: message_id,
      reply_markup: reply_markup
    )
  end

  # --- Keyboard builders ---

  # URL button to join a video room.
  # Includes ?hs=<host_secret> if host_secret is provided.
  def join_button(room_name, host_secret: nil)
    url = "#{base_url}/rooms/#{room_name}"
    url += "?hs=#{host_secret}" if host_secret.present?

    Telegram::Bot::Types::InlineKeyboardButton.new(
      text: "📹 Join Room",
      url: url
    )
  end

  # Callback button to toggle AI for a room.
  def ai_toggle_button(room_name, ai_enabled:)
    label = ai_enabled ? "🤖 Disable AI" : "🤖 Enable AI"
    Telegram::Bot::Types::InlineKeyboardButton.new(
      text: label,
      callback_data: "toggle_ai:#{room_name}"
    )
  end

  # Inline keyboard for /schedule confirmation: ✅ Confirm / ✏️ Edit / ❌ Cancel
  def schedule_confirm_buttons
    Telegram::Bot::Types::InlineKeyboardMarkup.new(
      inline_keyboard: [
        [
          Telegram::Bot::Types::InlineKeyboardButton.new(text: "✅ Confirm", callback_data: "schedule:confirm"),
          Telegram::Bot::Types::InlineKeyboardButton.new(text: "✏️ Edit", callback_data: "schedule:edit"),
          Telegram::Bot::Types::InlineKeyboardButton.new(text: "❌ Cancel", callback_data: "schedule:cancel")
        ]
      ]
    )
  end

  # Full room keyboard: Join + Google Calendar + AI toggle.
  # Used in /call, /schedule confirm, and SendReminderJob.
  def build_room_buttons(room, host_secret: nil, scheduled_at: nil, duration_minutes: 60)
    buttons = [ join_button(room.room_name, host_secret: host_secret) ]

    if scheduled_at
      calendar_url = CalendarLinkService.google_calendar_url(
        topic: room.topic.presence || "Video Call",
        start_time: scheduled_at,
        duration_minutes: duration_minutes,
        join_url: "#{base_url}/rooms/#{room.room_name}"
      )
      buttons << Telegram::Bot::Types::InlineKeyboardButton.new(
        text: "📅 Add to Calendar",
        url: calendar_url
      )
    end

    buttons << ai_toggle_button(room.room_name, ai_enabled: room.ai_enabled)

    Telegram::Bot::Types::InlineKeyboardMarkup.new(
      inline_keyboard: [ buttons ]
    )
  end

  private

  def base_url
    ENV.fetch("APP_BASE_URL", "http://localhost:3000")
  end
end
