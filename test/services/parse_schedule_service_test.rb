# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class ParseScheduleServiceTest < ActiveSupport::TestCase
  setup do
    @service = ParseScheduleService.new
    ENV["OPENAI_API_KEY"] = "test_openai_key"
  end

  teardown do
    ENV.delete("OPENAI_API_KEY")
  end

  test "returns hash with topic and scheduled_at on success" do
    mock_response = {
      "choices" => [
        {
          "message" => {
            "content" => '{"topic":"Standup","scheduled_at":"2026-03-15T07:00:00Z"}'
          }
        }
      ]
    }

    stub_openai_client(mock_response) do
      result = @service.parse("завтра в 10 стендап")

      assert_equal "Standup", result["topic"]
      assert_equal "2026-03-15T07:00:00Z", result["scheduled_at"]
    end
  end

  test "raises Error on Faraday::Error" do
    mock_client = Object.new
    mock_client.define_singleton_method(:chat) { |_| raise Faraday::TimeoutError, "timeout" }

    OpenAI::Client.stub(:new, mock_client) do
      assert_raises(ParseScheduleService::Error) do
        @service.parse("завтра в 10 стендап")
      end
    end
  end

  test "raises Error on invalid JSON response" do
    mock_response = {
      "choices" => [
        {
          "message" => { "content" => "not valid json {{" }
        }
      ]
    }

    stub_openai_client(mock_response) do
      assert_raises(ParseScheduleService::Error) do
        @service.parse("завтра в 10 стендап")
      end
    end
  end

  test "includes context message when context is provided" do
    captured_messages = nil
    mock_response = {
      "choices" => [
        { "message" => { "content" => '{"topic":"Call","scheduled_at":"2026-03-15T10:00:00Z"}' } }
      ]
    }

    mock_client = Object.new
    mock_client.define_singleton_method(:chat) do |params|
      captured_messages = params[:parameters][:messages]
      mock_response
    end

    OpenAI::Client.stub(:new, mock_client) do
      @service.parse("изменить на 11", context: "стендап завтра в 10")
    end

    context_msg = captured_messages.find { |m| m[:content].include?("Previous context:") }
    assert_not_nil context_msg
    assert_includes context_msg[:content], "стендап завтра в 10"
  end

  test "does not include context message when context is nil" do
    captured_messages = nil
    mock_response = {
      "choices" => [
        { "message" => { "content" => '{"topic":"Call","scheduled_at":"2026-03-15T10:00:00Z"}' } }
      ]
    }

    mock_client = Object.new
    mock_client.define_singleton_method(:chat) do |params|
      captured_messages = params[:parameters][:messages]
      mock_response
    end

    OpenAI::Client.stub(:new, mock_client) do
      @service.parse("стендап завтра в 10")
    end

    context_msg = captured_messages.find { |m| m[:content].to_s.include?("Previous context:") }
    assert_nil context_msg
  end

  test "uses gpt-4o-mini model" do
    captured_params = nil
    mock_response = {
      "choices" => [
        { "message" => { "content" => '{"topic":"Call","scheduled_at":"2026-03-15T10:00:00Z"}' } }
      ]
    }

    mock_client = Object.new
    mock_client.define_singleton_method(:chat) do |params|
      captured_params = params
      mock_response
    end

    OpenAI::Client.stub(:new, mock_client) do
      @service.parse("стендап")
    end

    assert_equal "gpt-4o-mini", captured_params[:parameters][:model]
    assert_equal 0.1, captured_params[:parameters][:temperature]
    assert_equal({ type: "json_object" }, captured_params[:parameters][:response_format])
  end

  test "system prompt includes Moscow current time" do
    captured_messages = nil
    mock_response = {
      "choices" => [
        { "message" => { "content" => '{"topic":"Call","scheduled_at":"2026-03-15T10:00:00Z"}' } }
      ]
    }

    mock_client = Object.new
    mock_client.define_singleton_method(:chat) do |params|
      captured_messages = params[:parameters][:messages]
      mock_response
    end

    Timecop.freeze(Time.utc(2026, 3, 4, 10, 0, 0)) do
      OpenAI::Client.stub(:new, mock_client) do
        @service.parse("стендап")
      end
    end

    system_msg = captured_messages.find { |m| m[:role] == "system" }
    assert_not_nil system_msg
    assert_includes system_msg[:content], "Moscow"
    assert_includes system_msg[:content], "2026-03-04"
  end

  private

  def stub_openai_client(response, &block)
    mock_client = Object.new
    mock_client.define_singleton_method(:chat) { |_| response }
    OpenAI::Client.stub(:new, mock_client, &block)
  end
end
