# frozen_string_literal: true

require "connection_pool"

REDIS_POOL = ConnectionPool.new(size: 5, timeout: 5) do
  Redis.new(url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"))
end

# Helper module for Redis connection pool access
module RedisHelper
  module_function

  def with_redis(&block)
    REDIS_POOL.with(&block)
  end
end
