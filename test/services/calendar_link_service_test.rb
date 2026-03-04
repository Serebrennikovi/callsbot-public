# frozen_string_literal: true

require "test_helper"
require "cgi"

class CalendarLinkServiceTest < ActiveSupport::TestCase
  test "returns URL with correct base" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Standup", start_time: start_time)

    assert_match %r{\Ahttps://calendar\.google\.com/calendar/render\?}, url
  end

  test "URL contains required params" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Standup", start_time: start_time)

    assert_includes url, "action=TEMPLATE"
    assert_includes url, "text=Standup"
    assert_includes url, "dates="
  end

  test "dates use UTC format YYYYMMDDTHHMMSSz" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Meeting", start_time: start_time)

    assert_includes url, "20260315T100000Z"
  end

  test "end time is start_time plus duration_minutes" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Call", start_time: start_time, duration_minutes: 30)

    assert_includes url, "20260315T103000Z"
  end

  test "default duration is 60 minutes" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Meeting", start_time: start_time)

    assert_includes url, "20260315T110000Z"
  end

  test "includes join_url in details when provided" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    join_url = "https://example.com/rooms/abc123"
    url = CalendarLinkService.google_calendar_url(topic: "Meeting", start_time: start_time, join_url: join_url)

    decoded = CGI.unescape(url)
    assert_includes decoded, "Join the call: #{join_url}"
  end

  test "details is empty without join_url" do
    start_time = Time.utc(2026, 3, 15, 10, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Meeting", start_time: start_time)

    assert_match(/details=$/, url)
  end

  test "non-UTC start_time is converted to UTC" do
    # Moscow is UTC+3, so 13:00 MSK = 10:00 UTC
    moscow_time = ActiveSupport::TimeZone["Moscow"].local(2026, 3, 15, 13, 0, 0)
    url = CalendarLinkService.google_calendar_url(topic: "Meeting", start_time: moscow_time)

    assert_includes url, "20260315T100000Z"
  end
end
