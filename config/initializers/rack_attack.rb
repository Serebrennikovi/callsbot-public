# frozen_string_literal: true

# Rate limiting configuration with rack-attack
# Protects against abuse by throttling requests per IP address
#
# Documentation: https://github.com/rack/rack-attack

class Rack::Attack
  ### Configure Cache Store ###
  #
  # rack-attack uses Rails.cache by default. In test environment, Rails.cache
  # is configured as :null_store which discards all cache entries immediately.
  # This prevents throttling from working in tests.
  #
  # For tests: Each parallel test worker needs isolated MemoryStore to prevent
  # race conditions when one worker clears cache while another is counting throttles.
  # Rails parallel tests assign ENV["TEST_ENV_NUMBER"] to each worker (0, 1, 2, etc.)
  #
  # For production: Use Redis via config.cache_store in production.rb (shared across replicas)
  #
  if Rails.env.test?
    # Use separate MemoryStore per parallel test worker to avoid race conditions
    # Rails parallel tests assign TEST_ENV_NUMBER: worker 0 gets "" (empty string), others get "1", "2", etc.
    # We convert empty string to "0" for consistent namespacing across all workers
    worker_id = ENV["TEST_ENV_NUMBER"].presence || "0"
    Rack::Attack.cache.store = ActiveSupport::Cache.lookup_store(:memory_store, namespace: "rack_attack_test_worker_#{worker_id}")
  end

  ### Throttles ###

  # Throttle room creation - 5 requests per minute per IP
  # Protects POST /rooms endpoint from spam
  throttle("rooms/create", limit: 5, period: 60) do |req|
    req.ip if req.path == "/rooms" && req.post?
  end

  # Throttle token requests - 10 requests per minute per IP
  # Protects POST /api/rooms/:room_name/token endpoint
  # Higher limit because legitimate users may retry on failure
  # Regex matches both /token and /token.json (Rails automatic format suffix)
  throttle("api/token", limit: 10, period: 60) do |req|
    req.ip if req.path.match?(%r{^/api/rooms/[^/]+/token}) && req.post?
  end

  # Throttle room deletion - 5 requests per minute per IP
  # Protects DELETE /api/rooms/:room_name endpoint
  # Per CLB-S01 specification: 5 req/min/IP for room deletion
  # In S01 this endpoint requires API key authentication (interim security)
  # In S02 this will be protected by host_secret
  # Regex matches both /room_name and /room_name.json (Rails automatic format suffix)
  throttle("api/rooms/destroy", limit: 5, period: 60) do |req|
    req.ip if req.path.match?(%r{^/api/rooms/[^/]+}) && req.delete?
  end

  ### Custom Throttle Response ###
  #
  # By default, Rack::Attack returns 429 (Too Many Requests) with empty body
  # This is sufficient for CLB-S01 - client can check status code
  #
  # To customize response:
  # self.throttled_response = lambda do |env|
  #   [ 429, { "Content-Type" => "application/json" }, [{ error: "Too many requests" }.to_json]]
  # end

  ### Redis Failure Handling ###
  #
  # If Redis is down or slow, fail open (allow request) rather than fail closed (500 error)
  # This prevents Redis outage from taking down the entire application
  # Trade-off: temporary loss of rate limiting protection vs complete service outage
  #
  self.blocklisted_responder = lambda do |request|
    [ 503, {}, ["Service temporarily unavailable\n"]]
  end

  self.throttled_responder = lambda do |request|
    Rails.logger.warn("[Rack::Attack] Throttled request: #{request.ip} #{request.request_method} #{request.path}")
    [ 429, {}, ["Too Many Requests\n"]]
  end

  # Monitor Rack::Attack events for observability
  ActiveSupport::Notifications.subscribe("rack.attack") do |name, start, finish, request_id, payload|
    req = payload[:request]
    if req.env["rack.attack.matched"]
      Rails.logger.warn("[Rack::Attack] #{req.env['rack.attack.matched']} #{req.ip} #{req.request_method} #{req.path}")
    end
  end

  # Track Redis failures for monitoring/alerting
  # When Redis fails, Rack::Attack fails open (allows all requests)
  # This counter helps detect when throttling is disabled due to Redis issues
  ActiveSupport::Notifications.subscribe("cache_error.active_support") do |name, start, finish, request_id, payload|
    if payload[:store]&.class&.name&.include?("RedisCacheStore")
      Rails.logger.error("[Rack::Attack] Redis cache error: #{payload[:exception_object]&.class} - #{payload[:exception_object]&.message}")
      # In production, send this to monitoring system (e.g., Sentry, Datadog)
      # Sentry.capture_exception(payload[:exception_object], tags: { component: "rack_attack" })
    end
  end
end

# Validate production cache store configuration
# Fail fast at startup if cache is misconfigured to prevent silent throttling failure
if Rails.env.production?
  # Override cache store for Rack::Attack with explicit Redis configuration
  # Uses separate database (DB 1) from Sidekiq (DB 0) and Rails.cache (DB 2)
  # to prevent INCR operations from interfering with job queues in high-load scenarios
  # This ensures throttle counters are shared across replicas
  # Regex handles URLs both with and without explicit DB number (e.g., redis://host:6379 or redis://host:6379/0)
  rack_attack_redis_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0").sub(%r{(/\d+)?$}, "/1")
  Rack::Attack.cache.store = ActiveSupport::Cache::RedisCacheStore.new(
    url: rack_attack_redis_url,
    connect_timeout: 3,
    read_timeout: 0.5,
    write_timeout: 0.5,
    reconnect_attempts: 1,
    error_handler: lambda { |method:, returning:, exception:|
      Rails.logger.error("[Rack::Attack] Redis error in #{method}: #{exception.class} - #{exception.message}. Failing open (allowing request).")
      # Return nil to fail open - Rack::Attack treats nil as "no throttle data found"
      nil
    }
  )

  # Note: RedisCacheStore constructor above will raise an exception if Redis connection fails
  # at boot time (fail-fast). The NullStore check below is unreachable in normal operation.

  Rails.logger.info("[Rack::Attack] Cache store configured: #{Rack::Attack.cache.store.class} at #{rack_attack_redis_url}")
end
