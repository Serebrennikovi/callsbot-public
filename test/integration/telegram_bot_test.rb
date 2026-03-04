# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

# Integration tests for Telegram bot webhook flows (S02).
# Tests hit POST /telegram/webhook with valid auth headers and verify
# that the correct DB records are created and Telegram messages are sent.
class TelegramBotTest < ActionDispatch::IntegrationTest
  setup do
    setup_livekit_env
    ENV["TELEGRAM_BOT_TOKEN"]      = "test_token_123"
    ENV["TELEGRAM_WEBHOOK_SECRET"] = "test_webhook_secret"
    ENV["APP_BASE_URL"]            = "https://example.com"
    ENV["OPENAI_API_KEY"]          = "test_openai_key"

    @sent_messages  = []
    @sent_callbacks = []
    @edited_markups = []

    sent_messages  = @sent_messages
    sent_callbacks = @sent_callbacks
    edited_markups = @edited_markups

    @mock_bot = Object.new
    @mock_bot.define_singleton_method(:send_message)              { |**kw| sent_messages  << kw }
    @mock_bot.define_singleton_method(:send_typing)               { |**_| }
    @mock_bot.define_singleton_method(:answer_callback_query)     { |**kw| sent_callbacks << kw }
    @mock_bot.define_singleton_method(:edit_message_reply_markup) { |**kw| edited_markups << kw }
    @mock_bot.define_singleton_method(:build_room_buttons)        { |_room, **_opts| :stub_markup }
    @mock_bot.define_singleton_method(:ai_toggle_button)          { |_n, **_o| :stub_ai_btn }
    @mock_bot.define_singleton_method(:schedule_confirm_buttons)  { :stub_confirm_markup }
    @mock_bot.define_singleton_method(:edit_message_text)         { |**_| }
  end

  teardown do
    teardown_livekit_env
    %w[
      TELEGRAM_BOT_TOKEN TELEGRAM_WEBHOOK_SECRET APP_BASE_URL OPENAI_API_KEY
    ].each { |k| ENV.delete(k) }

    # Clean up Redis keys created during tests
    cleanup_keys = REDIS.keys("schedule_flow:*") + REDIS.keys("tg_update:*")
    REDIS.del(*cleanup_keys) if cleanup_keys.any?
  rescue => e
    Rails.logger.warn "TelegramBotTest teardown Redis cleanup error: #{e.message}"
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def webhook_headers
    {
      "Content-Type"                     => "application/json",
      "X-Telegram-Bot-Api-Secret-Token"  => "test_webhook_secret"
    }
  end

  # Build a message update payload
  def msg_payload(update_id:, text:, chat_id: 100, tg_id: 500_001,
                  first_name: "Alice", username: "alice_bot")
    {
      update_id: update_id,
      message: {
        chat: { id: chat_id },
        text: text,
        from: {
          id: tg_id, first_name: first_name,
          username: username, language_code: "en"
        }
      }
    }
  end

  # Build a callback_query update payload
  def cbq_payload(update_id:, data:, tg_id: 500_001, chat_id: 100, message_id: 55)
    {
      update_id: update_id,
      callback_query: {
        id: "cbq_#{update_id}",
        data: data,
        from: { id: tg_id },
        message: { message_id: message_id, chat: { id: chat_id } }
      }
    }
  end

  # Post to the webhook, mocking TelegramBotService
  def post_webhook(payload)
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook", params: payload.to_json, headers: webhook_headers
    end
  end

  # LiveKit stub that succeeds silently for create_room / delete_room
  def stub_livekit_ok
    obj = Object.new
    obj.define_singleton_method(:create_room) { |*| true }
    obj.define_singleton_method(:delete_room) { |*| true }
    obj
  end

  # ---------------------------------------------------------------------------
  # AC: /start → /call: creates user, creates room, sends TG message with buttons
  # ---------------------------------------------------------------------------

  test "/start + /call: creates user, creates room, sends message with buttons" do
    tg_id = 500_001

    LivekitService.stub(:new, stub_livekit_ok) do
      TelegramBotService.stub(:new, @mock_bot) do
        # Step 1: /start — user should be created
        post "/telegram/webhook",
          params: msg_payload(update_id: 90_001, text: "/start", tg_id: tg_id).to_json,
          headers: webhook_headers
        assert_response :ok

        user = User.find_by(telegram_id: tg_id)
        assert_not_nil user, "User should be created by /start"
        assert_equal "Alice", user.name

        # Step 2: /call — room should be created with host_secret
        post "/telegram/webhook",
          params: msg_payload(update_id: 90_002, text: "/call Team Meeting", tg_id: tg_id).to_json,
          headers: webhook_headers
        assert_response :ok
      end
    end

    user = User.find_by(telegram_id: tg_id)
    assert_equal 1, User.where(telegram_id: tg_id).count, "Exactly one user created"

    room = Room.active.where(host_id: user.id).last
    assert_not_nil room, "Room should be created in DB"
    assert_equal "Team Meeting", room.topic
    assert_not_nil room.host_secret, "Host secret should be set"

    # Verify room creation message was sent with inline buttons
    room_msgs = @sent_messages.select { |m| m[:text]&.include?("Your room") }
    assert_not_empty room_msgs, "Should send room creation message"
    assert_equal :stub_markup, room_msgs.last[:reply_markup], "Message should include inline buttons"
  end

  # ---------------------------------------------------------------------------
  # AC: /schedule happy path: Room + ScheduledCall created in DB (not LiveKit)
  # ---------------------------------------------------------------------------

  test "/schedule happy path: Room and ScheduledCall created in DB after confirm" do
    tg_id        = 500_002
    scheduled_at = 1.day.from_now.utc.iso8601

    last_parse_text = nil
    mock_parser = Object.new
    mock_parser.define_singleton_method(:parse) do |text, **|
      last_parse_text = text
      { "topic" => "Design Review", "scheduled_at" => scheduled_at }
    end

    # Create user via /start
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 91_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    user = User.find_by(telegram_id: tg_id)
    assert_not_nil user

    # /schedule with text → parse → confirmation sent with confirm buttons
    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, mock_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 91_002, text: "/schedule friday 3pm design review", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end
    assert_response :ok
    assert_equal "friday 3pm design review", last_parse_text, "Parser should receive the schedule text (without command prefix)"

    confirm_count = @sent_messages.count { |m| m[:reply_markup] == :stub_confirm_markup }
    assert_equal 1, confirm_count, "Should send one confirmation message with confirm buttons"

    # Confirm via inline button → Room + ScheduledCall created
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: cbq_payload(update_id: 91_003, data: "schedule:confirm", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    room = Room.active.where(host_id: user.id).last
    assert_not_nil room, "Room should be created in DB after confirm"
    assert_equal "Design Review", room.topic

    sc = ScheduledCall.where(user: user).last
    assert_not_nil sc, "ScheduledCall should be created"
    assert_equal "Design Review", sc.topic
    assert_in_delta Time.iso8601(scheduled_at).to_i, sc.scheduled_at.to_i, 5

    # Final "Scheduled!" confirmation message
    assert @sent_messages.any? { |m| m[:text]&.include?("Scheduled!") },
      "Should send 'Scheduled!' confirmation message"
  end

  # ---------------------------------------------------------------------------
  # AC: /schedule с правкой: parse → confirm → ✏️ → re-parse → new confirmation
  # ---------------------------------------------------------------------------

  test "/schedule with edit (✏️): re-parse produces new confirmation" do
    tg_id     = 500_003
    first_at  = 1.day.from_now.utc.iso8601
    second_at = 2.days.from_now.utc.iso8601

    parse_count = 0
    last_parse_text = nil
    mock_parser = Object.new
    mock_parser.define_singleton_method(:parse) do |text, **|
      parse_count += 1
      last_parse_text = text
      if parse_count == 1
        { "topic" => "Team Sync", "scheduled_at" => first_at }
      else
        { "topic" => "Team Sync Updated", "scheduled_at" => second_at }
      end
    end

    # Create user
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 92_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    # Step 1: /schedule → initial parse → first confirmation
    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, mock_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 92_002, text: "/schedule tomorrow team sync", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end
    assert_equal 1, parse_count, "Parser called once for initial parse"

    # Step 2: ✏️ Edit button → sets awaiting_edit state, asks for correction
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: cbq_payload(update_id: 92_003, data: "schedule:edit", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    # Step 3: Send correction text → re-parse → second confirmation
    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, mock_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 92_004, text: "actually day after tomorrow", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end
    assert_response :ok
    assert_equal 2, parse_count, "Parser should be called twice total (initial + after edit)"
    assert_equal "actually day after tomorrow", last_parse_text, "Parser should receive correction text on edit re-parse"

    # Two confirmation messages with confirm buttons (one for each parse)
    confirm_msgs = @sent_messages.select { |m| m[:reply_markup] == :stub_confirm_markup }
    assert confirm_msgs.length >= 2, "Should send confirmation twice (initial + after edit)"
  end

  # ---------------------------------------------------------------------------
  # AC: Idempotency — same webhook update_id twice creates only one room
  # ---------------------------------------------------------------------------

  test "idempotency: same webhook update_id sent twice creates only one room" do
    tg_id   = 500_004
    payload = msg_payload(update_id: 93_002, text: "/call Idempotency Test", tg_id: tg_id).to_json

    # Create user first (REDIS.set returns truthy → processes normally)
    REDIS.stub(:set, "OK") do
      TelegramBotService.stub(:new, @mock_bot) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 93_001, text: "/start", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end

    # First /call request (update_id: 93_002): REDIS.set returns "OK" → processed → room created
    REDIS.stub(:set, "OK") do
      LivekitService.stub(:new, stub_livekit_ok) do
        TelegramBotService.stub(:new, @mock_bot) do
          post "/telegram/webhook", params: payload, headers: webhook_headers
          assert_response :ok
        end
      end
    end

    # Second /call request (same update_id: 93_002): REDIS.set returns nil → already processed → skip
    REDIS.stub(:set, nil) do
      TelegramBotService.stub(:new, @mock_bot) do
        post "/telegram/webhook", params: payload, headers: webhook_headers
        assert_response :ok
      end
    end

    user = User.find_by(telegram_id: tg_id)
    assert_equal 1, Room.active.where(host_id: user.id).count,
      "Only one room should be created despite duplicate webhook"
  end

  # ---------------------------------------------------------------------------
  # AC: Rate limit rooms — /call with 3 active rooms → error message
  # ---------------------------------------------------------------------------

  test "rate limit rooms: 4th /call returns 'too many active rooms' error" do
    tg_id = 500_005

    # Create user
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 94_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    # Create 3 rooms (MAX_ACTIVE_ROOMS)
    LivekitService.stub(:new, stub_livekit_ok) do
      TelegramBotService.stub(:new, @mock_bot) do
        3.times do |i|
          post "/telegram/webhook",
            params: msg_payload(update_id: 94_010 + i, text: "/call Room #{i + 1}", tg_id: tg_id).to_json,
            headers: webhook_headers
        end
      end
    end

    user = User.find_by(telegram_id: tg_id)
    assert_equal 3, Room.active.where(host_id: user.id).count

    # 4th room attempt
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 94_020, text: "/call Room 4", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    assert @sent_messages.last[:text]&.include?("too many active rooms"),
      "Should warn about too many active rooms"
    assert_equal 3, Room.active.where(host_id: user.id).count,
      "Room count should remain 3"
  end

  # ---------------------------------------------------------------------------
  # AC: toggle_ai — callback_query toggles ai_enabled and updates keyboard
  # ---------------------------------------------------------------------------

  test "toggle_ai callback: ai_enabled toggled, keyboard updated" do
    room  = rooms(:one) # ai_enabled: true, host: users(:host) telegram_id: 111111
    tg_id = users(:host).telegram_id

    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: cbq_payload(update_id: 95_001, data: "toggle_ai:#{room.room_name}", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    room.reload
    assert_equal false, room.ai_enabled, "ai_enabled should be toggled from true to false"
    assert_equal 1, @edited_markups.length, "Should call edit_message_reply_markup once"
    assert_equal :stub_markup, @edited_markups.first[:reply_markup]
  end

  # ---------------------------------------------------------------------------
  # AC: Text replies — "yes" confirms, "cancel" cancels schedule flow
  # ---------------------------------------------------------------------------

  test "text reply 'yes' confirms schedule flow and creates ScheduledCall" do
    tg_id        = 500_006
    scheduled_at = 1.day.from_now.utc.iso8601

    last_parse_text = nil
    mock_parser = Object.new
    mock_parser.define_singleton_method(:parse) do |text, **|
      last_parse_text = text
      { "topic" => "Standup", "scheduled_at" => scheduled_at }
    end

    # Create user
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 96_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    # /schedule → parse → confirmation
    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, mock_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 96_002, text: "/schedule tomorrow standup", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end
    assert_equal "tomorrow standup", last_parse_text, "Parser should receive the schedule text (without command prefix)"

    # Text "yes" → confirm
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 96_003, text: "yes", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    user = User.find_by(telegram_id: tg_id)
    sc   = ScheduledCall.where(user: user).last
    assert_not_nil sc, "ScheduledCall should be created after 'yes' text"
    assert @sent_messages.any? { |m| m[:text]&.include?("Scheduled!") },
      "Should confirm scheduling"
  end

  test "text reply 'cancel' cancels schedule flow, no ScheduledCall created" do
    tg_id        = 500_007
    scheduled_at = 1.day.from_now.utc.iso8601

    last_parse_text = nil
    mock_parser = Object.new
    mock_parser.define_singleton_method(:parse) do |text, **|
      last_parse_text = text
      { "topic" => "Meeting", "scheduled_at" => scheduled_at }
    end

    # Create user
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 97_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    # /schedule → parse → confirmation
    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, mock_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 97_002, text: "/schedule tomorrow meeting", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end
    assert_equal "tomorrow meeting", last_parse_text, "Parser should receive the schedule text (without command prefix)"

    # Text "cancel"
    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 97_003, text: "cancel", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    user = User.find_by(telegram_id: tg_id)
    assert_equal 0, ScheduledCall.where(user: user).count,
      "No ScheduledCall should be created after 'cancel'"
    assert @sent_messages.any? { |m| m[:text]&.include?("Cancelled") },
      "Should send 'Cancelled' message"
  end

  # ---------------------------------------------------------------------------
  # AC: OpenAI failure → error message (mock ParseScheduleService::Error)
  # ---------------------------------------------------------------------------

  test "OpenAI failure: /schedule sends error message and does not crash" do
    tg_id = 500_008

    error_parser = Object.new
    error_parser.define_singleton_method(:parse) { |*| raise ParseScheduleService::Error, "timeout" }

    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 98_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    TelegramBotService.stub(:new, @mock_bot) do
      ParseScheduleService.stub(:new, error_parser) do
        post "/telegram/webhook",
          params: msg_payload(update_id: 98_002, text: "/schedule tomorrow team sync", tg_id: tg_id).to_json,
          headers: webhook_headers
      end
    end

    assert_response :ok
    error_msgs = @sent_messages.select { |m| m[:text]&.include?("couldn't process") }
    assert_not_empty error_msgs, "Should send error message when OpenAI fails"
    assert_includes error_msgs.last[:text], "Please try again in a minute"
  end

  # ---------------------------------------------------------------------------
  # AC: Reminder skips ended room
  # ---------------------------------------------------------------------------

  test "reminder: skips ScheduledCall for room with status 'ended'" do
    tg_id = 500_009
    user  = User.create!(telegram_id: tg_id, name: "Reminder Skip User")

    ended_room = Room.create!(
      room_name:  "ended_for_skip_#{SecureRandom.hex(4)}",
      status:     "ended"
    )

    sc = ScheduledCall.new(
      user:             user,
      room:             ended_room,
      topic:            "Old Meeting",
      scheduled_at:     5.minutes.from_now,
      telegram_chat_id: tg_id
    )
    sc.save!

    TelegramBotService.stub(:new, @mock_bot) do
      SendReminderJob.perform_now
    end

    assert_equal 0, @sent_messages.count { |m| m[:chat_id] == tg_id },
      "No reminder should be sent for ended room"
    sc.reload
    assert_not sc.reminder_sent
  end

  # ---------------------------------------------------------------------------
  # AC: Reminder — creates ScheduledCall → SendReminderJob → TG message sent
  # ---------------------------------------------------------------------------

  test "reminder: SendReminderJob sends TG message and marks reminder_sent" do
    tg_id = 500_010
    user  = User.create!(telegram_id: tg_id, name: "Reminder Flow User")
    room  = Room.create!(
      room_name:   "active_reminder_#{SecureRandom.hex(4)}",
      status:      "active",
      host_secret: "reminderSecret16",
      ai_enabled:  true
    )

    sc = ScheduledCall.new(
      user:             user,
      room:             room,
      topic:            "Morning Standup",
      scheduled_at:     5.minutes.from_now,
      telegram_chat_id: tg_id
    )
    sc.save!

    TelegramBotService.stub(:new, @mock_bot) do
      SendReminderJob.perform_now
    end

    reminder_msgs = @sent_messages.select { |m| m[:chat_id] == tg_id }
    assert_equal 1, reminder_msgs.length, "Should send exactly one reminder"
    assert_includes reminder_msgs.first[:text], "Morning Standup"
    assert_includes reminder_msgs.first[:text], "10 minutes"

    sc.reload
    assert sc.reminder_sent, "reminder_sent should be true after successful send"
  end

  # ---------------------------------------------------------------------------
  # AC: Schedule flow TTL expiry — text after state deleted is not processed as flow
  # ---------------------------------------------------------------------------

  test "schedule flow TTL expiry: text after state deleted is ignored as flow" do
    tg_id = 500_011

    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 99_001, text: "/start", tg_id: tg_id).to_json,
        headers: webhook_headers
    end

    # Set then immediately delete the schedule state (simulating TTL expiry)
    REDIS.setex(
      "schedule_flow:#{tg_id}",
      1,
      { "state" => "awaiting_confirm", "topic" => "Old", "scheduled_at" => 1.day.from_now.utc.iso8601 }.to_json
    )
    REDIS.del("schedule_flow:#{tg_id}")

    initial_room_count = Room.count
    initial_sc_count   = ScheduledCall.count

    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: msg_payload(update_id: 99_002, text: "yes", tg_id: tg_id).to_json,
        headers: webhook_headers
    end
    assert_response :ok

    assert_equal initial_room_count, Room.count,
      "No new room should be created when schedule state has expired"
    assert_equal initial_sc_count, ScheduledCall.count,
      "No new ScheduledCall should be created when schedule state has expired"
  end

  # ---------------------------------------------------------------------------
  # AC: toggle_ai expired message — nil message → "Message expired" answer
  # ---------------------------------------------------------------------------

  test "toggle_ai with nil message (expired >48h): answers callback with 'Message expired'" do
    room  = rooms(:one)
    tg_id = users(:host).telegram_id

    expired_cbq = {
      update_id:      100_001,
      callback_query: {
        id:      "cbq_expired_100001",
        data:    "toggle_ai:#{room.room_name}",
        from:    { id: tg_id },
        message: nil
      }
    }

    TelegramBotService.stub(:new, @mock_bot) do
      post "/telegram/webhook",
        params: expired_cbq.to_json,
        headers: webhook_headers
    end
    assert_response :ok

    assert @sent_callbacks.any? { |c| c[:text]&.include?("Message expired") },
      "Should answer callback_query with 'Message expired' text"
  end
end
