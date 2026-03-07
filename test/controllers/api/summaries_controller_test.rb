# frozen_string_literal: true

require "test_helper"

class Api::SummariesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @original_internal_secret = ENV["INTERNAL_SECRET"]
    ENV["INTERNAL_SECRET"] = "test_internal_secret"

    @room = Room.create!(room_name: "room_summary_#{SecureRandom.hex(4)}", status: "active")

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

  test "create returns 201 and enqueues DeliverSummaryJob for new summary" do
    payload = {
      room_name: @room.room_name,
      summary_text: "Discussed sprint goals and assigned owners.",
      transcript_text: "[host] let's review priorities"
    }

    assert_difference -> { CallSummary.count }, 1 do
      assert_enqueued_with(job: DeliverSummaryJob) do
        post api_summaries_path,
             params: payload,
             headers: { "X-Internal-Secret" => "test_internal_secret" },
             as: :json
      end
    end

    assert_response :created
    assert_equal "application/json", response.media_type

    summary = CallSummary.find_by!(room_id: @room.id)
    assert_equal payload[:summary_text], summary.summary_text
    assert_equal payload[:transcript_text], summary.transcript_text
  end

  test "create returns 200 for duplicate summary and does not enqueue job again" do
    payload = {
      room_name: @room.room_name,
      summary_text: "Initial summary",
      transcript_text: "Initial transcript"
    }

    post api_summaries_path,
         params: payload,
         headers: { "X-Internal-Secret" => "test_internal_secret" },
         as: :json

    assert_response :created
    initial_summary = CallSummary.find_by!(room_id: @room.id)

    clear_enqueued_jobs

    assert_no_difference -> { CallSummary.count } do
      assert_no_enqueued_jobs do
        post api_summaries_path,
             params: payload.merge(summary_text: "Retry summary", transcript_text: "Retry transcript"),
             headers: { "X-Internal-Secret" => "test_internal_secret" },
             as: :json
      end
    end

    assert_response :ok
    assert_equal initial_summary.id, CallSummary.find_by!(room_id: @room.id).id
    assert_equal "Initial summary", initial_summary.reload.summary_text
    assert_equal "Initial transcript", initial_summary.transcript_text
  end

  test "create handles record_not_unique race by returning existing summary" do
    existing_summary = CallSummary.create!(
      room: @room,
      summary_text: "Initial summary",
      transcript_text: "Initial transcript"
    )
    race_stub = lambda do |**_kwargs, &_block|
      raise ActiveRecord::RecordNotUnique, "duplicate key value violates unique constraint"
    end

    assert_no_difference -> { CallSummary.count } do
      assert_no_enqueued_jobs do
        CallSummary.stub(:find_or_create_by!, race_stub) do
          post api_summaries_path,
               params: {
                 room_name: @room.room_name,
                 summary_text: "Retry summary",
                 transcript_text: "Retry transcript"
               },
               headers: { "X-Internal-Secret" => "test_internal_secret" },
               as: :json
        end
      end
    end

    assert_response :ok
    assert_equal existing_summary.id, JSON.parse(response.body)["id"]
    assert_equal existing_summary.id, CallSummary.find_by!(room_id: @room.id).id
  end

  test "create returns 401 with invalid internal secret" do
    post api_summaries_path,
         params: {
           room_name: @room.room_name,
           summary_text: "Summary",
           transcript_text: "Transcript"
         },
         headers: { "X-Internal-Secret" => "wrong_secret" },
         as: :json

    assert_response :unauthorized
    assert_equal "Unauthorized", JSON.parse(response.body)["error"]
    assert_equal 0, CallSummary.where(room_id: @room.id).count
  end

  test "create returns 201 for transcript-only post (no summary_text)" do
    payload = {
      room_name: @room.room_name,
      transcript_text: "[host] let's review priorities"
    }

    assert_difference -> { CallSummary.count }, 1 do
      assert_enqueued_with(job: DeliverSummaryJob) do
        post api_summaries_path,
             params: payload,
             headers: { "X-Internal-Secret" => "test_internal_secret" },
             as: :json
      end
    end

    assert_response :created
    summary = CallSummary.find_by!(room_id: @room.id)
    assert_nil summary.summary_text
    assert_equal payload[:transcript_text], summary.transcript_text
  end

  test "create returns 404 when room is not found" do
    post api_summaries_path,
         params: {
           room_name: "missing_room",
           summary_text: "Summary",
           transcript_text: "Transcript"
         },
         headers: { "X-Internal-Secret" => "test_internal_secret" },
         as: :json

    assert_response :not_found
    assert_equal "Room not found", JSON.parse(response.body)["error"]
  end
end
