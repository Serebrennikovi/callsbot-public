# frozen_string_literal: true

require "cgi"

class CalendarLinkService
  BASE_URL = "https://calendar.google.com/calendar/render"

  # Generates a Google Calendar event deeplink URL.
  #
  # @param topic [String] event title
  # @param start_time [Time] event start time (any timezone, converted to UTC)
  # @param duration_minutes [Integer] event duration in minutes (default: 60)
  # @param join_url [String, nil] video call join URL to include in details
  # @return [String] Google Calendar deeplink URL
  def self.google_calendar_url(topic:, start_time:, duration_minutes: 60, join_url: nil)
    end_time = start_time + (duration_minutes * 60)

    params = [
      [ "action", "TEMPLATE" ],
      [ "text", topic ],
      [ "dates", "#{format_datetime(start_time)}/#{format_datetime(end_time)}" ],
      [ "details", join_url ? "Join the call: #{join_url}" : "" ]
    ]

    query = params.map { |k, v| "#{CGI.escape(k.to_s)}=#{CGI.escape(v.to_s).gsub('+', '%20')}" }.join("&")
    "#{BASE_URL}?#{query}"
  end

  class << self
    private

    def format_datetime(time)
      time.utc.strftime("%Y%m%dT%H%M%SZ")
    end
  end
end
