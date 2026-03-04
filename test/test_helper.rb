ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    # TEMPORARILY DISABLED: Parallel tests cause race conditions in Rack::Attack MemoryStore
    # Each parallel worker forks after Rack::Attack initializer runs, but they share
    # the same MemoryStore instance created before fork. This causes throttle counters
    # to be shared across workers, leading to flaky test failures.
    # TODO: Re-enable after implementing proper per-worker cache isolation
    # parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Clear rack-attack cache before each test to prevent throttling
    setup do
      Rack::Attack.cache.store.clear if Rack::Attack.cache.store.respond_to?(:clear)
    end

    # Add more helper methods to be used by all tests here...
  end
end

module ActionDispatch
  class IntegrationTest
    # Shared LiveKit ENV setup for integration tests.
    # Saves original values and restores them in teardown_livekit_env.
    # Usage:
    #   setup   { setup_livekit_env }                               # LIVEKIT_* only
    #   setup   { setup_livekit_env("ROOMS_API_KEY" => "key") }     # with extras
    #   teardown { teardown_livekit_env }
    LIVEKIT_TEST_ENV = {
      "LIVEKIT_URL"        => "https://test.livekit.cloud",
      "LIVEKIT_API_KEY"    => "test_api_key",
      "LIVEKIT_API_SECRET" => "test_api_secret_that_is_long_enough_for_jwt",
      "LIVEKIT_WS_URL"     => "wss://test.livekit.cloud"
    }.freeze

    def setup_livekit_env(extra = {})
      all_keys = LIVEKIT_TEST_ENV.keys + extra.keys
      @_lk_env_orig = all_keys.each_with_object({}) { |k, h| h[k] = ENV[k] }
      LIVEKIT_TEST_ENV.merge(extra).each { |k, v| ENV[k] = v }
    end

    def teardown_livekit_env
      @_lk_env_orig.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    end
  end
end
