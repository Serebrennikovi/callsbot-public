# frozen_string_literal: true

require "connection_pool"

# Connection pool timeout: 5s to get connection from pool
# Redis timeouts: 3s connect, 3s read, 3s write
# These prevent health checks from hanging indefinitely on network issues
#
# Database separation:
# - DB 0: Sidekiq job queues (REDIS_POOL, used by Sidekiq)
# - DB 1: Rack::Attack throttle counters (see rack_attack.rb)
# - DB 2: Rails.cache (see production.rb)
# This prevents INCR operations from Rack::Attack (on every request) from
# interfering with Sidekiq queue operations in high-load scenarios
REDIS_POOL = ConnectionPool.new(size: 5, timeout: 5) do
  Redis.new(
    url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"),
    connect_timeout: 3,
    read_timeout: 3,
    write_timeout: 3
  )
end

# Wrapper for transparent Redis access (used by TelegramCommandHandler, etc.)
# Allows calling REDIS.get, REDIS.setex, REDIS.del directly without .with block
REDIS = ConnectionPool::Wrapper.new(size: 5, timeout: 3) do
  Redis.new(
    url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"),
    connect_timeout: 3,
    read_timeout: 3,
    write_timeout: 3
  )
end

# Helper module for Redis connection pool access
module RedisHelper
  module_function

  def with_redis(&block)
    REDIS_POOL.with(&block)
  end
end
