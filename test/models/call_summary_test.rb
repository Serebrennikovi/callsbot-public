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
  end

  test "summary_text is optional (transcript-only records are valid)" do
    @summary.summary_text = nil
    assert @summary.valid?
  end

  test "room_id is unique at model level" do
    @summary.save!
    duplicate = CallSummary.new(room: rooms(:one), summary_text: "Another summary")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:room_id], "has already been taken"
  end

  test "room_id is unique at database level" do
    @summary.save!
    duplicate = CallSummary.new(room: rooms(:one), summary_text: "Another summary")
    assert_raises(ActiveRecord::RecordNotUnique) do
      duplicate.save(validate: false)
    end
  end

  test "belongs_to room association works" do
    @summary.save!
    assert_equal rooms(:one), @summary.room
  end

  test "room has_one call_summary association works" do
    @summary.save!
    assert_equal @summary, rooms(:one).reload.call_summary
  end

  test "destroying room cascades to call_summary" do
    @summary.save!
    room = rooms(:one)
    room.destroy
    assert_equal 0, CallSummary.where(room_id: room.id).count
  end

  test "transcript_text is optional" do
    @summary.transcript_text = nil
    assert @summary.valid?
  end
end
