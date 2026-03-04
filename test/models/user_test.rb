# frozen_string_literal: true

require "test_helper"

class UserTest < ActiveSupport::TestCase
  def setup
    @user = User.new(telegram_id: 999999, name: "Test User")
  end

  test "valid user" do
    assert @user.valid?
  end

  test "telegram_id is required" do
    @user.telegram_id = nil
    assert_not @user.valid?
    assert_includes @user.errors[:telegram_id], "can't be blank"
  end

  test "telegram_id is unique" do
    @user.save!
    duplicate = User.new(telegram_id: 999999, name: "Another")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:telegram_id], "has already been taken"
  end

  test "name is required" do
    @user.name = nil
    assert_not @user.valid?
    assert_includes @user.errors[:name], "can't be blank"
  end

  test "name cannot be empty string" do
    @user.name = ""
    assert_not @user.valid?
  end

  test "role defaults to member" do
    assert_equal "member", @user.role
  end

  test "role must be member or admin" do
    @user.role = "superuser"
    assert_not @user.valid?
    assert_includes @user.errors[:role], "is not included in the list"
  end

  test "role admin is valid" do
    @user.role = "admin"
    assert @user.valid?
  end

  test "language_code defaults to en" do
    assert_equal "en", @user.language_code
  end

  test "has_many rooms as host" do
    host = users(:host)
    assert_includes host.rooms, rooms(:one)
  end

  test "has_many scheduled_calls" do
    host = users(:host)
    assert_includes host.scheduled_calls, scheduled_calls(:upcoming)
  end

  test "destroying user nullifies host_id on rooms" do
    host = users(:host)
    room = rooms(:one)
    assert_equal host.id, room.host_id

    host.destroy!
    room.reload
    assert_nil room.host_id
  end

  test "destroying user destroys scheduled_calls" do
    host = users(:host)
    sc_count = host.scheduled_calls.count
    assert sc_count > 0

    assert_difference "ScheduledCall.count", -sc_count do
      host.destroy!
    end
  end
end
