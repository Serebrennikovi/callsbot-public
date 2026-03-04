# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class SendReminderJobTest < ActiveSupport::TestCase
  setup do
    ENV["TELEGRAM_BOT_TOKEN"] = "test_token_123"
    ENV["APP_BASE_URL"] = "https://example.com"

    @sent_messages = []
    sent_messages = @sent_messages

    @build_room_buttons_calls = []
    build_room_buttons_calls = @build_room_buttons_calls

    @mock_bot = Object.new
    @mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }
    @mock_bot.define_singleton_method(:build_room_buttons) do |room, **opts|
      build_room_buttons_calls << { room: room, opts: opts }
      :stub_markup
    end

    @user = User.create!(telegram_id: 77_701, name: "Reminder User")
    @room = Room.create!(
      room_name: "reminder_room_#{SecureRandom.hex(4)}",
      status: "active",
      host_secret: "hostsecret123",
      ai_enabled: true
    )
  end

  teardown do
    ENV.delete("TELEGRAM_BOT_TOKEN")
    ENV.delete("APP_BASE_URL")
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def create_sc(scheduled_at:, reminder_sent: false, room: @room, topic: "Team Sync")
    sc = ScheduledCall.new(
      user: @user, room: room, topic: topic,
      scheduled_at: scheduled_at, telegram_chat_id: 77_701,
      reminder_sent: reminder_sent
    )
    sc.save!(validate: false)
    sc
  end

  def run_job
    TelegramBotService.stub(:new, @mock_bot) do
      SendReminderJob.perform_now
    end
  end

  # ---------------------------------------------------------------------------
  # Tests
  # ---------------------------------------------------------------------------

  test "sends reminder for upcoming call and marks reminder_sent" do
    sc = create_sc(scheduled_at: 5.minutes.from_now)

    run_job

    assert_equal 1, @sent_messages.length
    assert_equal 77_701, @sent_messages.first[:chat_id]
    assert_includes @sent_messages.first[:text], "Team Sync"
    assert_includes @sent_messages.first[:text], "10 minutes"
    assert_equal :stub_markup, @sent_messages.first[:reply_markup]

    sc.reload
    assert sc.reminder_sent, "reminder_sent should be true after successful send"
  end

  test "does not send reminder when already sent (reminder_sent = true)" do
    create_sc(scheduled_at: 5.minutes.from_now, reminder_sent: true)

    run_job

    assert_equal 0, @sent_messages.length
  end

  test "skips calls scheduled in the past" do
    sc = create_sc(scheduled_at: 5.minutes.ago)

    run_job

    assert_equal 0, @sent_messages.length
    sc.reload
    assert_not sc.reminder_sent
  end

  test "skips calls for rooms with status ended" do
    ended_room = Room.create!(
      room_name: "ended_room_#{SecureRandom.hex(4)}",
      status: "ended"
    )
    sc = create_sc(scheduled_at: 5.minutes.from_now, room: ended_room)

    run_job

    assert_equal 0, @sent_messages.length
    sc.reload
    assert_not sc.reminder_sent
  end

  test "skips calls scheduled more than 10 minutes from now" do
    sc = create_sc(scheduled_at: 15.minutes.from_now)

    run_job

    assert_equal 0, @sent_messages.length
    sc.reload
    assert_not sc.reminder_sent
  end

  test "sends reminders for multiple upcoming calls" do
    user2 = User.create!(telegram_id: 77_702, name: "Second User")
    room2 = Room.create!(room_name: "reminder_room2_#{SecureRandom.hex(4)}", status: "active")

    sc1 = create_sc(scheduled_at: 3.minutes.from_now)
    sc2 = ScheduledCall.new(
      user: user2, room: room2, topic: "Design Review",
      scheduled_at: 7.minutes.from_now, telegram_chat_id: 77_702
    )
    sc2.save!(validate: false)

    run_job

    assert_equal 2, @sent_messages.length
    sc1.reload
    sc2.reload
    assert sc1.reminder_sent
    assert sc2.reminder_sent
  end

  test "reminder_sent stays false when send_message raises" do
    sc = create_sc(scheduled_at: 5.minutes.from_now)

    failing_bot = Object.new
    failing_bot.define_singleton_method(:send_message) { |**_kw| raise "Telegram API error" }
    failing_bot.define_singleton_method(:build_room_buttons) { |_room, **_opts| :stub_markup }

    # Job should not raise — error is rescued and logged
    assert_nothing_raised do
      TelegramBotService.stub(:new, failing_bot) do
        SendReminderJob.perform_now
      end
    end

    sc.reload
    assert_not sc.reminder_sent, "reminder_sent should stay false when send fails"
  end

  test "escapes HTML characters in topic to prevent Telegram parse error" do
    sc = create_sc(scheduled_at: 5.minutes.from_now, topic: "Meeting <urgent> & planning")

    run_job

    assert_equal 1, @sent_messages.length
    text = @sent_messages.first[:text]
    assert_includes text, "&lt;urgent&gt;"
    assert_includes text, "&amp;"
    refute_includes text, "<urgent>"

    sc.reload
    assert sc.reminder_sent
  end

  test "passes correct host_secret and scheduled_at to build_room_buttons" do
    scheduled_time = 5.minutes.from_now
    sc = create_sc(scheduled_at: scheduled_time)

    run_job

    assert_equal 1, @build_room_buttons_calls.length
    call = @build_room_buttons_calls.first
    assert_equal @room, call[:room]
    assert_equal "hostsecret123", call[:opts][:host_secret]
    assert_in_delta scheduled_time.to_i, call[:opts][:scheduled_at].to_i, 1
  end

  test "DB error on one record does not roll back reminder_sent for already-processed records" do
    sc1 = create_sc(scheduled_at: 3.minutes.from_now)
    user2 = User.create!(telegram_id: 77_703, name: "User 2")
    room2 = Room.create!(room_name: "reminder_room3_#{SecureRandom.hex(4)}", status: "active", host_secret: "s2")
    sc2 = ScheduledCall.new(
      user: user2, room: room2, topic: "Second Call",
      scheduled_at: 7.minutes.from_now, telegram_chat_id: 77_703
    )
    sc2.save!(validate: false)

    sent_chat_ids = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_chat_ids << kw[:chat_id] }
    mock_bot.define_singleton_method(:build_room_buttons) { |_room, **_opts| :markup }

    # Patch update! at class level: raise only for sc2, pass through for sc1
    original_update = ScheduledCall.instance_method(:update!)
    sc2_id = sc2.id
    ScheduledCall.define_method(:update!) do |**attrs|
      raise ActiveRecord::StatementInvalid, "simulated DB error" if id == sc2_id
      original_update.bind(self).call(**attrs)
    end

    begin
      TelegramBotService.stub(:new, mock_bot) do
        assert_nothing_raised { SendReminderJob.perform_now }
      end
    ensure
      ScheduledCall.define_method(:update!, original_update)
    end

    sc1.reload
    sc2.reload
    assert sc1.reminder_sent, "SAVEPOINT must isolate sc2 DB error — sc1.reminder_sent should stay true"
    assert_not sc2.reminder_sent, "sc2.reminder_sent should stay false after DB error"
    assert_includes sent_chat_ids, sc1.telegram_chat_id
    assert_includes sent_chat_ids, sc2.telegram_chat_id
  end
end
