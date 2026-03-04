# frozen_string_literal: true

require "net/http"
require "json"

namespace :telegram do
  desc "Register webhook URL with Telegram (requires TELEGRAM_BOT_TOKEN, TELEGRAM_WEBHOOK_SECRET, APP_BASE_URL)"
  task set_webhook: :environment do
    token = ENV.fetch("TELEGRAM_BOT_TOKEN") { abort "TELEGRAM_BOT_TOKEN not set" }
    secret = ENV.fetch("TELEGRAM_WEBHOOK_SECRET") { abort "TELEGRAM_WEBHOOK_SECRET not set" }
    base_url = ENV.fetch("APP_BASE_URL") { abort "APP_BASE_URL not set" }

    webhook_url = "#{base_url}/telegram/webhook"

    uri = URI("https://api.telegram.org/bot#{token}/setWebhook")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true

    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
    request.body = { url: webhook_url, secret_token: secret }.to_json

    response = http.request(request)
    result = JSON.parse(response.body)

    if result["ok"]
      puts "Webhook registered: #{webhook_url}"
    else
      abort "Failed to set webhook: #{result['description']}"
    end
  end
end
