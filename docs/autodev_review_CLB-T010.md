# Review Report: CLB-T010

**Date:** 2026-02-26
**Reviewer:** autodev/review_integration (pass 4)
**Scope:** test/integration/full_flow_test.rb, app/controllers/api/rooms_controller.rb, app/controllers/rooms_controller.rb, app/jobs/room_cleanup_job.rb

## Issues

### CRITICAL

- **app/controllers/rooms_controller.rb:32** — Race condition in compensation logic causes data loss. Scenario: Two concurrent POST /rooms requests with duplicate room_name (e.g., stubbed SecureRandom in test or astronomically rare collision). Request A: line 15 create_room("room_abc") → OK, line 26 @room.save → OK, redirects. Request B (concurrent): line 15 create_room("room_abc") → OK (idempotent), line 26 @room.save → FAIL (uniqueness violation), line 32 delete_room("room_abc") → **deletes request A's LiveKit room**. Result: A's room in DB status="active" but does NOT exist on LiveKit. User redirected to join page sees ghost room. First participant to call POST /token will trigger lazy creation (line api_rooms_controller.rb:46) → new LiveKit room created → participants join, but room record in DB still points to old deleted room. Problem: compensation delete has no ownership check — deletes ANY room with matching name, even if created by concurrent request. Mitigation: Use unique room_name per request BEFORE calling create_room (e.g., append timestamp or request_id), OR skip compensation if create_room was idempotent (detect "already exists" response from SDK).

### HIGH

- **app/controllers/api/rooms_controller.rb:122** — ENV["ROOMS_API_KEY"] not stripped before comparison. Line 121: `api_key = request.headers["X-Api-Key"]` (client-provided, no whitespace). Line 122: `expected_key = ENV["ROOMS_API_KEY"]` (from .env file, may contain trailing newline or space if .env edited incorrectly). Line 131: `secure_compare(api_key.to_s, expected_key)` → FALSE if expected_key contains whitespace. Result: Admin cannot authenticate DELETE endpoint even with correct key. Scenario: .env contains `ROOMS_API_KEY=test_key ` (trailing space) → all DELETE requests return 401 Unauthorized. Severity: HIGH (authentication denial-of-service — legitimate admin cannot access endpoint). Fix: `expected_key = ENV["ROOMS_API_KEY"]&.strip`.

### MEDIUM

- **app/controllers/api/rooms_controller.rb:37-50** — DB lock held during external I/O. `Room.lock` acquires SELECT FOR UPDATE inside transaction (line 39), but then calls `livekit.create_room` (line 46) — external HTTP call that can take seconds (timeout: 5s per livekit_service.rb:12). This holds DB lock open during I/O, blocking concurrent token requests for same room. PostgreSQL deadlock possible if concurrent DELETE (line 91-114) tries to acquire lock. Severity по таблице: MEDIUM (Leaking abstraction — lock используется неправильно). **Mitigation:** create_room is idempotent (sdk_reference.md:83), so lock is only needed for status check. Move create_room OUTSIDE transaction.

- **app/controllers/api/rooms_controller.rb:121** — API key leak in production logs. Line 121: `api_key = request.headers["X-Api-Key"] || params[:api_key]`. If client passes `?api_key=secret` in URL query string, Rails production logs will log full URL including secret. CLB-S01:260 DELETE endpoint spec does NOT mention query param support — only header X-Api-Key. Line 121 fallback to `params[:api_key]` is unnecessary and dangerous. Severity по таблице: MEDIUM (Security — credential leak in logs).

- **app/controllers/rooms_controller.rb:29-36** — Compensation delete failure leaves ghost room. Scenario: line 15 create_room("room_abc") → OK. Line 26 @room.save → FAIL (uniqueness). Line 32 delete_room("room_abc") → **Faraday::TimeoutError** (LiveKit не отвечает). Line 33 rescue → logs error, continues. Line 37 render :new, status: 422. Result: LiveKit room exists (not deleted), DB record does NOT exist. Ghost room on LiveKit with no DB tracking. RoomCleanupJob will NOT end this room (no DB record to process). Room will exist until empty_timeout (300s) triggers auto-delete on LiveKit. Severity: MEDIUM (temporary resource leak — 5 minutes max, not permanent). Impact: Wasted LiveKit resources, potential confusion if participant manually navigates to /rooms/room_abc before timeout.

- **test/integration/full_flow_test.rb:247** — Mock `list_rooms` returns `OpenStruct.new(rooms: [])` instead of Array. Expected: `LivekitService.list_rooms` returns `Array<LiveKit::Proto::Room>` (line livekit_service.rb:132 returns `unwrap!(response).rooms`). Actual mock: returns OpenStruct with `.rooms` attribute. This passes tests accidentally due to Ruby quirk: OpenStruct.map(&:name) → nil via method_missing, Set.new(nil) → empty Set, empty Set.include? → false → triggers room.end! (line room_cleanup_job.rb:56-57, Set.new(livekit_rooms.map(&:name))). If LiveKit returns non-empty rooms list, mock will not simulate correct behavior. Severity по таблице: MEDIUM (Mock не соответствует реальному поведению).

- **config/initializers/rack_attack.rb:115-119** — Production Redis failure → Rack::Attack fails open БЕЗ user-visible error. error_handler returns nil → Rack::Attack treats as "no throttle data found" → allows ALL requests (no rate limiting). Scenario: Redis crash during peak traffic → DDoS protection disabled → server overload. User sees NO error (request succeeds), but rate limiting silently disabled. Only visible in logs: `[Rack::Attack] Redis error in ...`. Severity по таблице: MEDIUM (Silent failure — security feature disabled without user notification, но logged для monitoring).

- **app/controllers/rooms_controller.rb:48-50** — Production performance regression: Dir.glob FS I/O on every GET /rooms/:room_name. Line 48-49: `Rails.application.assets&.find_asset("room")` = nil in production (config.assets.compile=false), `File.exist?(...)` = always false (dead code). Only `Dir.glob(Rails.root.join("public", "assets", "room-*.js")).any?` works. **Issue:** Dir.glob scans filesystem on every request, even though Dockerfile:61 ALWAYS precompiles assets (guaranteed to exist). This check is redundant in production and adds FS I/O latency. Severity по таблице: MEDIUM (production performance — unnecessary FS I/O на каждый request, хотя assets гарантированы Dockerfile).

### LOW

- **test/integration/full_flow_test.rb:34** — Teardown calls `@original_env.each` (line 34) which raises NoMethodError if `@original_env` is nil. This happens if setup (line 8-23) raises exception before line 10 initializes `@original_env`. The `ensure` block (line 43) runs even if setup fails, but `@original_env` is nil → `.each` crashes. Likelihood: very low (setup only fails if ENV broken). Impact: test cleanup fails, next test gets dirty ENV state. Severity по таблице: LOW (test isolation edge case).

- **test/integration/full_flow_test.rb:163, 281, 288** — Inconsistent JSON.parse protection. Lines 105-108 verify `response.media_type == "application/json"` before parsing. Lines 163, 281, 288 call `JSON.parse(response.body)` without media_type check. If Rack::Attack returns 429 plain text (rack_attack.rb:77 returns "Too Many Requests\n"), JSON.parse raises JSON::ParserError. Severity по таблице: LOW (test isolation bug, но покрыто teardown clear cache line 45 — unlikely to trigger). **Impact:** Если cache clear fails в teardown, следующий тест может получить throttle → plain text response → JSON.parse crash → confusing test failure.

- **app/controllers/rooms_controller.rb:49** — Dead code in asset existence check. Line 48-53 checks if room.js asset was precompiled. Line 49: `File.exist?(Rails.root.join("public", "assets", "room-*.js").to_s.split("*").first + ".js")` attempts to check fingerprinted asset. String manipulation: `"room-*.js".split("*").first + ".js"` → `"room-.js"` (wildcard removed incorrectly). This checks for file `room-.js` which never exists. Line 49 ALWAYS returns false. Line 50 (Dir.glob) is correct fallback. Severity по таблице: LOW (dead code — не влияет на behaviour, но загромождает логику).

- **test/integration/full_flow_test.rb:256** — Incomplete assertion for ended_at timestamp. Line 253-256 verify room was ended: `assert_equal "ended", stale_room.status` and `assert_not_nil stale_room.ended_at`. Does NOT verify ended_at is RECENT. If RoomCleanupJob sets wrong timestamp (e.g., `room.created_at` instead of `Time.current`), test passes. Severity по таблице: LOW (missing test coverage — не проверяет correctness of timestamp value). **Suggested fix:** `assert_in_delta Time.current, stale_room.ended_at, 5.seconds`.

- **app/views/rooms/show.html.erb:2** — Missing CSS asset precompile check. View loads `<%= stylesheet_link_tag "room" %>` but RoomsController:48-53 checks ONLY `room.js` existence, NOT `room.css`. Scenario: esbuild CSS extraction fails → public/assets/room-abc123.css does NOT exist → stylesheet_link_tag returns 404 → page renders without styles → LiveKit UI broken. Severity по таблице: LOW (unlikely — esbuild CSS extraction very stable, и Dockerfile:61 precompile fails если esbuild fails). **Mitigation:** Add `|| Dir.glob(Rails.root.join("public", "assets", "room-*.css")).any?` to line 50 check.

- **app/controllers/api/rooms_controller.rb:55** — LIVEKIT_WS_URL format not validated. Line 55: `server_url = ENV["LIVEKIT_WS_URL"]&.strip` (only checks `.present?`). RoomsController:58-72 validates format (URI.parse + wss:// check). Inconsistency: API endpoint returns ENV value without validation. Scenario: ENV["LIVEKIT_WS_URL"] = "invalid_url" → API returns `{ "server_url": "invalid_url" }` → client WebSocket connection fails → generic error (hard to debug). Severity по таблице: LOW (caught in development, ENV vars validated in deployment, но inconsistent с RoomsController). **Suggested fix:** Extract URL validation to helper method, reuse in both controllers.

- **config/initializers/rack_attack.rb:21-27** — Over-engineered test cache isolation. Code implements per-worker MemoryStore namespacing for parallel tests, but test_helper.rb:13 shows `parallelize` is DISABLED. Worker isolation not needed. Severity по таблице: LOW (unnecessary complexity — код корректен, но избыточен для текущей конфигурации). **Impact:** Если параллелизация будет включена в будущем, код уже готов (forward compatibility). Not a bug, just over-engineered.

- **test/integration/full_flow_test.rb:50-116** — Integration test does NOT verify React frontend rendering. Test calls POST /api/token and checks JSON response, but does NOT render show.html.erb, does NOT load room.js, does NOT verify React mount. Scenario: room.js syntax error → esbuild minification hides error → production deploy → blank screen. Severity по таблице: LOW (out of CLB-T010 scope — AC:28-32 only require backend integration tests, frontend testing is manual per CLB-S01:625-633). **Note:** E2E frontend testing (Capybara/Selenium) deferred to future task.

## Out-of-scope Issues

> Баги в файлах вне scope задачи. Не блокируют задачу.

- **app/services/livekit_service.rb:64** — [LOW] Thread-local variable leak. `Thread.current[:livekit_room_client]` never cleared. In long-running Puma thread, this is bounded memory leak (num_threads * sizeof(RoomServiceClient)). For S01 low traffic — not critical. Consider adding `reset_instance!` call in test teardown or Puma before_fork hook in S02.

- **app/jobs/room_cleanup_job.rb:38** — [LOW] Edge case in STALE_THRESHOLD query. `created_at < 10.minutes.ago` excludes rooms created EXACTLY 10 minutes ago (should be `<=`). Probability negligible due to microsecond precision, но inconsistent с comment "older than STALE_THRESHOLD".

## Answers

- Q1: **Minitest::Mock keyword argument verification** — Minitest 5.27.0 (Gemfile.lock) supports keyword arguments in `expect` since 5.14+. Line 63 `mock_livekit.expect :create_room, mock_room_data, [ String ], empty_timeout: 300` correctly verifies keyword arg. Verified: test passes and mock.verify succeeds. NO BUG.

- Q4: **SDK response structure** — Mock at line 247 returns `OpenStruct.new(rooms: [])`, but LivekitService:132 returns `unwrap!(response).rooms` which is Array. Mock structure is WRONG but test passes accidentally (see MEDIUM issue above).

- Q8: **SecureRandom stub isolation** — Line 310 uses `SecureRandom.stub :alphanumeric, "duplicate_test" do`. Minitest stub automatically restores after block. No teardown needed. Verified: line 308-315 wrapped in block. NO BUG.

- Q14: **JWT secret length** — Line 20 sets `ENV["LIVEKIT_API_SECRET"] = "test_api_secret_that_is_long_enough_for_jwt"` (45 bytes). JWT HMAC-SHA256 recommends >= 32 bytes. 45 > 32. NO BUG.

- Q16: **ENV restore for empty strings** — Line 37-38 in teardown checks `value == ""` and restores empty string (not delete). LivekitService:44-46 uses `ENV.fetch` which raises KeyError for missing keys but returns "" for empty strings. Teardown correctly distinguishes nil (delete key) vs "" (set to empty). NO BUG.

- Q17: **Parallel tests race condition** — test_helper.rb:13 shows `parallelize` is commented out (disabled). Line 8-12 comment explains why: race conditions in Rack::Attack MemoryStore. NO BUG (parallelize disabled).

- Q42: **Empty string ENV fail-closed** — Api::RoomsController:122 `expected_key = ENV["ROOMS_API_KEY"]`, line 125 `unless expected_key.present?`. If ENV["ROOMS_API_KEY"] = "", then `"".present?` → false → fail-closed (deny). Correct behavior (security). NO BUG.

- Q46: **Timeout.timeout safety** — LivekitService:141-144 uses `Timeout.timeout`. Known issue: Thread.raise can corrupt Faraday connection. HOWEVER: line 75-76 configure Faraday with explicit `open_timeout` and `timeout` (read timeout). `with_timeout` is fallback. Thread-local clients (line 64) limit blast radius. NOT A BUG in this context.

- Q49-Q50: **Lazy creation race condition** — Api::RoomsController:37-50 uses `Room.lock` (SELECT FOR UPDATE) and `livekit.create_room` inside transaction. Two concurrent requests: both acquire lock sequentially, both call `create_room`. SDK doc (livekit_service.rb:83) says create_room is idempotent. LiveKit returns existing room on second call. NO BUG (но см. MEDIUM issue про DB lock held during I/O).

## Acceptance Criteria

| AC | Статус | Файл:строка |
|----|--------|-------------|
| Integration happy path: create room → open join page → get token → verify response | PASS | test/integration/full_flow_test.rb:50-116 |
| Integration room ended: create → end → try join → 404 | PASS | test/integration/full_flow_test.rb:119-137 |
| Integration invalid name: token с пустым name → 422 | PASS | test/integration/full_flow_test.rb:140-192 (includes edge cases: special chars, max length, unicode) |
| Integration rate limiting: 6-й POST /rooms подряд → 429 | PASS | test/integration/full_flow_test.rb:196-220 |
| Integration room cleanup: create room → удалить на LiveKit → запустить RoomCleanupJob → DB status = ended | PASS | test/integration/full_flow_test.rb:223-265 (но с багом в моке MEDIUM) |
| Финальная проверка: `rails test` — 0 failures, 0 errors | PASS | 98 runs, 327 assertions, 0 failures, 0 errors |

## SDK Verification

| Метод | Сигнатура OK | Error handling OK | Mock OK |
|-------|-------------|-------------------|---------|
| LivekitService#create_room | YES (line 63-64: позиционный String + keyword empty_timeout: 300) | YES (line 91-92 rescue Faraday::Error) | YES |
| LivekitService#generate_token | YES (line 76 делегат к real instance, test используется real generate_token для верификации keyword args) | N/A (no external call in test) | YES (hybrid mock) |
| LivekitService#delete_room | YES (line 306: expect delete_room с String аргументом) | YES (line 33-35 rescue Faraday::Error в компенсации) | YES |
| LivekitService#list_rooms | YES (signature без аргументов) | YES (line 58-67 rescue LivekitService::Error, StandardError) | **NO** (возвращает OpenStruct вместо Array — см. MEDIUM issue) |
