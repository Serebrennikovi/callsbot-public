require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot. This eager loads most of Rails and
  # your application in memory, allowing both threaded web servers
  # and those relying on copy on write to perform better.
  # Rake tasks automatically ignore this option for performance.
  config.eager_load = true

  # Full error reports are disabled and caching is turned on.
  config.consider_all_requests_local = false
  config.action_controller.perform_caching = true

  # Ensures that a master key has been made available in ENV["RAILS_MASTER_KEY"], config/master.key, or an environment
  # key such as config/credentials/production.key. This key is used to decrypt credentials (and other encrypted files).
  # config.require_master_key = true

  # Disable serving static files from `public/`, relying on NGINX/Apache to do so instead.
  # config.public_file_server.enabled = false

  # Compress CSS using a preprocessor.
  # config.assets.css_compressor = :sass

  # Do not fall back to assets pipeline if a precompiled asset is missed.
  config.assets.compile = false

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Specifies the header that your server uses for sending files.
  # config.action_dispatch.x_sendfile_header = "X-Sendfile" # for Apache
  # config.action_dispatch.x_sendfile_header = "X-Accel-Redirect" # for NGINX

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Mount Action Cable outside main process or domain.
  # config.action_cable.mount_path = nil
  # config.action_cable.url = "wss://example.com/cable"
  # config.action_cable.allowed_request_origins = [ "http://example.com", /http:\/\/example.*/ ]

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # Can be used together with config.force_ssl for Strict-Transport-Security and secure cookies.
  # config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Trust reverse proxy headers (X-Forwarded-For, X-Forwarded-Proto) from Caddy
  # Required for correct client IP detection in Rack::Attack throttling
  # Trust private network ranges (Docker networks, internal IPs)
  #
  # SECURITY WARNING: If Rails app is exposed directly to the internet (misconfigured proxy,
  # accidental port forwarding), attackers can spoof X-Forwarded-For header with IPs from
  # these ranges (e.g., "10.0.0.1") to bypass rate limiting by rotating fake IPs.
  # ENSURE that Rails is ONLY accessible via Caddy reverse proxy, not directly from internet.
  # Verify firewall rules and docker-compose port mappings.
  config.action_dispatch.trusted_proxies = [
    "10.0.0.0/8",      # Docker default network
    "172.16.0.0/12",   # Docker bridge networks
    "192.168.0.0/16"   # Private networks
  ]

  # Skip http-to-https redirect for health check endpoints.
  # Kubernetes/Docker health probes often use HTTP, so we need to exclude these paths.
  config.ssl_options = {
    redirect: {
      exclude: ->(request) { request.path.in?(["/up", "/health"]) }
    }
  }

  # Log to STDOUT by default
  config.logger = ActiveSupport::Logger.new(STDOUT)
    .tap  { |logger| logger.formatter = ::Logger::Formatter.new }
    .then { |logger| ActiveSupport::TaggedLogging.new(logger) }

  # Prepend all log lines with the following tags.
  config.log_tags = [ :request_id ]

  # "info" includes generic and useful information about system operation, but avoids logging too much
  # information to avoid inadvertent exposure of personally identifiable information (PII). If you
  # want to log everything, set the level to "debug".
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Use a different cache store in production.
  # Use Redis database 2 for Rails.cache (separate from Sidekiq DB 0 and Rack::Attack DB 1)
  # This separation prevents cache operations from interfering with job queues or throttle counters
  redis_cache_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0").sub(%r{/\d+$}, "/2")
  config.cache_store = :redis_cache_store, {
    url: redis_cache_url,
    connect_timeout: 3,    # seconds
    read_timeout: 0.5,     # Fail fast if Redis slow
    write_timeout: 0.5,    # seconds
    reconnect_attempts: 1  # Don't retry on failure - fail fast
  }

  # Use Sidekiq for Active Job (config.active_job.queue_adapter set in application.rb).
  # Queue name prefix for production environment (optional, currently not used).
  # config.active_job.queue_name_prefix = "callsbot_production"

  # Disable caching for Action Mailer templates even if Action Controller
  # caching is enabled.
  config.action_mailer.perform_caching = false

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  # Skip DNS rebinding protection for health check endpoints.
  # Both /up (Rails default) and /health (custom) need to be accessible
  # by Kubernetes probes, load balancers, and monitoring systems.
  config.host_authorization = { exclude: ->(request) { request.path.in?(["/up", "/health"]) } }
end
