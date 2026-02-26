# frozen_string_literal: true

# Health check endpoint for monitoring PostgreSQL, Redis, and LiveKit connectivity
# Returns 200 if all services are OK, 503 if any service is unavailable
#
# Design decisions:
# - Sequential checks: simpler, avoids thread pool exhaustion under load
# - Connection reuse: LivekitService.instance to avoid creating new HTTP connections
# - Specific exceptions: avoid masking bugs with broad StandardError rescue
# - Response caching: 5s Redis cache to prevent DDoS amplification
# - Non-blocking singleflight: try_lock prevents thread pool exhaustion
# - Connect timeout: use connection-level timeouts instead of Ruby Timeout
#   (Ruby Timeout can't interrupt C-level blocking I/O, but Faraday has its own)
#
# Worst-case latency (all services hanging):
# - Redis cache check: pool timeout (5s)
# - PostgreSQL check: checkout_timeout (5s) + statement_timeout (5s)
# - Redis health check: pool timeout (5s)
# - LiveKit check: Faraday open_timeout (3s) + read_timeout (5s)
# - Redis cache write: pool timeout (5s)
# Total: ~28s worst case. Keep below load balancer timeout (typically 30s).
#
# Endpoint comparison:
# - GET /health: Full health check (PostgreSQL, Redis, LiveKit). Use for application monitoring.
# - GET /up: Rails built-in, only checks if app boots. Use for basic liveness probe.
# For load balancer readiness probes, use /health to ensure all dependencies are available.
class HealthController < ApplicationController
  # Allow ALL browsers/clients (curl, wget, Prometheus, K8s probes, load balancers)
  # Overrides ApplicationController's allow_browser versions: :modern
  allow_browser versions: :all

  # Cache health check results to prevent DDoS amplification
  CACHE_TTL = 5.seconds

  # Non-blocking singleflight: uses try_lock instead of synchronize.
  # When one thread holds the lock performing health checks, other threads
  # immediately return cached results or stale data instead of blocking.
  # This prevents thread pool exhaustion under concurrent /health requests.
  #
  # Thread safety: All reads/writes to @inflight_result and @inflight_time MUST
  # be done inside the mutex to prevent race conditions. This is critical for
  # non-GIL Ruby implementations (JRuby, TruffleRuby).
  @singleflight_mutex = Mutex.new
  @inflight_result = nil
  @inflight_time = nil
  @cache_corrupted = false

  class << self
    attr_accessor :singleflight_mutex, :inflight_result, :inflight_time, :cache_corrupted

    # Reset singleflight state (for testing)
    def reset_singleflight!
      singleflight_mutex.synchronize do
        @inflight_result = nil
        @inflight_time = nil
        @cache_corrupted = false
      end
    end
  end

  def show
    result = fetch_cached_health_status
    status_code = result[:status] == "ok" ? :ok : :service_unavailable
    render json: result, status: status_code
  end

  private

  def fetch_cached_health_status
    cache_key = "health_check_result"

    # Try to get from Redis cache first (if Redis is available)
    begin
      cached = RedisHelper.with_redis { |redis| redis.get(cache_key) }
      if cached
        parsed = JSON.parse(cached, symbolize_names: true)
        # Clear corruption flag on successful parse
        self.class.cache_corrupted = false
        return parsed
      end
    rescue JSON::ParserError
      # Corrupted cache detected - delete it and proceed
      handle_corrupted_cache(cache_key)
    rescue Redis::BaseError, ConnectionPool::TimeoutError
      # Redis unavailable, proceed without cache
    end

    # Non-blocking singleflight: prevent cache stampede without blocking threads
    fetch_with_singleflight(cache_key)
  end

  def handle_corrupted_cache(cache_key)
    # Mark cache as corrupted for logging/monitoring
    self.class.cache_corrupted = true

    # Try to delete corrupted cache entry
    begin
      RedisHelper.with_redis { |redis| redis.del(cache_key) }
      Rails.logger.warn("HealthController: Deleted corrupted cache entry")
    rescue Redis::BaseError, ConnectionPool::TimeoutError
      # Redis unavailable, can't delete
    end
  end

  def fetch_with_singleflight(cache_key)
    mutex = self.class.singleflight_mutex

    # Non-blocking lock: try_lock returns immediately with true/false
    # If we can't get the lock, another thread is doing health checks
    if mutex.try_lock
      begin
        # Check if we have a recent in-memory result (inside lock for thread safety)
        cached_result = read_cached_inflight_result_locked
        return cached_result if cached_result

        # Perform actual health checks (inside lock)
        result = perform_health_checks

        # Store in memory for singleflight (atomic write via mutex)
        self.class.inflight_result = result
        self.class.inflight_time = Time.current

        # Cache result in Redis (if available)
        write_redis_cache(cache_key, result)

        result
      ensure
        mutex.unlock
      end
    else
      # Lock held by another thread - wait briefly for result instead of performing parallel checks
      # This prevents cold start stampede where all threads hit external services simultaneously
      wait_for_result_or_timeout
    end
  end

  # Wait for the lock holder to complete health checks, with timeout
  # This prevents cold start stampede while avoiding indefinite blocking
  def wait_for_result_or_timeout
    mutex = self.class.singleflight_mutex
    wait_deadline = Time.current + 1.second # Max 1 second wait
    poll_interval = 0.05 # 50ms polling

    loop do
      # Try to get lock
      if mutex.try_lock
        begin
          # We got the lock - check for cached result or perform checks
          cached_result = read_cached_inflight_result_locked
          return cached_result if cached_result

          # No cache, we're now responsible for health checks
          result = perform_health_checks
          self.class.inflight_result = result
          self.class.inflight_time = Time.current
          return result
        ensure
          mutex.unlock
        end
      end

      # Check for stale/fresh result (inside brief lock acquisition)
      if mutex.try_lock
        begin
          result = self.class.inflight_result
          return result if result
        ensure
          mutex.unlock
        end
      end

      # Timeout reached - perform health checks without caching to avoid blocking forever
      if Time.current >= wait_deadline
        return perform_health_checks
      end

      sleep(poll_interval)
    end
  end

  # Thread-safe read of cached inflight result
  # MUST be called with mutex already held
  def read_cached_inflight_result_locked
    result = self.class.inflight_result
    time = self.class.inflight_time

    return nil unless result && time

    # Check if cache is still valid
    (Time.current - time) < CACHE_TTL ? result : nil
  end

  def write_redis_cache(cache_key, result)
    RedisHelper.with_redis do |redis|
      redis.setex(cache_key, CACHE_TTL.to_i, result.to_json)
    end
  rescue Redis::BaseError, ConnectionPool::TimeoutError => e
    # Redis write failed - log warning for monitoring
    # This means every request will do full health checks until Redis recovers
    Rails.logger.warn("HealthController: Redis cache write failed: #{e.class}")
  end

  def perform_health_checks
    checks = {
      postgres: check_postgres,
      redis: check_redis,
      livekit: check_livekit
    }

    all_ok = checks.values.all? { |v| v == "ok" }
    { status: all_ok ? "ok" : "error" }.merge(checks)
  end

  def check_postgres
    # Use connection pool with verify to ensure connection is healthy
    # Connection pool has its own timeout (checkout_timeout in database.yml)
    ActiveRecord::Base.connection_pool.with_connection do |conn|
      conn.verify!
      conn.execute("SELECT 1")
    end
    "ok"
  rescue PG::Error, ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished,
         ActiveRecord::ConnectionTimeoutError
    "error"
  end

  def check_redis
    # Redis gem has its own connect_timeout and read_timeout
    RedisHelper.with_redis { |redis| redis.ping }
    "ok"
  rescue Redis::BaseError, ConnectionPool::TimeoutError
    "error"
  end

  def check_livekit
    # Faraday has its own open_timeout and read_timeout configured in LivekitService
    # Note: LivekitService.with_timeout wraps calls in Timeout.timeout as a fallback,
    # but Faraday's connection-level timeouts are the primary protection mechanism.
    LivekitService.instance.list_rooms
    "ok"
  rescue LivekitService::Error, Faraday::Error
    # Faraday::TimeoutError is a subclass of Faraday::Error, no need to list separately
    "error"
  end
end
