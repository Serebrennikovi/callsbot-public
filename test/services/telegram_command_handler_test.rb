# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class TelegramCommandHandlerTest < ActiveSupport::TestCase
  setup do
    ENV["TELEGRAM_BOT_TOKEN"] = "test_token_123"
    ENV["APP_BASE_URL"]       = "https://example.com"
    ENV["LIVEKIT_API_KEY"]    = "test_key"
    ENV["LIVEKIT_API_SECRET"] = "test_secret"
    ENV["LIVEKIT_URL"]        = "http://livekit:7880"

    @sent_messages  = []
    @sent_callbacks = []
    @edited_markups = []

    sent_messages  = @sent_messages
    sent_callbacks = @sent_callbacks
    edited_markups = @edited_markups

    @mock_bot = Object.new
    @mock_bot.define_singleton_method(:send_message)           { |**kw| sent_messages  << kw }
    @mock_bot.define_singleton_method(:answer_callback_query)  { |**kw| sent_callbacks << kw }
    @mock_bot.define_singleton_method(:edit_message_reply_markup) { |**kw| edited_markups << kw }
    @mock_bot.define_singleton_method(:build_room_buttons)     { |_room, **_opts| :stub_markup }
    @mock_bot.define_singleton_method(:ai_toggle_button)       { |_n, **_o| :stub_ai_btn }

    TelegramBotService.stub(:new, @mock_bot) do
      @handler = TelegramCommandHandler.new
    end
    @handler.instance_variable_set(:@bot, @mock_bot)
  end

  teardown do
    %w[TELEGRAM_BOT_TOKEN APP_BASE_URL LIVEKIT_API_KEY LIVEKIT_API_SECRET LIVEKIT_URL].each do |k|
      ENV.delete(k)
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def msg(text:, chat_id: 100, tg_id: 999_999, first_name: "Alice", username: "alice_tg", language_code: "en")
    {
      "text" => text,
      "chat" => { "id" => chat_id },
      "from" => { "id" => tg_id, "first_name" => first_name,
                  "username" => username, "language_code" => language_code }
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

  # Stubs REDIS.exists? to return false (no active schedule flow)
  def no_schedule(&block)
    REDIS.stub(:exists?, false, &block)
  end

  # Returns a LivekitService stub that succeeds on create_room
  def stub_livekit_ok
    obj = Object.new
    obj.define_singleton_method(:create_room) { |*| true }
    obj
  end

  # Returns a LivekitService stub that raises on create_room
  def stub_livekit_fail
    obj = Object.new
    obj.define_singleton_method(:create_room) { |*| raise LivekitService::Error, "timeout" }
    obj
  end

  # ---------------------------------------------------------------------------
  # /start and /help
  # ---------------------------------------------------------------------------

  test "/start creates a new user and sends welcome message" do
    no_schedule do
      assert_difference "User.count", 1 do
        @handler.handle(msg(text: "/start"))
      end
    end

    assert_equal 1, @sent_messages.size
    assert_match "Welcome",  @sent_messages.first[:text]
    assert_match "/call",    @sent_messages.first[:text]
    assert_match "/mycalls", @sent_messages.first[:text]
  end

  test "/start finds existing user and updates profile fields" do
    user = users(:host)

    no_schedule do
      assert_no_difference "User.count" do
        @handler.handle(msg(text: "/start", tg_id: user.telegram_id,
                            first_name: "NewName", username: "new_handle"))
      end
    end

    user.reload
    assert_equal "NewName",    user.name
    assert_equal "new_handle", user.telegram_username
  end

  test "/help sends the same welcome text as /start" do
    no_schedule do
      @handler.handle(msg(text: "/start"))
      start_text = @sent_messages.last[:text]

      @handler.handle(msg(text: "/help"))
      help_text = @sent_messages.last[:text]

      assert_equal start_text, help_text
    end
  end

  test "/start@botname is handled as /start" do
    no_schedule do
      assert_difference "User.count", 1 do
        @handler.handle(msg(text: "/start@callsbot"))
      end
    end

    assert_match "Welcome", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # /call
  # ---------------------------------------------------------------------------

  test "/call creates a Room and sends reply_markup" do
    user = users(:host)

    no_schedule do
      LivekitService.stub(:new, stub_livekit_ok) do
        assert_difference "Room.count", 1 do
          @handler.handle(msg(text: "/call", tg_id: user.telegram_id))
        end
      end
    end

    room = Room.order(created_at: :desc).first
    assert_equal user.id,  room.host_id
    assert_equal "active", room.status
    assert_nil   room.topic
    assert_not_nil room.host_secret
    assert_equal 16, room.host_secret.length

    assert_equal 1, @sent_messages.size
    assert_equal :stub_markup, @sent_messages.first[:reply_markup]
  end

  test "/call with topic saves topic to room" do
    user = users(:host)

    no_schedule do
      LivekitService.stub(:new, stub_livekit_ok) do
        @handler.handle(msg(text: "/call Team sync", tg_id: user.telegram_id))
      end
    end

    room = Room.order(created_at: :desc).first
    assert_equal "Team sync", room.topic
    assert_match "Team sync", @sent_messages.first[:text]
  end

  test "/call enforces active room limit of 3" do
    user = users(:host)
    # host already has rooms(:one) active. Create 2 more to hit limit.
    Room.create!(room_name: "room_lim_2", host_id: user.id, status: "active", ai_enabled: true)
    Room.create!(room_name: "room_lim_3", host_id: user.id, status: "active", ai_enabled: true)

    no_schedule do
      assert_no_difference "Room.count" do
        @handler.handle(msg(text: "/call", tg_id: user.telegram_id))
      end
    end

    assert_match "too many active rooms", @sent_messages.first[:text]
  end

  test "/call sends error and skips DB save when LiveKit fails" do
    user = users(:host)

    no_schedule do
      LivekitService.stub(:new, stub_livekit_fail) do
        assert_no_difference "Room.count" do
          @handler.handle(msg(text: "/call", tg_id: user.telegram_id))
        end
      end
    end

    assert_match "couldn't create room", @sent_messages.first[:text]
  end

  test "/call calls LiveKit delete_room (compensation) when DB save fails" do
    user = users(:host)
    deleted = []

    stub_lk = Object.new
    stub_lk.define_singleton_method(:create_room) { |*| true }
    stub_lk.define_singleton_method(:delete_room) { |rn| deleted << rn }

    # fake room whose save returns false
    fake_room = Room.allocate
    fake_room.define_singleton_method(:save) { false }

    no_schedule do
      LivekitService.stub(:new, stub_lk) do
        Room.stub(:new, ->(*) { fake_room }) do
          @handler.handle(msg(text: "/call", tg_id: user.telegram_id))
        end
      end
    end

    assert_equal 1, deleted.size, "delete_room should be called once for compensation"
    assert_match "couldn't create room", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # /mycalls
  # ---------------------------------------------------------------------------

  test "/mycalls shows empty state when no upcoming calls" do
    user = users(:member)  # member fixture has no scheduled calls

    no_schedule do
      @handler.handle(msg(text: "/mycalls", tg_id: user.telegram_id))
    end

    assert_match "No upcoming calls", @sent_messages.first[:text]
    assert_match "/schedule",          @sent_messages.first[:text]
  end

  test "/mycalls lists upcoming calls and mentions /cancel" do
    sc   = scheduled_calls(:upcoming)
    user = sc.user

    no_schedule do
      @handler.handle(msg(text: "/mycalls", tg_id: user.telegram_id))
    end

    assert_match sc.topic,  @sent_messages.first[:text]
    assert_match "/cancel", @sent_messages.first[:text]
  end

  # ---------------------------------------------------------------------------
  # Unknown commands and non-command text
  # ---------------------------------------------------------------------------

  test "unknown command sends friendly reply suggesting /help" do
    no_schedule do
      @handler.handle(msg(text: "/unknown_cmd"))
    end

    assert_equal 1, @sent_messages.size
    assert_match "/help", @sent_messages.first[:text]
  end

  test "non-command text without active schedule is silently ignored" do
    no_schedule do
      @handler.handle(msg(text: "hello bot"))
    end

    assert_empty @sent_messages
  end

  # ---------------------------------------------------------------------------
  # Schedule flow interruption
  # ---------------------------------------------------------------------------

  test "command while schedule flow is active clears schedule state" do
    deleted_keys = []

    REDIS.stub(:exists?, true) do
      REDIS.stub(:del, ->(key) { deleted_keys << key; 1 }) do
        @handler.handle(msg(text: "/help"))
      end
    end

    assert_equal 1, deleted_keys.size
    assert_match TelegramCommandHandler::SCHEDULE_STATE_KEY_PREFIX, deleted_keys.first
  end

  test "non-command text while schedule flow is active is silently routed to flow" do
    REDIS.stub(:exists?, true) do
      @handler.handle(msg(text: "tomorrow at 3pm"))
    end

    assert_empty @sent_messages
  end

  # ---------------------------------------------------------------------------
  # toggle_ai callback
  # ---------------------------------------------------------------------------

  test "toggle_ai toggles ai_enabled and calls edit_message_reply_markup" do
    room = rooms(:one)   # ai_enabled: true, host: host (tg_id 111111)
    user = users(:host)

    @handler.handle_callback(cbq(data: "toggle_ai:#{room.room_name}", tg_id: user.telegram_id))

    room.reload
    assert_equal false, room.ai_enabled
    assert_equal 1, @edited_markups.size
  end

  test "toggle_ai always calls answer_callback_query (ensure block)" do
    @handler.handle_callback(cbq(data: "toggle_ai:nonexistent", tg_id: 1))

    assert_equal 1, @sent_callbacks.size
    assert_equal "cb_toggle_ai:nonexistent", @sent_callbacks.first[:callback_query_id]
  end

  test "toggle_ai silently ignores rooms without a host (S01 rooms)" do
    room = rooms(:two)  # no host_id in fixture

    @handler.handle_callback(cbq(data: "toggle_ai:#{room.room_name}", tg_id: 999))

    room.reload
    assert_equal true, room.ai_enabled
    assert_empty @edited_markups
  end

  test "toggle_ai silently ignores when caller is not the host" do
    room = rooms(:one)  # host telegram_id: 111111

    @handler.handle_callback(cbq(data: "toggle_ai:#{room.room_name}", tg_id: 99999))

    room.reload
    assert_equal true, room.ai_enabled
    assert_empty @edited_markups
  end

  test "toggle_ai returns expiry text when message is nil (48h+ old message)" do
    room = rooms(:one)
    user = users(:host)

    cb = {
      "id"      => "cb_expired",
      "data"    => "toggle_ai:#{room.room_name}",
      "from"    => { "id" => user.telegram_id },
      "message" => nil
    }

    @handler.handle_callback(cb)

    assert_equal 1, @sent_callbacks.size
    assert_equal "Message expired, create a new call", @sent_callbacks.first[:text]
    assert_empty @edited_markups
  end
end
