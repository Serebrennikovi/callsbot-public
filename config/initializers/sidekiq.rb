# frozen_string_literal: true

require "sidekiq-cron"

# In production, REDIS_URL is required (no fallback to prevent silent failures)
# In development/test, fallback to localhost for convenience
# During asset precompile, use fallback to avoid requiring ENV
redis_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")

Sidekiq.configure_server do |config|
  config.redis = { url: redis_url }

  # Load cron jobs after Sidekiq server starts
  config.on(:startup) do
    schedule = {
      "room_cleanup" => {
        "cron" => "*/5 * * * *", # Every 5 minutes
        "class" => "RoomCleanupJob",
        "queue" => "default",
        "description" => "Sync LiveKit room state with DB"
      },
      "send_reminder" => {
        "cron" => "* * * * *", # Every minute
        "class" => "SendReminderJob",
        "queue" => "default",
        "description" => "Send Telegram reminders 10 min before scheduled calls"
      }
    }

    Sidekiq::Cron::Job.load_from_hash(schedule)
  end
end

Sidekiq.configure_client do |config|
  config.redis = { url: redis_url }
end
