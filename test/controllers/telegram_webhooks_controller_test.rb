# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class TelegramWebhooksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_secret = ENV["TELEGRAM_WEBHOOK_SECRET"]
    ENV["TELEGRAM_WEBHOOK_SECRET"] = "test_webhook_secret_abc123"
  end

  teardown do
    if @original_secret.nil?
      ENV.delete("TELEGRAM_WEBHOOK_SECRET")
    else
      ENV["TELEGRAM_WEBHOOK_SECRET"] = @original_secret
    end
  end

  # --- Authentication ---

  test "returns 401 when X-Telegram-Bot-Api-Secret-Token header is missing" do
    post "/telegram/webhook",
      params: { update_id: 1, message: { chat: { id: 1 }, text: "hi" } }.to_json,
      headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized
  end

  test "returns 401 when X-Telegram-Bot-Api-Secret-Token header is wrong" do
    post "/telegram/webhook",
      params: { update_id: 1, message: { chat: { id: 1 }, text: "hi" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
        "X-Telegram-Bot-Api-Secret-Token" => "wrong_secret"
      }
    assert_response :unauthorized
  end

  test "returns 401 when TELEGRAM_WEBHOOK_SECRET is not configured" do
    ENV.delete("TELEGRAM_WEBHOOK_SECRET")
    post "/telegram/webhook",
      params: { update_id: 1, message: { chat: { id: 1 }, text: "hi" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
        "X-Telegram-Bot-Api-Secret-Token" => "any_token"
      }
    assert_response :unauthorized
  end

  # --- Happy path ---

  test "returns 200 OK for valid secret and message update" do
    REDIS.stub :set, true do
      post "/telegram/webhook",
        params: { update_id: 100, message: { chat: { id: 1 }, text: "hello" } }.to_json,
        headers: valid_headers
      assert_response :ok
    end
  end

  test "returns 200 OK for valid secret and callback_query update" do
    REDIS.stub :set, true do
      post "/telegram/webhook",
        params: { update_id: 101, callback_query: { id: "cbq_1", data: "toggle_ai" } }.to_json,
        headers: valid_headers
      assert_response :ok
    end
  end

  # --- Idempotency ---

  test "returns 200 OK and skips processing on duplicate update_id" do
    handler_called = false
    mock_handler = Object.new
    mock_handler.define_singleton_method(:handle) { |_| handler_called = true }
    mock_handler.define_singleton_method(:handle_callback) { |_| }

    # nil return from REDIS.set means key already existed (nx: true returned nil)
    REDIS.stub :set, nil do
      TelegramCommandHandler.stub :new, mock_handler do
        post "/telegram/webhook",
          params: { update_id: 999, message: { chat: { id: 1 }, text: "dup" } }.to_json,
          headers: valid_headers
      end
    end

    assert_response :ok
    assert_not handler_called, "Handler should not be called for duplicate update_id"
  end

  # --- Error resilience ---

  test "returns 200 even when handler raises an exception" do
    mock_handler = Object.new
    mock_handler.define_singleton_method(:handle) { |_| raise "unexpected error" }
    mock_handler.define_singleton_method(:handle_callback) { |_| }

    REDIS.stub :set, true do
      TelegramCommandHandler.stub :new, mock_handler do
        post "/telegram/webhook",
          params: { update_id: 200, message: { chat: { id: 1 }, text: "crash" } }.to_json,
          headers: valid_headers
      end
    end

    assert_response :ok
  end

  private

  def valid_headers
    {
      "Content-Type" => "application/json",
      "X-Telegram-Bot-Api-Secret-Token" => "test_webhook_secret_abc123"
    }
  end
end
