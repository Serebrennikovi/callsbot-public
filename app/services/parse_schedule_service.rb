# frozen_string_literal: true

require "openai"
require "json"

class ParseScheduleService
  class Error < StandardError; end

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You are a scheduling assistant. Extract meeting details from user text.
    Current time in Moscow timezone: %{current_time}

    Respond with a JSON object containing:
    - "topic": meeting topic (string)
    - "scheduled_at": ISO 8601 datetime in UTC (string, e.g. "2026-03-15T10:00:00Z")

    If the text mentions "tomorrow", "today", or other relative times, interpret them relative to the current Moscow time shown above.
    Always return UTC datetime in scheduled_at.
  PROMPT

  # Parses free-form schedule text via GPT-4o-mini.
  #
  # @param text [String] user input, e.g. "завтра в 10 стендап"
  # @param context [String, nil] previous exchange context for edits (✏️ Edit flow)
  # @return [Hash] with "topic" (String) and "scheduled_at" (ISO 8601 String)
  # @raise [ParseScheduleService::Error] on OpenAI/network error or invalid JSON
  def parse(text, context: nil)
    current_time = Time.now.in_time_zone("Moscow").strftime("%Y-%m-%d %H:%M %Z")
    system_content = format(SYSTEM_PROMPT, current_time: current_time)

    messages = [ { role: "system", content: system_content } ]
    messages << { role: "user", content: "Previous context: #{context}" } if context
    messages << { role: "user", content: text }

    client = OpenAI::Client.new(
      access_token: ENV.fetch("OPENAI_API_KEY"),
      request_timeout: 5
    )

    response = client.chat(
      parameters: {
        model: "gpt-4o-mini",
        messages: messages,
        response_format: { type: "json_object" },
        temperature: 0.1
      }
    )

    content = response.dig("choices", 0, "message", "content")
    raise Error, "OpenAI error: #{response.dig("error", "message") || response.inspect}" unless content
    result = JSON.parse(content)
    unless result.key?("topic") && result.key?("scheduled_at")
      raise Error, "OpenAI response missing required fields: #{result.inspect}"
    end
    result
  rescue Faraday::Error, JSON::ParserError, TypeError => e
    raise Error, e.message
  end
end
