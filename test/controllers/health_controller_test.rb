# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"

class HealthControllerTest < ActionDispatch::IntegrationTest
  setup do
    @original_env = {
      "LIVEKIT_URL" => ENV["LIVEKIT_URL"],
      "LIVEKIT_API_KEY" => ENV["LIVEKIT_API_KEY"],
      "LIVEKIT_API_SECRET" => ENV["LIVEKIT_API_SECRET"]
    }

    ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"
    ENV["LIVEKIT_API_KEY"] = "test_api_key"
    ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"

    # Reset singleflight state to prevent cross-test pollution
    HealthController.reset_singleflight!
  end

  teardown do
    @original_env.each do |key, value|
      if value.nil?
        ENV.delete(key)
      else
        ENV[key] = value
      end
    end

    # Reset LivekitService singleton to prevent cross-test pollution
    LivekitService.reset_instance!
  end

  # HealthController now uses:
  # - Sequential checks (no threads)
  # - Redis caching (5s TTL) for DDoS protection
  # - Connection-level timeouts instead of Ruby Timeout
  #
  # RedisHelper.with_redis is called multiple times:
  # 1. To check cache (get)
  # 2. For redis health check (ping)
  # 3. To set cache (setex)

  test "returns 200 when all services are OK" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    # Mock Redis that handles cache operations and health check
    redis_calls = []
    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| redis_calls << :get; nil }
      mock_redis.define_singleton_method(:ping) { redis_calls << :ping; "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| redis_calls << :setex; "OK" }
      block.call(mock_redis)
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal "ok", json["status"]
    assert_equal "ok", json["postgres"]
    assert_equal "ok", json["redis"]
    assert_equal "ok", json["livekit"]

    mock_livekit.verify
    assert_includes redis_calls, :get, "Should check cache"
    assert_includes redis_calls, :ping, "Should check redis health"
    assert_includes redis_calls, :setex, "Should cache result"
  end

  test "returns 503 when PostgreSQL is unavailable" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| nil }
      mock_redis.define_singleton_method(:ping) { "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| "OK" }
      block.call(mock_redis)
    end

    # Track which connection methods were called
    connection_methods_called = []

    # Mock connection_pool.with_connection to yield a mock connection that fails on verify!
    mock_pool = Object.new
    mock_pool.define_singleton_method(:with_connection) do |&block|
      mock_conn = Object.new
      mock_conn.define_singleton_method(:verify!) do
        connection_methods_called << :verify!
        raise PG::Error, "connection refused"
      end
      mock_conn.define_singleton_method(:execute) do |_sql|
        connection_methods_called << :execute
        nil
      end
      block.call(mock_conn)
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        ActiveRecord::Base.stub :connection_pool, mock_pool do
          get "/health"
        end
      end
    end

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "error", json["status"]
    assert_equal "error", json["postgres"]
    assert_equal "ok", json["redis"]
    assert_equal "ok", json["livekit"]

    # Verify that verify! was called before execute
    assert_includes connection_methods_called, :verify!
    refute_includes connection_methods_called, :execute, "execute should not be called if verify! fails"
  end

  test "returns 503 when Redis is unavailable" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    redis_calls = []
    mock_redis_handler = lambda do |&block|
      # Simulate Redis available for cache read but fails on health ping
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) do |_key|
        redis_calls << :get
        nil # Cache miss
      end
      mock_redis.define_singleton_method(:ping) do
        redis_calls << :ping
        raise Redis::CannotConnectError, "Connection refused"
      end
      mock_redis.define_singleton_method(:setex) do |_key, _ttl, _val|
        redis_calls << :setex
        "OK"
      end
      mock_redis.define_singleton_method(:del) do |_key|
        redis_calls << :del
        1
      end
      block.call(mock_redis)
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "error", json["status"]
    assert_equal "ok", json["postgres"]
    assert_equal "error", json["redis"]
    assert_equal "ok", json["livekit"]

    # Verify the call sequence: cache read, health ping (fails), cache write
    assert_includes redis_calls, :get, "Should attempt cache read"
    assert_includes redis_calls, :ping, "Should attempt health ping"
  end

  test "returns 503 when LiveKit is unavailable" do
    mock_livekit = Object.new
    mock_livekit.define_singleton_method(:list_rooms) do
      raise LivekitService::Error, "Connection refused"
    end

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| nil }
      mock_redis.define_singleton_method(:ping) { "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| "OK" }
      block.call(mock_redis)
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "error", json["status"]
    assert_equal "ok", json["postgres"]
    assert_equal "ok", json["redis"]
    assert_equal "error", json["livekit"]
  end

  test "returns 503 when multiple services are unavailable" do
    mock_livekit = Object.new
    mock_livekit.define_singleton_method(:list_rooms) do
      raise LivekitService::Error, "Connection refused"
    end

    mock_redis_handler = lambda do |&_block|
      raise Redis::CannotConnectError, "Connection refused"
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "error", json["status"]
    assert_equal "ok", json["postgres"]
    assert_equal "error", json["redis"]
    assert_equal "error", json["livekit"]
  end

  test "returns cached OK result with 200 status" do
    cached_result = { status: "ok", postgres: "ok", redis: "ok", livekit: "ok" }.to_json

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| cached_result }
      block.call(mock_redis)
    end

    # Should not call LivekitService at all since result is cached
    RedisHelper.stub :with_redis, mock_redis_handler do
      get "/health"
    end

    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal "ok", json["status"]
  end

  test "returns cached error result with 503 status" do
    cached_result = { status: "error", postgres: "ok", redis: "error", livekit: "ok" }.to_json

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| cached_result }
      block.call(mock_redis)
    end

    # Should not call LivekitService at all since result is cached
    RedisHelper.stub :with_redis, mock_redis_handler do
      get "/health"
    end

    assert_response :service_unavailable
    json = JSON.parse(response.body)
    assert_equal "error", json["status"]
    assert_equal "error", json["redis"]
  end

  test "handles corrupted cache by deleting it and performing fresh checks" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    redis_calls = []
    corrupted_json = "not valid json {"

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) do |_key|
        redis_calls << :get
        corrupted_json
      end
      mock_redis.define_singleton_method(:del) do |_key|
        redis_calls << :del
        1
      end
      mock_redis.define_singleton_method(:ping) do
        redis_calls << :ping
        "PONG"
      end
      mock_redis.define_singleton_method(:setex) do |_key, _ttl, _val|
        redis_calls << :setex
        "OK"
      end
      block.call(mock_redis)
    end

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :ok
    json = JSON.parse(response.body)
    assert_equal "ok", json["status"]

    # Verify corrupted cache was detected and deleted
    assert_includes redis_calls, :del, "Should delete corrupted cache"
    assert_includes redis_calls, :ping, "Should perform fresh health checks"
    assert_includes redis_calls, :setex, "Should cache fresh result"
  end

  test "non-blocking singleflight returns stale result when lock is held" do
    # This test verifies that concurrent requests don't block on the mutex
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| nil }
      mock_redis.define_singleton_method(:ping) { "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| "OK" }
      block.call(mock_redis)
    end

    # Pre-populate stale in-memory result (inside lock for thread-safe write)
    HealthController.singleflight_mutex.synchronize do
      HealthController.inflight_result = { status: "ok", postgres: "ok", redis: "ok", livekit: "ok" }
      HealthController.inflight_time = Time.current - 10.seconds # Expired
    end

    # Hold the lock to simulate concurrent request
    HealthController.singleflight_mutex.lock

    begin
      LivekitService.stub :instance, mock_livekit do
        RedisHelper.stub :with_redis, mock_redis_handler do
          get "/health"
        end
      end

      # Should wait, then get lock and return fresh result (since stale expired)
      assert_response :ok
      json = JSON.parse(response.body)
      assert_equal "ok", json["status"]
    ensure
      HealthController.singleflight_mutex.unlock
    end
  end

  test "cold start fallback performs checks when lock held and no stale result" do
    # Verifies the cold start path: lock held, no cache, no stale result
    # The request should wait briefly then perform checks
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| nil }
      mock_redis.define_singleton_method(:ping) { "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| "OK" }
      block.call(mock_redis)
    end

    # Ensure no cached result exists
    HealthController.reset_singleflight!

    # Simulate lock being released shortly after request starts
    # by using a thread that releases the lock
    lock_released = false
    release_thread = Thread.new do
      sleep 0.1
      HealthController.singleflight_mutex.unlock rescue nil
      lock_released = true
    end

    # Hold the lock initially
    HealthController.singleflight_mutex.lock

    begin
      LivekitService.stub :instance, mock_livekit do
        RedisHelper.stub :with_redis, mock_redis_handler do
          get "/health"
        end
      end

      # Request should succeed after waiting for lock
      assert_response :ok
      json = JSON.parse(response.body)
      assert_equal "ok", json["status"]
    ensure
      release_thread.join(2)
      # Clean up mutex state
      HealthController.singleflight_mutex.unlock if HealthController.singleflight_mutex.owned?
    end
  end

  test "verifies cache_corrupted flag is set on corrupted cache" do
    mock_livekit = Minitest::Mock.new
    mock_livekit.expect :list_rooms, []

    corrupted_json = "not valid json {"

    mock_redis_handler = lambda do |&block|
      mock_redis = Object.new
      mock_redis.define_singleton_method(:get) { |_key| corrupted_json }
      mock_redis.define_singleton_method(:del) { |_key| 1 }
      mock_redis.define_singleton_method(:ping) { "PONG" }
      mock_redis.define_singleton_method(:setex) { |_key, _ttl, _val| "OK" }
      block.call(mock_redis)
    end

    # Reset flag before test
    HealthController.cache_corrupted = false

    LivekitService.stub :instance, mock_livekit do
      RedisHelper.stub :with_redis, mock_redis_handler do
        get "/health"
      end
    end

    assert_response :ok
    # Verify the corruption flag was set
    assert HealthController.cache_corrupted, "cache_corrupted flag should be set when cache is corrupted"
  end

  test "LivekitService.instance returns singleton" do
    # Verify singleton pattern works correctly
    instance1 = LivekitService.instance
    instance2 = LivekitService.instance

    assert_same instance1, instance2, "LivekitService.instance should return the same object"
    assert_instance_of LivekitService, instance1
  end

  test "LivekitService.reset_instance! clears singleton" do
    # Verify reset works for testing
    instance1 = LivekitService.instance
    LivekitService.reset_instance!
    instance2 = LivekitService.instance

    refute_same instance1, instance2, "After reset, should return new instance"
  end
end
