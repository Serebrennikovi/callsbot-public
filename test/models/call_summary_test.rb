# frozen_string_literal: true

require "test_helper"

class CallSummaryTest < ActiveSupport::TestCase
  def setup
    @summary = CallSummary.new(
      room: rooms(:one),
      summary_text: "Discussed roadmap and next sprint priorities.",
      transcript_text: "[host] let's align on sprint scope"
    )
  end

  test "valid call summary" do
    assert @summary.valid?
  end

  test "room is required" do
    @summary.room = nil
    assert_not @summary.valid?
    assert_includes @summary.errors[:room], "must exist"
  end

  test "room_id is required" do
    @summary.room_id = nil
    assert_not @summary.valid?
    assert_includes @summary.errors[:room], "must exist"
    assert_includes @summary.errors[:room_id], "can't be blank"
  end

  test "summary_text is required" do
    @summary.summary_text = nil
    assert_not @summary.valid?
    assert_includes @summary.errors[:summary_text], "can't be blank"
  end

  test "summary_text cannot be empty string" do
    @summary.summary_text = ""
    assert_not @summary.valid?
    assert_includes @summary.errors[:summary_text], "can't be blank"
  end

  test "room_id is unique" do
    @summary.save!
    duplicate = CallSummary.new(room: rooms(:one), summary_text: "Another summary")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:room_id], "has already been taken"
  end

  test "belongs_to room association works" do
    @summary.save!
    assert_equal rooms(:one), @summary.room
  end

  test "room has_one call_summary association works" do
    @summary.save!
    assert_equal @summary, rooms(:one).reload.call_summary
  end
end
