# Review Questions: CLB-T010

**Generated:** 2026-02-26
**Type:** review_integration (cross-file interactions and production deployment)
**Scope:** test/integration/full_flow_test.rb, app/controllers/api/rooms_controller.rb, app/controllers/rooms_controller.rb, app/jobs/room_cleanup_job.rb

## Questions

### test/integration/full_flow_test.rb

- Q1: Line 18 sets `ENV["LIVEKIT_URL"] = "https://test.livekit.cloud"` but line 21 sets `ENV["LIVEKIT_WS_URL"] = "wss://test.livekit.cloud"`. Are these two URLs used by different components? Which Ruby SDK methods use LIVEKIT_URL and which use LIVEKIT_WS_URL?

- Q2: Line 31-42 teardown logic distinguishes between nil and empty string ENV values. Does RoomsController#show (line 58) use ENV["LIVEKIT_WS_URL"]&.strip or ENV.fetch("LIVEKIT_WS_URL")? If it uses fetch, what happens when teardown restores ENV["LIVEKIT_WS_URL"] = "" (empty string)?

- Q3: Line 76 defines `generate_token` method on partial_mock to delegate to real_livekit. If real_livekit.generate_token internally calls ENV["LIVEKIT_API_KEY"], does it read the test value set in line 19, or does the singleton instance cache the ENV values at initialization time?

- Q4: Line 102 calls `post token_api_room_path(room_name)` without format suffix. Does config/routes.rb:14 `member { post :token }` accept both /token and /token.json requests? What format does Api::RoomsController#token respond with if no format is specified?

- Q5: Line 112 checks `json_response["identity"].start_with?("guest_")`. Does Api::RoomsController#token (line 48) generate identity using `SecureRandom.alphanumeric(8)` or a different method? Is there any collision risk across multiple test runs with stubbed SecureRandom?

- Q6: Line 131 verifies React component is NOT mounted for ended rooms with `assert_select "div#livekit-root", count: 0`. Does app/views/rooms/show.html.erb use `<% if @room.ended? %>` (line 9) or `<% unless @room.active? %>`? Are these conditions equivalent?

- Q7: Line 132 checks `assert_select "script[src*='room']", count: 0`. Does app/views/layouts/application.html.erb (line 17) include room.js globally, or is it only included in rooms/show.html.erb (line 24)?

- Q8: Line 163 calls `JSON.parse(response.body)` without media_type check (unlike line 105-108). If config/initializers/rack_attack.rb throttle returns plain text "Too Many Requests\n" (line 77), does this test crash with JSON::ParserError?

- Q9: Line 186 tests unicode name "Пользователь" with assertion "Unicode letters should be allowed by NAME_REGEX". Does Api::RoomsController:15 NAME_REGEX = /\A[\p{L}\p{N}\s]+\z/ allow ALL unicode letters including emoji (e.g., "User 😀")? Is \p{L} too permissive?

- Q10: Line 240 uses `fresh_room.update_column(:created_at, 5.minutes.ago)`. Does RoomCleanupJob:38 query `Room.active.where("created_at < ?", STALE_THRESHOLD.ago)` use `<` or `<=`? Is a room created EXACTLY 10 minutes ago considered stale?

- Q11: Line 247 mock returns `OpenStruct.new(rooms: [])`. Does LivekitService#list_rooms (real implementation) return an OpenStruct, an Array, or a LiveKit::Proto::ListRoomsResponse object? Does RoomCleanupJob:56-57 call `.rooms` or directly iterate the result?

- Q12: Line 310 uses `SecureRandom.stub :alphanumeric, "duplicate_test"`. Does RoomsController#create (line 11) call `SecureRandom.alphanumeric(12)` or `SecureRandom.hex(12)`? Is the stub signature correct?

### app/controllers/api/rooms_controller.rb

- Q13: Line 7 sets `allow_browser versions: :all`. Does ApplicationController (parent class) set `allow_browser versions: :modern`? Is this override necessary for API endpoints, or will it also affect HTML endpoints in this namespace?

- Q14: Line 39 calls `Room.lock.find_by(room_name: params[:room_name])`. Does db/schema.rb:24 include an index on room_name? Is this index UNIQUE? Does PostgreSQL use this index for SELECT FOR UPDATE?

- Q15: Line 46 calls `livekit.create_room` inside `Room.transaction do...end` block. Does ActiveRecord transaction automatically rollback if create_room raises Faraday::TimeoutError (line 66 rescue clause)? Or does rescue catch the exception outside the transaction?

- Q16: Line 55 uses `ENV["LIVEKIT_WS_URL"]&.strip`. Does config/environments/production.rb or config/application.rb validate this ENV variable at boot time? If ENV["LIVEKIT_WS_URL"] is missing in production, does the app crash at startup or only when first token request arrives?

- Q17: Line 122 reads `expected_key = ENV["ROOMS_API_KEY"]` without .strip. If .env file contains `ROOMS_API_KEY=test_key ` (trailing space), does line 131 `secure_compare(api_key.to_s, expected_key)` return false even with correct key?

- Q18: Line 122 allows fallback to `params[:api_key]` in addition to header. Does config/environments/production.rb log full URL query strings? If client passes `?api_key=secret` in URL, will production logs expose the secret?

- Q19: Line 100 calls `room.end!` which returns false if room already ended. Does app/models/room.rb#end! method use `update(status: "ended")` or `update_columns(status: "ended")`? Does it skip validations?

- Q20: Line 107 calls `LivekitService.instance.delete_room(room.room_name)` after `room.end!` returns true. If delete_room raises exception (line 108 rescue), is the room left in "ended" status in DB but still exists on LiveKit? Is this acceptable?

### app/controllers/rooms_controller.rb

- Q21: RoomsController does NOT have `allow_browser versions: :all` override (unlike Api::RoomsController). Does ApplicationController:3 `allow_browser versions: :modern` block old browsers from accessing POST /rooms? What error message do they see?

- Q22: Line 15 calls `LivekitService.instance.create_room`. Does LivekitService use singleton pattern with thread-local storage (line livekit_service.rb:64)? In multi-threaded Puma, does each thread get its own client instance?

- Q23: Line 32 compensation delete calls `LivekitService.instance.delete_room(room_name)`. If @room.save fails due to uniqueness constraint, does room_name variable still contain the correct value generated at line 11? Or could it be overwritten by another request in a race condition?

- Q24: Line 48-50 checks if room.js asset was precompiled using three methods: `Rails.application.assets&.find_asset("room")`, `File.exist?(...)`, and `Dir.glob(...)`. In production with config.assets.compile=false (production.rb:30), does `Rails.application.assets` return nil? Is the File.exist check redundant?

- Q25: Line 49 uses `Rails.root.join("public", "assets", "room-*.js").to_s.split("*").first + ".js"`. This string manipulation converts `room-*.js` to `room-.js`. Does this check ever succeed, or is it dead code?

- Q26: Line 58 uses `ENV["LIVEKIT_WS_URL"]&.strip`. Does app/views/rooms/show.html.erb:20 render this value as `data-ws-url="<%= @ws_url %>"` without additional HTML escaping? If ENV contains `"wss://test.com " ` (with quotes), will this break JavaScript parsing?

- Q27: Line 66-69 validates WebSocket URL format with `URI.parse(@ws_url)`. Does URI::WS and URI::WSS exist in Ruby's URI module? Or does only the string check `@ws_url.start_with?("ws://", "wss://")` (line 67) work?

- Q28: Line 74-81 rescues LivekitService::Error and renders HTML using `helpers.content_tag`. Does app/views/layouts/application.html.erb (line 16-17) include stylesheet and javascript tags that would apply to this inline HTML? Or is styling broken?

- Q29: Line 82-87 rescues ActiveRecord::RecordNotFound. Does config/routes.rb:8 `resources :rooms, param: :room_name` automatically raise RecordNotFound if room_name doesn't match, or only when line 43 calls `find_by!`?

- Q30: Does app/views/rooms/show.html.erb:6 set `<meta name="turbo-visit-control" content="reload">` to disable Turbo for the room page? Is this sufficient, or does React component navigation still get intercepted by Turbo Drive?

### app/jobs/room_cleanup_job.rb

- Q31: Line 11 sets `queue_as :default`. Does config/application.rb:30 set `config.active_job.queue_adapter = :sidekiq`? If not set, does Rails default to :async (in-memory) which would lose jobs on restart?

- Q32: Line 38 queries `Room.active.where("created_at < ?", STALE_THRESHOLD.ago)`. Is `Room.active` a scope defined in app/models/room.rb? Does it use `where(status: "active")` or `where.not(status: "ended")`?

- Q33: Line 47 uses `find_each` instead of `each`. Does db/schema.rb have an index on status column to optimize the active scope query? Or is this a full table scan?

- Q34: Line 56 calls `LivekitService.instance.list_rooms`. Does sdk_reference.md specify that list_rooms returns Array<LiveKit::Proto::Room> or LiveKit::ListRoomsResponse with .rooms attribute? What is the correct method chain?

- Q35: Line 57 uses `Set.new(livekit_rooms.map(&:name))`. If livekit_rooms is OpenStruct (as in test mock line full_flow_test.rb:247), does OpenStruct respond_to?(:map)? Or does it only respond to .rooms?

- Q36: Line 77 uses `Sidekiq.redis_pool.with do |redis|`. Does config/initializers/redis.rb define REDIS_POOL separately? Or does Sidekiq.redis_pool refer to a different connection pool with different DB (Sidekiq DB 0 vs Rack::Attack DB 1)?

- Q37: Line 79 calls `redis.call("SET", ...)` instead of `redis.set(...)`. Does redis-rb gem support both methods? Is .call() lower-level and more explicit about command passing?

- Q38: Line 90-96 uses Lua script to atomically check lock ownership before deleting. If Process.pid is the same across multiple Docker containers (e.g., all Sidekiq workers have PID 1), does this lock break? Should lock value include hostname or container ID?

- Q39: Line 74 returns true in test environment to skip Redis lock. Does test_helper.rb run tests with RAILS_ENV=test? Or could tests accidentally run with RAILS_ENV=development and try to acquire real locks?

- Q40: config/initializers/sidekiq.rb:18-24 loads cron schedule `"*/5 * * * *"`. Does this cron syntax mean "every 5 minutes starting at :00, :05, :10..." or "5 minutes after last execution"? If job runs long (>5 min), do multiple jobs queue up?

### Cross-file Integration

- Q41: ApplicationController:3 sets `allow_browser versions: :modern`. Api::RoomsController:7 overrides with `versions: :all`. Does this override affect ONLY Api::RoomsController, or also Api::SummariesController and other controllers in Api namespace?

- Q42: app/views/layouts/application.html.erb:17 includes `<%= javascript_include_tag "application" %>`. Does this load Turbo Drive globally? Does app/views/rooms/show.html.erb:6 meta tag disable Turbo only for that page, or does it propagate to parent layout?

- Q43: app/views/rooms/show.html.erb:24 includes `<%= javascript_include_tag "room", defer: true %>`. Does defer attribute load room.js AFTER application.js (Turbo)? Does this cause race condition where Turbo intercepts links before React mounts?

- Q44: config/initializers/content_security_policy.rb:21 says "connect-src :self, ENV['LIVEKIT_WS_URL']" is required for WebSocket. Is CSP currently enabled (line 25-45 are commented out)? If enabled in future, will this break app/javascript/entrypoints/room.js WebSocket connections?

- Q45: config/routes.rb:14 defines `post :token` as member route. Does this create /api/rooms/:room_name/token (singular) or /api/rooms/:room_name/tokens (plural)? Does test/integration/full_flow_test.rb:102 use correct path helper?

- Q46: config/environments/production.rb:30 sets `config.assets.compile = false`. Dockerfile:61 runs `./bin/rails assets:precompile`. If precompile fails in CI but image builds successfully, does production deployment silently serve 404 for room.js?

- Q47: Dockerfile:34 installs Node.js 20.18.1. package.json:11 specifies `"esbuild": "^0.19.0"`. Does esbuild 0.19 require Node.js >= 18? Is Node.js 20.18.1 compatible with all dependencies (React 18, livekit-client 2.x)?

- Q48: Dockerfile:48 runs `npm ci` which uses package-lock.json. Is package-lock.json checked into git? If not, does npm ci fail in Docker build?

- Q49: Dockerfile:64 removes node_modules after asset precompile. Does this mean production image has NO node_modules? Can Rails still find precompiled assets in app/assets/builds/ without node_modules present?

- Q50: bin/docker-entrypoint:9 runs `./bin/rails db:prepare` only for "rails server" command. If Sidekiq container starts before Rails container, does it crash trying to access non-existent DB? Or does line 16 `db:abort_if_pending_migrations` handle this gracefully?

- Q51: config/initializers/redis.rb:17 sets REDIS_URL to `redis://127.0.0.1:6379/0` (DB 0). config/initializers/rack_attack.rb:108 uses DB 1. config/environments/production.rb:93 uses DB 2 for Rails.cache. Are all three Redis databases on the same Redis instance? Does this create connection overhead?

- Q52: config/environments/production.rb:63-67 configures `trusted_proxies` with Docker network ranges. Does bin/docker-entrypoint or docker-compose.yml ensure Rails is NOT exposed directly to internet on port 3000? Or is this security warning just documentation?

- Q53: config/environments/production.rb:72-75 excludes /up and /health from SSL redirect. Does Rack::Attack throttle /health endpoint? If health checks hit rate limit, does load balancer mark instance as unhealthy?

- Q54: config/initializers/sidekiq.rb:8 uses `ENV.fetch("REDIS_URL")` in production (raises KeyError if missing). Does bin/docker-entrypoint check that REDIS_URL is set before starting Rails or Sidekiq? Or does app crash at first request?

- Q55: test/integration/full_flow_test.rb:45 clears Rack::Attack cache in teardown with `Rack::Attack.cache.store.clear`. Does config/initializers/rack_attack.rb:26 set MemoryStore per test worker? If two tests run in parallel and both call .clear, do they interfere?

- Q56: app/assets/config/manifest.js:2 uses `//= link_tree ../builds`. Does this link ALL files in app/assets/builds/ including .map sourcemaps? Dockerfile:55 runs `rm -rf app/assets/builds/*` before precompile — does this prevent sourcemap leaks?

- Q57: package.json:5 build script creates room.js in app/assets/builds/. Does config/environments/production.rb:30 `config.assets.compile = false` mean Rails will ONLY serve fingerprinted assets like room-abc123.js? How does RoomsController:50 find the fingerprinted filename?

- Q58: app/views/rooms/show.html.erb:20 sets `data-ws-url="<%= @ws_url %>"`. Does app/javascript/entrypoints/room.js read this attribute with `root.dataset.wsUrl` (camelCase) or `root.getAttribute("data-ws-url")` (kebab-case)?

- Q59: config/initializers/rack_attack.rb:115-119 sets error_handler that returns nil to fail open. If Redis is down, does Rack::Attack skip ALL throttles? Does this mean an attacker can bypass rate limiting during Redis outage?

- Q60: ApplicationController:16 sets `request.session_options[:same_site] = :strict`. Does Api::RoomsController:9 `protect_from_forgery with: :null_session` disable session cookies entirely? Is the SameSite setting effective for API endpoints?

### Production Deployment Path

- Q61: Dockerfile:61 runs `SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile`. Does Rails require SECRET_KEY_BASE for asset precompilation? Or is DUMMY value safe because no encryption happens during precompile?

- Q62: Dockerfile:75-77 creates non-root user "rails" with uid 1000. Does docker-compose.yml or deployment script set matching uid for mounted volumes? Or will permission errors occur when Rails tries to write to log/ or tmp/?

- Q63: Dockerfile:81 sets ENTRYPOINT to bin/docker-entrypoint. If docker-entrypoint has CR LF line endings (Windows git checkout), does Docker fail to find /bin/bash? Is .gitattributes configured to enforce LF?

- Q64: config/environments/production.rb:52 sets `config.force_ssl = true`. Does this redirect all HTTP requests to HTTPS? If Caddy reverse proxy terminates SSL and forwards HTTP to Rails, does Rails create infinite redirect loop?

- Q65: config/environments/production.rb:78 logs to STDOUT. Does Docker capture these logs via `docker logs` command? Or do they get lost if container restarts without log driver configured?

- Q66: config/initializers/sidekiq.rb:27 calls `Sidekiq::Cron::Job.load_from_hash(schedule)`. Does this run EVERY time Sidekiq server starts? If multiple Sidekiq workers start simultaneously, do they create duplicate cron jobs?

- Q67: app/jobs/room_cleanup_job.rb:79 sets lock expiration to LOCK_TIMEOUT (5 minutes). If job runs longer than 5 minutes due to slow LiveKit API, does lock expire mid-execution allowing second job to start? Does this cause data corruption?

- Q68: Gemfile:4 specifies `gem "rails", "~> 7.2.3"`. Dockerfile:8 uses `ARG RUBY_VERSION=3.2.10`. Is Ruby 3.2.10 compatible with Rails 7.2.3? Or does Rails 7.2 require Ruby 3.3+?

- Q69: package.json:19 specifies `"livekit-client": "^2.0.0"`. Does ^ allow upgrades to 2.x.x? If livekit-client 2.5.0 introduces breaking changes, will `npm ci` in Dockerfile fail or silently use breaking version?

- Q70: Gemfile:25 specifies `gem "livekit-server-sdk", "~> 0.9"`. Is livekit-server-sdk 0.9 compatible with livekit-client 2.x used in frontend? Or do they use different protocol versions?
