# frozen_string_literal: true

# Periodic job to synchronize LiveKit room state with DB
# Runs every 5 minutes via sidekiq-cron
#
# Rooms deleted on LiveKit (via empty_timeout) are marked as ended in DB.
# Only processes rooms older than 10 minutes to avoid checking freshly created rooms.
#
# In S02, this job will also exclude scheduled rooms with future calls (LEFT JOIN scheduled_calls).
class RoomCleanupJob < ApplicationJob
  queue_as :default

  # Only process rooms older than this threshold
  # Slightly longer than LiveKit empty_timeout (300s) to avoid race conditions
  STALE_THRESHOLD = 10.minutes

  # Lock timeout — if previous job runs longer than this, allow new job to start
  LOCK_TIMEOUT = 5.minutes

  # Redis key for distributed lock
  LOCK_KEY = "room_cleanup_job:lock"

  def perform
    # Prevent concurrent job runs using Redis-based distributed lock
    # If another job is running, skip this execution (cron will retry in 5 minutes)
    return unless acquire_lock

    begin
      perform_cleanup
    ensure
      release_lock
    end
  end

  private

  def perform_cleanup
    # Exclude rooms with future scheduled calls (S02 feature)
    # These rooms should remain active until their scheduled time
    stale_rooms = Room.active
                      .where("rooms.created_at < ?", STALE_THRESHOLD.ago)
                      .left_joins(:scheduled_calls)
                      .where("scheduled_calls.id IS NULL OR scheduled_calls.scheduled_at <= ?", Time.current)
                      .distinct

    return if stale_rooms.none?

    # Get all active room names from LiveKit
    # Returns nil if LiveKit is unreachable — we abort to prevent false positives
    livekit_room_names = fetch_livekit_room_names
    return if livekit_room_names.nil?

    stale_rooms.find_each do |room|
      unless livekit_room_names.include?(room.room_name)
        room.end!
        Rails.logger.info("[RoomCleanupJob] Marked room #{room.room_name} as ended (not found on LiveKit)")
      end
    end
  end

  def fetch_livekit_room_names
    livekit_rooms = LivekitService.instance.list_rooms
    Set.new(livekit_rooms.map(&:name))
  rescue LivekitService::Error => e
    Rails.logger.error("[RoomCleanupJob] Failed to fetch LiveKit rooms: #{e.message}")
    # Return nil to signal failure — caller will abort processing
    # This prevents false positives during LiveKit outages
    nil
  rescue StandardError => e
    # Catch unexpected errors (SSL errors, socket errors, etc.) that don't inherit from Faraday::Error
    # Log gracefully and abort to prevent false positives
    Rails.logger.error("[RoomCleanupJob] Unexpected error fetching LiveKit rooms: #{e.class} - #{e.message}")
    nil
  end

  # Acquires a distributed lock using Redis SET NX EX
  # Returns true if lock acquired, false if another job is running
  # In test environment, always returns true (no Redis needed)
  def acquire_lock
    return true if Rails.env.test?

    # Use ConnectionPool#with for automatic connection management and timeout
    result = Sidekiq.redis_pool.with do |redis|
      # SET key value NX EX timeout — atomic set-if-not-exists with expiration
      redis.call("SET", LOCK_KEY, Process.pid.to_s, "NX", "EX", LOCK_TIMEOUT.to_i)
    end
    result == "OK"
  end

  def release_lock
    return if Rails.env.test?

    # Use Lua script to atomically check ownership and delete
    # This prevents deleting another job's lock if current job hung past LOCK_TIMEOUT
    Sidekiq.redis_pool.with do |redis|
      redis.call("EVAL", <<~LUA.strip, 1, LOCK_KEY, Process.pid.to_s)
        if redis.call("GET", KEYS[1]) == ARGV[1] then
          return redis.call("DEL", KEYS[1])
        else
          return 0
        end
      LUA
    end
  end
end
