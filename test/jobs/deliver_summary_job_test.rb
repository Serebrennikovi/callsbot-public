# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "stringio"

class DeliverSummaryJobTest < ActiveSupport::TestCase
  setup do
    @host = User.create!(telegram_id: 991_001, name: "Summary Host")
    @room = Room.create!(
      room_name: "deliver_summary_room_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "Weekly Sync",
      host: @host
    )
    @summary = CallSummary.create!(
      room: @room,
      summary_text: "Reviewed KPIs and agreed next steps."
    )

    @sent_messages = []
    @mock_bot = Object.new
    @mock_bot.define_singleton_method(:send_message) { |**kw| @sent_messages << kw }
    # Capture sent_messages ref for use inside singleton method
    sent = @sent_messages
    @mock_bot.define_singleton_method(:send_message) { |**kw| sent << kw }
  end

  test "sends summary to host via Telegram with parse_mode nil" do
    TelegramBotService.stub(:new, @mock_bot) do
      DeliverSummaryJob.perform_now(@summary.id)
    end

    assert_equal 1, @sent_messages.length
    msg = @sent_messages.first
    assert_equal @host.telegram_id, msg[:chat_id]
    assert_equal "📝 Meeting Summary: Weekly Sync\n\nReviewed KPIs and agreed next steps.", msg[:text]
    assert_nil msg[:parse_mode], "parse_mode must be nil to avoid HTML parsing of summary text"
  end

  test "sets delivered_at after successful send" do
    TelegramBotService.stub(:new, @mock_bot) do
      DeliverSummaryJob.perform_now(@summary.id)
    end

    @summary.reload
    assert_not_nil @summary.delivered_at
  end

  test "skips when already delivered" do
    @summary.update!(delivered_at: 1.hour.ago)

    TelegramBotService.stub(:new, @mock_bot) do
      DeliverSummaryJob.perform_now(@summary.id)
    end

    assert_equal 0, @sent_messages.length
  end

  test "skips when summary not found" do
    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      TelegramBotService.stub(:new, @mock_bot) do
        DeliverSummaryJob.perform_now(999_999)
      end
    end

    assert_equal 0, @sent_messages.length
    assert_includes log_io.string, "[DeliverSummaryJob] CallSummary#999999 not found, skipping"
  end

  test "skips and logs when room has no host" do
    room = Room.create!(
      room_name: "deliver_summary_no_host_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "Retro"
    )
    summary = CallSummary.create!(room: room, summary_text: "No host case")

    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      TelegramBotService.stub(:new, @mock_bot) do
        DeliverSummaryJob.perform_now(summary.id)
      end
    end

    assert_equal 0, @sent_messages.length
    assert_includes log_io.string, "[DeliverSummaryJob] Room##{room.id} has no host, skipping summary delivery"
  end

  test "uses fallback topic when topic is nil" do
    @room.update!(topic: nil)

    TelegramBotService.stub(:new, @mock_bot) do
      DeliverSummaryJob.perform_now(@summary.id)
    end

    assert_equal 1, @sent_messages.length
    assert_includes @sent_messages.first[:text], "Meeting Summary: Call"
  end

  test "skips delivery when summary_text is blank (transcript-only)" do
    transcript_only = CallSummary.create!(
      room: Room.create!(
        room_name: "deliver_summary_transcript_only_#{SecureRandom.hex(4)}",
        status: "ended",
        topic: "Transcript Only",
        host: @host
      ),
      summary_text: nil,
      transcript_text: "[host]: full transcript here"
    )

    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      TelegramBotService.stub(:new, @mock_bot) do
        DeliverSummaryJob.perform_now(transcript_only.id)
      end
    end

    assert_equal 0, @sent_messages.length
    assert_includes log_io.string, "has no summary_text (transcript-only), skipping delivery"
  end

  test "logs error and does not raise when Telegram fails" do
    failing_bot = Object.new
    failing_bot.define_singleton_method(:send_message) { |**_kw| raise Faraday::ConnectionFailed, "Connection refused" }

    log_io = StringIO.new
    logger = ActiveSupport::Logger.new(log_io)
    logger.level = Logger::INFO

    Rails.stub(:logger, logger) do
      TelegramBotService.stub(:new, failing_bot) do
        # Must not raise
        DeliverSummaryJob.perform_now(@summary.id)
      end
    end

    assert_includes log_io.string, "[DeliverSummaryJob] Telegram send failed for CallSummary##{@summary.id}"
    assert_includes log_io.string, "Connection refused"
    # delivered_at must NOT be set on failure
    @summary.reload
    assert_nil @summary.delivered_at
  end
end
