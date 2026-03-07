# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class SummariesFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @original_internal_secret = ENV["INTERNAL_SECRET"]
    ENV["INTERNAL_SECRET"] = "test_internal_secret"

    clear_enqueued_jobs
    clear_performed_jobs
  end

  teardown do
    if @original_internal_secret.nil?
      ENV.delete("INTERNAL_SECRET")
    else
      ENV["INTERNAL_SECRET"] = @original_internal_secret
    end

    clear_enqueued_jobs
    clear_performed_jobs
  end

  test "full flow: creates summary, enqueues job, and delivers telegram message" do
    host = User.create!(
      telegram_id: 9_100_001,
      name: "Summary Host"
    )
    room = Room.create!(
      room_name: "summary_flow_room_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "S03 Integration",
      host: host
    )
    summary_text = "Discussed action items and owners."
    transcript_text = "[host]: action items assigned"
    sent_messages = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }

    assert_difference -> { CallSummary.count }, 1 do
      TelegramBotService.stub(:new, mock_bot) do
        assert_performed_with(job: DeliverSummaryJob) do
          perform_enqueued_jobs do
            post api_summaries_path,
                 params: {
                   room_name: room.room_name,
                   summary_text: summary_text,
                   transcript_text: transcript_text
                 },
                 headers: internal_headers,
                 as: :json
          end
        end
      end
    end

    assert_response :created
    summary = CallSummary.find_by!(room_id: room.id)
    json = JSON.parse(response.body)
    assert_equal summary.id, json["id"]
    assert_equal summary_text, summary.summary_text
    assert_equal transcript_text, summary.transcript_text

    assert_equal 1, sent_messages.length
    assert_equal host.telegram_id, sent_messages.first[:chat_id]
    assert_includes sent_messages.first[:text], summary_text
    assert_includes sent_messages.first[:text], "\u{1F4DD} Meeting Summary:"
    assert_includes sent_messages.first[:text], "S03 Integration"
    assert_nil sent_messages.first[:parse_mode], "parse_mode must be nil for plain text summaries"
    assert_not_nil summary.delivered_at, "delivered_at must be set after successful delivery"
  end

  test "duplicate summary is idempotent: one CallSummary and one telegram delivery" do
    host = User.create!(
      telegram_id: 9_100_002,
      name: "Idempotent Host"
    )
    room = Room.create!(
      room_name: "summary_dupe_room_#{SecureRandom.hex(4)}",
      status: "ended",
      host: host
    )
    sent_messages = []
    mock_bot = Object.new
    mock_bot.define_singleton_method(:send_message) { |**kw| sent_messages << kw }

    TelegramBotService.stub(:new, mock_bot) do
      perform_enqueued_jobs do
        post api_summaries_path,
             params: {
               room_name: room.room_name,
               summary_text: "First summary",
               transcript_text: "First transcript"
             },
             headers: internal_headers,
             as: :json
      end
    end
    assert_response :created

    clear_enqueued_jobs
    clear_performed_jobs

    assert_no_difference -> { CallSummary.count } do
      assert_no_enqueued_jobs do
        post api_summaries_path,
             params: {
               room_name: room.room_name,
               summary_text: "Second summary",
               transcript_text: "Second transcript"
             },
             headers: internal_headers,
             as: :json
      end
    end

    assert_response :ok
    assert_equal 1, CallSummary.where(room_id: room.id).count
    assert_equal 1, sent_messages.length
    assert_equal "First summary", room.reload.call_summary.summary_text
    assert_equal "First transcript", room.reload.call_summary.transcript_text
  end

  test "transcript-only flow: saves record but skips telegram delivery" do
    host = User.create!(
      telegram_id: 9_100_003,
      name: "Transcript Host"
    )
    room = Room.create!(
      room_name: "summary_transcript_only_#{SecureRandom.hex(4)}",
      status: "ended",
      topic: "Transcript Only Meeting",
      host: host
    )
    assert_difference -> { CallSummary.count }, 1 do
      perform_enqueued_jobs do
        post api_summaries_path,
             params: {
               room_name: room.room_name,
               transcript_text: "[host]: important discussion content"
             },
             headers: internal_headers,
             as: :json
      end
    end

    assert_response :created
    summary = CallSummary.find_by!(room_id: room.id)
    assert_nil summary.summary_text
    assert_equal "[host]: important discussion content", summary.transcript_text
    assert_nil summary.delivered_at, "delivered_at must stay nil for transcript-only records"
  end

  test "invalid secret returns 401 and does not create records" do
    room = Room.create!(
      room_name: "summary_secret_room_#{SecureRandom.hex(4)}",
      status: "active"
    )

    assert_no_difference -> { CallSummary.count } do
      assert_no_enqueued_jobs do
        post api_summaries_path,
             params: {
               room_name: room.room_name,
               summary_text: "Summary",
               transcript_text: "Transcript"
             },
             headers: { "X-Internal-Secret" => "wrong_secret" },
             as: :json
      end
    end

    assert_response :unauthorized
    assert_equal "Unauthorized", JSON.parse(response.body)["error"]
  end

  test "room not found returns 404" do
    assert_no_difference -> { CallSummary.count } do
      assert_no_enqueued_jobs do
        post api_summaries_path,
             params: {
               room_name: "missing_room",
               summary_text: "Summary",
               transcript_text: "Transcript"
             },
             headers: internal_headers,
             as: :json
      end
    end

    assert_response :not_found
    assert_equal "Room not found", JSON.parse(response.body)["error"]
  end

  private

  def internal_headers
    { "X-Internal-Secret" => "test_internal_secret" }
  end
end
