# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class TelegramCommandHandlerScheduleTest < ActiveSupport::TestCase
  setup do
    ENV["TELEGRAM_BOT_TOKEN"] = "test_token_123"
    ENV["APP_BASE_URL"]       = "https://example.com"
    ENV["OPENAI_API_KEY"]     = "test_openai_key"
    ENV["LIVEKIT_API_KEY"]    = "test_key"
    ENV["LIVEKIT_API_SECRET"] = "test_secret"
    ENV["LIVEKIT_URL"]        = "http://livekit:7880"

    @sent_messages  = []
    @sent_typings   = []
    @sent_callbacks = []

    sent_messages  = @sent_messages
    sent_typings   = @sent_typings
    sent_callbacks = @sent_callbacks

    @mock_bot = Object.new
    @mock_bot.define_singleton_method(:send_message)           { |**kw| sent_messages  << kw }
    @mock_bot.define_singleton_method(:send_typing)            { |**kw| sent_typings   << kw }
    @mock_bot.define_singleton_method(:answer_callback_query)  { |**kw| sent_callbacks << kw }
    @mock_bot.define_singleton_method(:edit_message_reply_markup) { |**_| nil }
    @mock_bot.define_singleton_method(:build_room_buttons)     { |_room, **_opts| :stub_markup }
    @mock_bot.define_singleton_method(:schedule_confirm_buttons) { :stub_confirm_markup }

    TelegramBotService.stub(:new, @mock_bot) do
      @handler = TelegramCommandHandler.new
    end
    @handler.instance_variable_set(:@bot, @mock_bot)
  end

  teardown do
    %w[TELEGRAM_BOT_TOKEN APP_BASE_URL OPENAI_API_KEY LIVEKIT_API_KEY LIVEKIT_API_SECRET LIVEKIT_URL].each do |k|
      ENV.delete(k)
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def msg(text:, chat_id: 100, tg_id: 999_999, first_name: "Alice", username: "alice_tg")
    {
      "text" => text,
      "chat" => { "id" => chat_id },
      "from" => { "id" => tg_id, "first_name" => first_name,
                  "username" => username, "language_code" => "en" }
    }
  end

  def cbq(data:, tg_id: 999_999, chat_id: 100, message_id: 42)
    {
      "id"      => "cb_#{data}",
      "data"    => data,
      "from"    => { "id" => tg_id },
      "message" => { "message_id" => message_id, "chat" => { "id" => chat_id } }
    }
  end

  def parsed_ok(topic: "Design review", scheduled_at: nil)
    scheduled_at ||= 1.day.from_now.utc.iso8601
    { "topic" => topic, "scheduled_at" => scheduled_at }
  end

  # Stub ParseScheduleService to return a successful result
  def stub_parser_ok(topic: "Design review", scheduled_at: nil)
    at = scheduled_at || 1.day.from_now.utc.iso8601
    obj = Object.new
    obj.define_singleton_method(:parse) { |*| { "topic" => topic, "scheduled_at" => at } }
    obj
  end

  # Stub ParseScheduleService to raise an error
  def stub_parser_error
    obj = Object.new
    obj.define_singleton_method(:parse) { |*| raise ParseScheduleService::Error, "timeout" }
    obj
  end

  # Stub REDIS for no active schedule (exists? = false)
  def no_schedule(&block)
    REDIS.stub(:exists?, false, &block)
  end

  # Stub REDIS with an active schedule state
  def with_schedule(state_data)
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        yield
      end
    end
  end

  # ---------------------------------------------------------------------------
  # /schedule without text
  # ---------------------------------------------------------------------------

  test "/schedule without text sends prompt and sets awaiting_text state (TTL 1800s)" do
    set_calls = []
    no_schedule do
      REDIS.stub(:setex, ->(key, ttl, val) { set_calls << { key: key, ttl: ttl, val: JSON.parse(val) }; "OK" }) do
        @handler.handle(msg(text: "/schedule"))
      end
    end

    assert_equal 1, @sent_messages.size
    assert_match "topic and time",  @sent_messages.first[:text]
    assert_match "friday 10am",     @sent_messages.first[:text]
    assert_equal 1, set_calls.size
    assert_equal "awaiting_text",   set_calls.first[:val]["state"]
    assert_equal 1800,              set_calls.first[:ttl]
    assert_match TelegramCommandHandler::SCHEDULE_STATE_KEY_PREFIX, set_calls.first[:key]
  end

  # ---------------------------------------------------------------------------
  # /schedule with text — happy path
  # ---------------------------------------------------------------------------

  test "/schedule with text sends typing, parses, and shows confirmation" do
    set_calls = []
    no_schedule do
      REDIS.stub(:setex, ->(key, ttl, val) { set_calls << JSON.parse(val); "OK" }) do
        ParseScheduleService.stub(:new, stub_parser_ok) do
          @handler.handle(msg(text: "/schedule friday 10am design review"))
        end
      end
    end

    assert_equal 1, @sent_typings.size
    assert_equal 1, @sent_messages.size
    assert_match "Got it",                @sent_messages.first[:text]
    assert_match "Design review",         @sent_messages.first[:text]
    assert_equal :stub_confirm_markup,    @sent_messages.first[:reply_markup]
    assert_equal "awaiting_confirm",      set_calls.last["state"]
    assert_equal "Design review",         set_calls.last["topic"]
  end

  test "/schedule confirmation message contains formatted time in MSK" do
    at = Time.now.utc.tomorrow.change(hour: 7, min: 30) # 07:30 UTC = 10:30 MSK
    no_schedule do
      REDIS.stub(:setex, ->(*) { "OK" }) do
        ParseScheduleService.stub(:new, stub_parser_ok(scheduled_at: at.iso8601)) do
          @handler.handle(msg(text: "/schedule friday 10am design review"))
        end
      end
    end

    assert_match "MSK", @sent_messages.first[:text]
    assert_match "10:30", @sent_messages.first[:text]
  end

  test "/schedule HTML-escapes special characters in topic" do
    no_schedule do
      REDIS.stub(:setex, ->(*) { "OK" }) do
        ParseScheduleService.stub(:new, stub_parser_ok(topic: "Q&A <session>")) do
          @handler.handle(msg(text: "/schedule friday Q&A"))
        end
      end
    end

    text = @sent_messages.first[:text]
    assert_match "Q&amp;A", text
    assert_match "&lt;session&gt;", text
    refute_match "<session>", text
  end

  # ---------------------------------------------------------------------------
  # /schedule with text — error cases
  # ---------------------------------------------------------------------------

  test "/schedule sends error message when ParseScheduleService raises" do
    no_schedule do
      ParseScheduleService.stub(:new, stub_parser_error) do
        @handler.handle(msg(text: "/schedule something"))
      end
    end

    assert_equal 1, @sent_messages.size
    assert_match "couldn't process", @sent_messages.first[:text]
    assert_empty @sent_typings.drop(1) # typing was sent but no confirmation
  end

  test "/schedule asks for missing info when LLM returns blank topic" do
    parser = Object.new
    parser.define_singleton_method(:parse) { |*| { "topic" => "", "scheduled_at" => 1.day.from_now.utc.iso8601 } }

    no_schedule do
      ParseScheduleService.stub(:new, parser) do
        @handler.handle(msg(text: "/schedule at 3pm"))
      end
    end

    assert_match "topic", @sent_messages.first[:text]
  end

  test "/schedule asks for missing info when LLM returns blank scheduled_at" do
    parser = Object.new
    parser.define_singleton_method(:parse) { |*| { "topic" => "Meeting", "scheduled_at" => "" } }

    no_schedule do
      ParseScheduleService.stub(:new, parser) do
        @handler.handle(msg(text: "/schedule something"))
      end
    end

    assert_match "time", @sent_messages.first[:text]
  end

  test "/schedule rejects past date" do
    parser = Object.new
    parser.define_singleton_method(:parse) { |*| { "topic" => "Meeting", "scheduled_at" => 1.hour.ago.utc.iso8601 } }

    no_schedule do
      ParseScheduleService.stub(:new, parser) do
        @handler.handle(msg(text: "/schedule yesterday"))
      end
    end

    assert_match "future",   @sent_messages.first[:text]
    assert_match "30 days",  @sent_messages.first[:text]
  end

  test "/schedule rejects date more than 30 days ahead" do
    parser = Object.new
    parser.define_singleton_method(:parse) { |*| { "topic" => "Meeting", "scheduled_at" => 31.days.from_now.utc.iso8601 } }

    no_schedule do
      ParseScheduleService.stub(:new, parser) do
        @handler.handle(msg(text: "/schedule in 2 months"))
      end
    end

    assert_match "30 days", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # schedule:confirm callback
  # ---------------------------------------------------------------------------

  test "schedule:confirm creates Room and ScheduledCall atomically and sends room buttons" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Design review",
      "scheduled_at" => scheduled_at.iso8601, "context" => "some text"
    }

    # claim_schedule_state uses GETDEL (atomic get+delete)
    REDIS.stub(:getdel, state_data.to_json) do
      assert_difference [ "Room.count", "ScheduledCall.count" ], 1 do
        @handler.handle_callback(cbq(data: "schedule:confirm", tg_id: user.telegram_id))
      end
    end

    room = Room.order(created_at: :desc).first
    sc   = ScheduledCall.order(created_at: :desc).first

    assert_equal user.id,         room.host_id
    assert_equal "Design review", room.topic
    assert_equal "active",        room.status
    assert_not_nil                room.host_secret
    assert_equal 16,              room.host_secret.length
    assert_match "room_",         room.room_name

    assert_equal room.id,         sc.room_id
    assert_equal user.id,         sc.user_id
    assert_equal "Design review", sc.topic
    assert_equal 100,             sc.telegram_chat_id

    assert_equal 1, @sent_messages.size
    assert_match "Scheduled",     @sent_messages.first[:text]
    assert_equal :stub_markup,    @sent_messages.first[:reply_markup]
  end

  test "schedule:confirm re-validates time and rejects if scheduled_at is now in past" do
    user       = users(:host)
    state_data = {
      "state" => "awaiting_confirm", "topic" => "Old meeting",
      "scheduled_at" => 1.hour.ago.utc.iso8601, "context" => nil
    }

    REDIS.stub(:getdel, state_data.to_json) do
      assert_no_difference [ "Room.count", "ScheduledCall.count" ] do
        @handler.handle_callback(cbq(data: "schedule:confirm", tg_id: user.telegram_id))
      end
    end

    assert_match "already passed", @sent_messages.first[:text]
  end

  test "schedule:confirm rolls back Room when Room.create! validation fails" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    # topic > 200 chars causes Room.create! to fail (validates length: max 200)
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "X" * 201,
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    REDIS.stub(:getdel, state_data.to_json) do
      assert_no_difference "Room.count" do
        @handler.handle_callback(cbq(data: "schedule:confirm", tg_id: user.telegram_id))
      end
    end

    assert_match "went wrong", @sent_messages.first[:text]
  end

  test "schedule:confirm rolls back Room when ScheduledCall.create! fails" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Design review",
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    REDIS.stub(:getdel, state_data.to_json) do
      ScheduledCall.stub(:create!, ->(*) { raise ActiveRecord::RecordInvalid.new(ScheduledCall.new) }) do
        assert_no_difference [ "Room.count", "ScheduledCall.count" ] do
          @handler.handle_callback(cbq(data: "schedule:confirm", tg_id: user.telegram_id))
        end
      end
    end

    assert_match "went wrong", @sent_messages.first[:text]
  end

  test "schedule:confirm does nothing when session expired (state_data nil)" do
    REDIS.stub(:getdel, nil) do
      assert_no_difference [ "Room.count", "ScheduledCall.count" ] do
        @handler.handle_callback(cbq(data: "schedule:confirm"))
      end
    end

    assert_empty @sent_messages
  end

  test "schedule:confirm sends error when user not found in DB" do
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Design review",
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    # tg_id: 0 — no user with this id exists
    REDIS.stub(:getdel, state_data.to_json) do
      assert_no_difference [ "Room.count", "ScheduledCall.count" ] do
        @handler.handle_callback(cbq(data: "schedule:confirm", tg_id: 0))
      end
    end

    assert_equal 1, @sent_messages.size
    assert_match "went wrong", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # schedule:edit callback
  # ---------------------------------------------------------------------------

  test "schedule:edit sends correction prompt and transitions to awaiting_edit" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Design review",
      "scheduled_at" => scheduled_at.iso8601, "context" => "original text"
    }

    set_calls = []
    REDIS.stub(:get, state_data.to_json) do
      REDIS.stub(:setex, ->(key, ttl, val) { set_calls << JSON.parse(val); "OK" }) do
        @handler.handle_callback(cbq(data: "schedule:edit", tg_id: user.telegram_id))
      end
    end

    assert_equal 1, @sent_messages.size
    assert_match "What should I change", @sent_messages.first[:text]
    assert_equal 1, set_calls.size
    assert_equal "awaiting_edit",    set_calls.first["state"]
    assert_equal "Design review",    set_calls.first["topic"]
    assert_equal scheduled_at.iso8601, set_calls.first["scheduled_at"]
  end

  # ---------------------------------------------------------------------------
  # schedule:cancel callback
  # ---------------------------------------------------------------------------

  test "schedule:cancel clears state and sends Cancelled" do
    del_keys = []
    REDIS.stub(:del, ->(key) { del_keys << key; 1 }) do
      @handler.handle_callback(cbq(data: "schedule:cancel"))
    end

    assert_equal 1, del_keys.size
    assert_match "Cancelled", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # Text replies instead of buttons (awaiting_confirm state)
  # ---------------------------------------------------------------------------

  test "'yes' in awaiting_confirm triggers confirm and creates records" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    # handle_schedule_text: get (for routing) + getdel (for confirm claim)
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:getdel, state_data.to_json) do
          assert_difference [ "Room.count", "ScheduledCall.count" ], 1 do
            @handler.handle(msg(text: "yes", tg_id: user.telegram_id))
          end
        end
      end
    end

    assert_match "Scheduled", @sent_messages.first[:text]
  end

  test "'YES' (uppercase) in awaiting_confirm also triggers confirm" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:getdel, state_data.to_json) do
          assert_difference [ "Room.count", "ScheduledCall.count" ], 1 do
            @handler.handle(msg(text: "YES", tg_id: user.telegram_id))
          end
        end
      end
    end
  end

  test "'ok' in awaiting_confirm triggers confirm" do
    user         = users(:host)
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => scheduled_at.iso8601, "context" => nil
    }

    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:getdel, state_data.to_json) do
          assert_difference [ "Room.count", "ScheduledCall.count" ], 1 do
            @handler.handle(msg(text: "ok", tg_id: user.telegram_id))
          end
        end
      end
    end
  end

  test "'no' in awaiting_confirm cancels the flow" do
    state_data = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => 2.hours.from_now.utc.iso8601, "context" => nil
    }

    del_keys = []
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:del, ->(key) { del_keys << key; 1 }) do
          @handler.handle(msg(text: "no"))
        end
      end
    end

    assert_equal 1, del_keys.size
    assert_match "Cancelled", @sent_messages.first[:text]
  end

  test "'отмена' (Russian) in awaiting_confirm cancels the flow" do
    state_data = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => 2.hours.from_now.utc.iso8601, "context" => nil
    }

    del_keys = []
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:del, ->(key) { del_keys << key; 1 }) do
          @handler.handle(msg(text: "отмена"))
        end
      end
    end

    assert_equal 1, del_keys.size
    assert_match "Cancelled", @sent_messages.first[:text]
  end

  test "other text in awaiting_confirm is treated as correction and re-parsed" do
    state_data = {
      "state" => "awaiting_confirm", "topic" => "Team sync",
      "scheduled_at" => 2.hours.from_now.utc.iso8601, "context" => "original"
    }

    set_calls = []
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:setex, ->(key, ttl, val) { set_calls << JSON.parse(val); "OK" }) do
          ParseScheduleService.stub(:new, stub_parser_ok(topic: "Updated topic")) do
            @handler.handle(msg(text: "make it tuesday instead"))
          end
        end
      end
    end

    assert_equal 1, @sent_typings.size
    assert_equal "awaiting_confirm", set_calls.last["state"]
    assert_equal "Updated topic",    set_calls.last["topic"]
  end

  # ---------------------------------------------------------------------------
  # awaiting_text state: any text triggers parse
  # ---------------------------------------------------------------------------

  test "text in awaiting_text triggers parse and shows confirmation" do
    state_data = {
      "state" => "awaiting_text", "topic" => nil, "scheduled_at" => nil, "context" => nil
    }

    set_calls = []
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:setex, ->(key, ttl, val) { set_calls << JSON.parse(val); "OK" }) do
          ParseScheduleService.stub(:new, stub_parser_ok) do
            @handler.handle(msg(text: "friday 10am design review"))
          end
        end
      end
    end

    assert_equal 1, @sent_typings.size
    assert_equal 1, @sent_messages.size
    assert_match "Got it",        @sent_messages.first[:text]
    assert_equal "awaiting_confirm", set_calls.last["state"]
  end

  # ---------------------------------------------------------------------------
  # awaiting_edit state: text re-parses with context
  # ---------------------------------------------------------------------------

  test "text in awaiting_edit re-parses with previous topic and time as context" do
    scheduled_at = 2.hours.from_now.utc
    state_data   = {
      "state" => "awaiting_edit", "topic" => "Old topic",
      "scheduled_at" => scheduled_at.iso8601, "context" => "original text"
    }

    captured_context = nil
    parser = Object.new
    parser.define_singleton_method(:parse) do |_txt, context: nil|
      captured_context = context
      { "topic" => "New topic", "scheduled_at" => scheduled_at.iso8601 }
    end

    set_calls = []
    REDIS.stub(:exists?, true) do
      REDIS.stub(:get, state_data.to_json) do
        REDIS.stub(:setex, ->(key, ttl, val) { set_calls << JSON.parse(val); "OK" }) do
          ParseScheduleService.stub(:new, parser) do
            @handler.handle(msg(text: "change time to 3pm"))
          end
        end
      end
    end

    assert_not_nil captured_context
    assert_match "Old topic", captured_context     # previous data passed as context
    assert_match scheduled_at.iso8601, captured_context
    assert_equal "awaiting_confirm", set_calls.last["state"]
    assert_equal "New topic",        set_calls.last["topic"]
  end

  # ---------------------------------------------------------------------------
  # answer_callback_query always called (ensure block)
  # ---------------------------------------------------------------------------

  test "schedule callbacks always call answer_callback_query (ensure block)" do
    REDIS.stub(:getdel, nil) do
      REDIS.stub(:del, ->(_) { 1 }) do
        @handler.handle_callback(cbq(data: "schedule:cancel"))
      end
    end

    assert_equal 1, @sent_callbacks.size
    assert_equal "cb_schedule:cancel", @sent_callbacks.first[:callback_query_id]
  end
end
