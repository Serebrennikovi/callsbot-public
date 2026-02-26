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
