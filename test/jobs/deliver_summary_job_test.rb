# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "stringio"

class DeliverSummaryJobTest < ActiveSupport::TestCase
  test "sends summary to host telegram when host exists and has telegram_id" do
    host = User.create!(telegram_id: 991_001, name: "Summary Host")
    room = Room.create!(
      room_name: "deliver_summary_room_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "Weekly Sync",
      host: host
    )
    summary = CallSummary.create!(
      room: room,
      summary_text: "Reviewed KPIs and agreed next steps."
    )

    sent_messages = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }

    TelegramBotService.stub(:new, mock_bot) do
      DeliverSummaryJob.perform_now(summary.id)
    end

    assert_equal 1, sent_messages.length
    assert_equal host.telegram_id, sent_messages.first[:chat_id]
    assert_equal "📝 Meeting Summary: Weekly Sync\n\nReviewed KPIs and agreed next steps.", sent_messages.first[:text]
  end

  test "skips and logs when room has no host" do
    room = Room.create!(
      room_name: "deliver_summary_no_host_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "Retro"
    )
    summary = CallSummary.create!(room: room, summary_text: "No host case")

    sent_messages = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }

    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      TelegramBotService.stub(:new, mock_bot) do
        DeliverSummaryJob.perform_now(summary.id)
      end
    end

    assert_equal 0, sent_messages.length
    assert_includes log_io.string, "[DeliverSummaryJob] Room##{room.id} has no host, skipping summary delivery"
  end

  test "skips and logs when host has no telegram_id" do
    fake_host = Struct.new(:id, :telegram_id).new(42, nil)
    fake_room = Struct.new(:id, :host, :topic).new(77, fake_host, "Call Topic")
    fake_summary = Struct.new(:id, :room, :summary_text).new(1234, fake_room, "Summary text")

    fake_scope = Object.new
    fake_scope.define_singleton_method(:find_by) do |id:|
      id == 1234 ? fake_summary : nil
    end

    sent_messages = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }

    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      CallSummary.stub(:includes, fake_scope) do
        TelegramBotService.stub(:new, mock_bot) do
          DeliverSummaryJob.perform_now(1234)
        end
      end
    end

    assert_equal 0, sent_messages.length
    assert_includes log_io.string, "[DeliverSummaryJob] Host#42 has no telegram_id, skipping summary delivery"
  end
end
