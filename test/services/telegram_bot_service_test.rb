# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "telegram/bot"

class TelegramBotServiceTest < ActiveSupport::TestCase
  setup do
    ENV["TELEGRAM_BOT_TOKEN"] = "test_token_123"
    ENV["APP_BASE_URL"] = "https://example.com"

    # Stub Telegram::Bot::Client.new to avoid real API calls
    @mock_api = Minitest::Mock.new
    mock_client = Object.new
    mock_client.define_singleton_method(:api) { @mock_api }

    Telegram::Bot::Client.stub(:new, mock_client) do
      @service = TelegramBotService.new
    end

    # Re-stub for use in tests by replacing the @bot internals
    @service.instance_variable_set(:@bot, Object.new.tap { |b|
      api = @mock_api
      b.define_singleton_method(:api) { api }
    })
  end

  teardown do
    ENV.delete("TELEGRAM_BOT_TOKEN")
    ENV.delete("APP_BASE_URL")
  end

  # --- join_button ---

  test "join_button returns URL button with room join URL" do
    btn = @service.join_button("my_room")

    assert_equal "📹 Join Room", btn.text
    assert_equal "https://example.com/rooms/my_room", btn.url
  end

  test "join_button includes host_secret in URL when provided" do
    btn = @service.join_button("my_room", host_secret: "abc123")

    assert_equal "https://example.com/rooms/my_room?hs=abc123", btn.url
  end

  test "join_button has no host_secret param when not provided" do
    btn = @service.join_button("my_room")

    refute_includes btn.url, "hs="
  end

  # --- ai_toggle_button ---

  test "ai_toggle_button shows Disable AI when ai_enabled is true" do
    btn = @service.ai_toggle_button("my_room", ai_enabled: true)

    assert_equal "🤖 Disable AI", btn.text
    assert_equal "toggle_ai:my_room", btn.callback_data
  end

  test "ai_toggle_button shows Enable AI when ai_enabled is false" do
    btn = @service.ai_toggle_button("my_room", ai_enabled: false)

    assert_equal "🤖 Enable AI", btn.text
    assert_equal "toggle_ai:my_room", btn.callback_data
  end

  # --- schedule_confirm_buttons ---

  test "schedule_confirm_buttons returns inline keyboard with 3 buttons" do
    markup = @service.schedule_confirm_buttons

    assert_instance_of Telegram::Bot::Types::InlineKeyboardMarkup, markup
    row = markup.inline_keyboard.first
    assert_equal 3, row.length
    assert_equal "✅ Confirm", row[0].text
    assert_equal "✏️ Edit",    row[1].text
    assert_equal "❌ Cancel",  row[2].text
    assert_equal "schedule:confirm", row[0].callback_data
    assert_equal "schedule:edit",    row[1].callback_data
    assert_equal "schedule:cancel",  row[2].callback_data
  end

  # --- build_room_buttons ---

  test "build_room_buttons includes Join and AI toggle without calendar" do
    room = build_room("test_room", ai_enabled: true)
    markup = @service.build_room_buttons(room)

    assert_instance_of Telegram::Bot::Types::InlineKeyboardMarkup, markup
    buttons = markup.inline_keyboard.first
    assert_equal 2, buttons.length

    join = buttons[0]
    assert_equal "📹 Join Room", join.text
    assert_equal "https://example.com/rooms/test_room", join.url

    ai = buttons[1]
    assert_equal "🤖 Disable AI", ai.text
    assert_equal "toggle_ai:test_room", ai.callback_data
  end

  test "build_room_buttons includes Calendar button when scheduled_at provided" do
    room = build_room("test_room", ai_enabled: false)
    scheduled_at = Time.utc(2026, 3, 15, 10, 0, 0)
    markup = @service.build_room_buttons(room, scheduled_at: scheduled_at)

    buttons = markup.inline_keyboard.first
    assert_equal 3, buttons.length

    calendar = buttons[1]
    assert_equal "📅 Add to Calendar", calendar.text
    assert_match %r{calendar\.google\.com}, calendar.url
  end

  test "build_room_buttons passes host_secret to join button" do
    room = build_room("test_room", ai_enabled: true)
    markup = @service.build_room_buttons(room, host_secret: "secret42")

    join = markup.inline_keyboard.first[0]
    assert_includes join.url, "?hs=secret42"
  end

  test "build_room_buttons AI toggle reflects room ai_enabled state" do
    room_on  = build_room("room_on",  ai_enabled: true)
    room_off = build_room("room_off", ai_enabled: false)

    btn_on  = @service.build_room_buttons(room_on).inline_keyboard.first.last
    btn_off = @service.build_room_buttons(room_off).inline_keyboard.first.last

    assert_equal "🤖 Disable AI", btn_on.text
    assert_equal "🤖 Enable AI",  btn_off.text
  end

  private

  def build_room(room_name, ai_enabled: true, topic: nil)
    Room.new(room_name: room_name, ai_enabled: ai_enabled, topic: topic)
  end
end
