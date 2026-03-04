# frozen_string_literal: true

require "cgi"
require "json"

class TelegramCommandHandler
  MAX_ACTIVE_ROOMS = 3
  SCHEDULE_STATE_KEY_PREFIX = "schedule_flow:"
  SCHEDULE_TTL = 1800 # 30 minutes

  def initialize
    @bot = TelegramBotService.new
  end

  # Routes incoming Telegram messages to command handlers.
  # Checks for an active /schedule flow first, then dispatches by command.
  def handle(message)
    text     = message.dig("text").to_s.strip
    chat_id  = message.dig("chat", "id")
    from     = message["from"] || {}
    tg_id    = from["id"]

    if schedule_active?(tg_id)
      if text.start_with?("/")
        # New command interrupts the schedule flow
        clear_schedule_state(tg_id)
      else
        # Non-command input routed to schedule flow
        handle_schedule_text(chat_id, tg_id, text)
        return
      end
    end

    parts   = text.split(" ", 2)
    command = parts[0].to_s.split("@").first.downcase
    args    = parts[1].to_s.strip

    case command
    when "/start", "/help"
      handle_start(chat_id, from)
    when "/call"
      handle_call(chat_id, from, args)
    when "/schedule"
      handle_schedule(chat_id, from, args)
    when "/mycalls"
      handle_mycalls(chat_id, from)
    when /\A\//
      @bot.send_message(chat_id: chat_id, text: "Unknown command. Type /help to see available commands.")
    end
  end

  # Routes callback_query events.
  # answer_callback_query is always called in ensure to dismiss the loading spinner.
  def handle_callback(callback_query)
    callback_id = callback_query["id"]
    data        = callback_query["data"].to_s
    from        = callback_query["from"] || {}
    message     = callback_query["message"]
    answer_text = nil

    begin
      if data.start_with?("toggle_ai:")
        answer_text = handle_toggle_ai(data, from, message)
      elsif data.start_with?("schedule:")
        handle_schedule_callback(data, from, message)
      end
    ensure
      @bot.answer_callback_query(callback_query_id: callback_id, text: answer_text)
    end
  end

  private

  def handle_start(chat_id, from)
    find_or_create_user(from)
    @bot.send_message(chat_id: chat_id, text: welcome_text)
  end

  def handle_call(chat_id, from, topic)
    user = find_or_create_user(from)

    active_count = Room.active.where(host_id: user.id).count
    if active_count >= MAX_ACTIVE_ROOMS
      @bot.send_message(chat_id: chat_id, text: "You have too many active rooms. Please end one before creating another.")
      return
    end

    room_name   = "call_#{SecureRandom.alphanumeric(12)}"
    host_secret = SecureRandom.alphanumeric(16)

    begin
      LivekitService.new.create_room(room_name, empty_timeout: 300)
    rescue LivekitService::Error => e
      Rails.logger.error "TelegramCommandHandler /call LiveKit error: #{e.message}"
      @bot.send_message(chat_id: chat_id, text: "Sorry, couldn't create room. Try again later.")
      return
    end

    room = Room.new(
      room_name:   room_name,
      host_id:     user.id,
      host_secret: host_secret,
      topic:       topic.presence,
      status:      "active"
    )

    unless room.save
      begin
        LivekitService.new.delete_room(room_name)
      rescue LivekitService::Error => e
        Rails.logger.error "TelegramCommandHandler /call compensation failed: #{e.message}"
      end
      @bot.send_message(chat_id: chat_id, text: "Sorry, couldn't create room. Try again later.")
      return
    end

    markup     = @bot.build_room_buttons(room, host_secret: host_secret, scheduled_at: Time.current)
    topic_text = room.topic.present? ? " \"#{room.topic}\"" : ""
    @bot.send_message(
      chat_id:      chat_id,
      text:         "Your room#{topic_text} is ready! Share the link or join below.",
      reply_markup: markup
    )
  end

  # Handles /schedule [text] command.
  # Without text: prompts user and sets awaiting_text state.
  # With text: parses immediately and shows confirmation.
  def handle_schedule(chat_id, from, text)
    find_or_create_user(from)
    tg_id = from["id"]

    if text.blank?
      @bot.send_message(chat_id: chat_id,
        text: "Describe the call — topic and time. Example: `friday 10am design review`")
      set_schedule_state(tg_id, state: "awaiting_text")
      return
    end

    parse_and_confirm(chat_id, tg_id, text)
  end

  # Handles non-command text when a schedule flow is active.
  # Routes based on current state stored in Redis.
  def handle_schedule_text(chat_id, tg_id, text)
    state_data = get_schedule_state(tg_id)
    return unless state_data

    downcased = text.strip.downcase

    case state_data["state"]
    when "awaiting_text"
      parse_and_confirm(chat_id, tg_id, text)
    when "awaiting_confirm"
      if %w[yes ok confirm да ок].include?(downcased)
        claimed = claim_schedule_state(tg_id)
        return unless claimed
        do_schedule_confirm(chat_id, tg_id, claimed)
      elsif %w[no cancel нет отмена].include?(downcased)
        clear_schedule_state(tg_id)
        @bot.send_message(chat_id: chat_id, text: "Cancelled.")
      else
        # Treat as correction — re-parse with context
        parse_and_confirm(chat_id, tg_id, text, context: build_edit_context(state_data))
      end
    when "awaiting_edit"
      parse_and_confirm(chat_id, tg_id, text, context: build_edit_context(state_data))
    end
  end

  # Handles schedule:confirm / schedule:edit / schedule:cancel callbacks.
  def handle_schedule_callback(data, from, message)
    action  = data.delete_prefix("schedule:")
    tg_id   = from["id"]
    chat_id = message&.dig("chat", "id")

    case action
    when "confirm"
      state_data = claim_schedule_state(tg_id)
      return if state_data.nil? || chat_id.nil?
      do_schedule_confirm(chat_id, tg_id, state_data)
    when "edit"
      return unless chat_id
      state_data = get_schedule_state(tg_id)
      return unless state_data
      set_schedule_state(tg_id,
        state:        "awaiting_edit",
        topic:        state_data["topic"],
        scheduled_at: state_data["scheduled_at"],
        context:      state_data["context"])
      @bot.send_message(chat_id: chat_id, text: "What should I change? Send the correction as text.")
    when "cancel"
      clear_schedule_state(tg_id)
      @bot.send_message(chat_id: chat_id, text: "Cancelled.") if chat_id
    end
  end

  # Calls ParseScheduleService, validates result, stores state, sends confirmation.
  def parse_and_confirm(chat_id, tg_id, text, context: nil)
    @bot.send_typing(chat_id: chat_id)

    begin
      parsed = ParseScheduleService.new.parse(text, context: context)
    rescue ParseScheduleService::Error
      @bot.send_message(chat_id: chat_id,
        text: "Sorry, couldn't process your request. Please try again in a minute.")
      return
    end

    topic            = parsed["topic"].to_s.strip
    scheduled_at_str = parsed["scheduled_at"].to_s.strip

    if topic.blank? || scheduled_at_str.blank?
      missing = []
      missing << "topic" if topic.blank?
      missing << "time"  if scheduled_at_str.blank?
      @bot.send_message(chat_id: chat_id,
        text: "I couldn't determine the #{missing.join(' and ')}. Please include both topic and time.")
      return
    end

    begin
      scheduled_at = Time.iso8601(scheduled_at_str).utc
    rescue ArgumentError, TypeError
      @bot.send_message(chat_id: chat_id,
        text: "I couldn't determine the time. Please include both topic and time.")
      return
    end

    if scheduled_at <= Time.current || scheduled_at > 30.days.from_now
      @bot.send_message(chat_id: chat_id, text: "Date must be in the future (max 30 days ahead).")
      return
    end

    set_schedule_state(tg_id,
      state:        "awaiting_confirm",
      topic:        topic,
      scheduled_at: scheduled_at_str,
      context:      text)

    @bot.send_message(
      chat_id:      chat_id,
      text:         confirmation_text(topic, scheduled_at),
      reply_markup: @bot.schedule_confirm_buttons
    )
  end

  # Creates Room + ScheduledCall atomically and sends room buttons.
  # Re-validates that scheduled_at is still in the future before creating.
  def do_schedule_confirm(chat_id, tg_id, state_data)
    begin
      scheduled_at = Time.iso8601(state_data["scheduled_at"]).utc
    rescue ArgumentError, TypeError
      clear_schedule_state(tg_id)
      @bot.send_message(chat_id: chat_id, text: "This time has already passed. Please try /schedule again.")
      return
    end

    if scheduled_at <= Time.current
      clear_schedule_state(tg_id)
      @bot.send_message(chat_id: chat_id, text: "This time has already passed. Please try /schedule again.")
      return
    end

    topic = state_data["topic"]
    user  = User.find_by(telegram_id: tg_id)
    unless user
      @bot.send_message(chat_id: chat_id, text: "Sorry, something went wrong. Try again.")
      return
    end

    room_name   = "room_#{SecureRandom.alphanumeric(12)}"
    host_secret = SecureRandom.alphanumeric(16)
    room        = nil

    begin
      ActiveRecord::Base.transaction do
        room = Room.create!(
          room_name:   room_name,
          host_id:     user.id,
          host_secret: host_secret,
          topic:       topic,
          status:      "active"
        )
        ScheduledCall.create!(
          user:             user,
          room:             room,
          topic:            topic,
          scheduled_at:     scheduled_at,
          telegram_chat_id: chat_id
        )
      end
    rescue ActiveRecord::ActiveRecordError, StandardError => e
      Rails.logger.error "TelegramCommandHandler /schedule confirm error: #{e.message}"
      @bot.send_message(chat_id: chat_id, text: "Sorry, something went wrong. Try again.")
      return
    end

    markup = @bot.build_room_buttons(room, host_secret: host_secret, scheduled_at: scheduled_at)
    @bot.send_message(
      chat_id:      chat_id,
      text:         "✅ Scheduled!\n\n#{confirmation_text(topic, scheduled_at)}",
      reply_markup: markup
    )
  end

  def handle_mycalls(chat_id, from)
    user     = find_or_create_user(from)
    upcoming = user.scheduled_calls.upcoming

    if upcoming.empty?
      @bot.send_message(
        chat_id: chat_id,
        text: "No upcoming calls. Use /schedule to plan one!\n\nTo cancel a call, use /cancel (coming soon)"
      )
      return
    end

    lines = upcoming.map do |call|
      "📅 <b>#{CGI.escapeHTML(call.topic.to_s)}</b> — #{call.scheduled_at.strftime("%b %d, %Y %H:%M UTC")}"
    end
    text = "Your upcoming calls:\n\n#{lines.join("\n")}\n\nTo cancel a call, use /cancel (coming soon)"
    @bot.send_message(chat_id: chat_id, text: text)
  end

  # Handles the toggle_ai callback.
  # Returns answer_text (String) for answer_callback_query, or nil if no text needed.
  def handle_toggle_ai(data, from, message)
    if message.nil?
      return "Message expired, create a new call"
    end

    room_name = data.delete_prefix("toggle_ai:")
    room      = Room.find_by(room_name: room_name)
    return nil unless room

    # S01 rooms without a host: silent ignore
    return nil if room.host_id.nil?

    # Only the host may toggle AI
    return nil unless room.host&.telegram_id == from["id"]

    room.toggle!(:ai_enabled)

    chat_id    = message.dig("chat", "id")
    message_id = message["message_id"]
    markup     = @bot.build_room_buttons(room, host_secret: room.host_secret)
    @bot.edit_message_reply_markup(chat_id: chat_id, message_id: message_id, reply_markup: markup)

    nil
  end

  def find_or_create_user(from)
    tg_id    = from["id"]
    name     = from["first_name"].presence || "User"
    username = from["username"]
    language = from["language_code"].presence || "en"

    user = User.find_or_create_by!(telegram_id: tg_id) do |u|
      u.name              = name
      u.telegram_username = username
      u.language_code     = language
      u.role              = "member"
    end

    # Keep profile info up to date on subsequent visits
    unless user.previously_new_record?
      user.update_columns(
        name:               name,
        telegram_username:  username,
        language_code:      language
      )
    end

    user
  end

  def schedule_active?(telegram_id)
    return false unless telegram_id
    REDIS.exists?("#{SCHEDULE_STATE_KEY_PREFIX}#{telegram_id}")
  end

  def get_schedule_state(telegram_id)
    raw = REDIS.get("#{SCHEDULE_STATE_KEY_PREFIX}#{telegram_id}")
    return nil unless raw
    JSON.parse(raw)
  rescue JSON::ParserError
    nil
  end

  # Atomically claims (gets and deletes) the schedule state.
  # Uses Redis GETDEL to prevent double-confirm race conditions.
  # Only one concurrent process can claim the state; the second gets nil.
  def claim_schedule_state(telegram_id)
    raw = REDIS.getdel("#{SCHEDULE_STATE_KEY_PREFIX}#{telegram_id}")
    return nil unless raw
    JSON.parse(raw)
  rescue JSON::ParserError
    nil
  end

  def set_schedule_state(telegram_id, state:, topic: nil, scheduled_at: nil, context: nil)
    data = { "state" => state, "topic" => topic, "scheduled_at" => scheduled_at, "context" => context }
    REDIS.setex("#{SCHEDULE_STATE_KEY_PREFIX}#{telegram_id}", SCHEDULE_TTL, data.to_json)
  end

  def clear_schedule_state(telegram_id)
    REDIS.del("#{SCHEDULE_STATE_KEY_PREFIX}#{telegram_id}")
  end

  # Builds context string for re-parse (✏️ Edit or correction flow).
  def build_edit_context(state_data)
    parts = []
    parts << "topic=#{state_data['topic']}"        if state_data["topic"].present?
    parts << "time=#{state_data['scheduled_at']}"  if state_data["scheduled_at"].present?
    parts.join(", ")
  end

  # Formats the 📅 Got it confirmation message.
  def confirmation_text(topic, scheduled_at)
    msk_time  = scheduled_at.in_time_zone("Moscow")
    formatted = msk_time.strftime("%a, %b %-d, %Y, %H:%M MSK")
    "📅 Got it:\n\nTopic: #{CGI.escapeHTML(topic.to_s)}\nWhen: #{formatted}"
  end

  def welcome_text
    <<~TEXT.strip
      👋 Welcome to CallsBot!

      Available commands:
      /call [topic] — Create a new video room
      /schedule — Schedule a call for later
      /mycalls — View your upcoming scheduled calls
      /help — Show this message
    TEXT
  end
end
