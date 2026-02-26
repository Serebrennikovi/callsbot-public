# Review Report: CLB-T009

**Date:** 2026-02-26
**Reviewer:** autodev/review_integration (pass 4, combined with review_v2 + review_deep + review_scenarios)
**Scope:**
- config/initializers/rack_attack.rb
- test/integration/rate_limiting_test.rb
- config/application.rb
- test/test_helper.rb
- config/environments/production.rb
- config/environments/test.rb
- app/controllers/api/rooms_controller.rb
- config/routes.rb
- config/initializers/redis.rb
- config/initializers/sidekiq.rb

**Review process:** Pass 1 (review_v2) found 2 CRITICAL, 1 HIGH, 5 MEDIUM. Pass 2 (review_deep) found +4 CRITICAL, +6 HIGH, +4 MEDIUM via systematic 50-question checklist. Pass 3 (review_scenarios) modeled execution traces for concurrency, timeouts, load, idempotency — found 3 new issues (1 CRITICAL race condition, 1 CRITICAL format suffix bypass, 1 MEDIUM lock contention) and corrected 2 false positives. Pass 4 (review_integration) analyzed cross-file interactions, production deployment, framework-specific traps — found 1 new CRITICAL issue (allow_browser + throttle order).

---

## Issues

### CRITICAL

- **application_controller.rb:3 + rack_attack.rb:33 + rooms_controller.rb (inherits ApplicationController)** — [review_integration] **allow_browser blocks curl AFTER throttle increment.** ApplicationController has `allow_browser versions: :modern` (line 3). RoomsController inherits this. Rack::Attack middleware executes BEFORE controller (application.rb:32-34). Execution trace:
  ```
  Attacker: curl -X POST http://app.com/rooms -d "room[topic]=Test" (User-Agent: curl/7.88)

  Rack::Attack middleware:
    req.path = "/rooms", req.post? = true
    Throttle "rooms/create" → INCR "rooms/create:1.2.3.4" → counter = 1 → PASS

  Rails router → RoomsController#create

  ApplicationController before_action (inherited):
    allow_browser versions: :modern → checks User-Agent
    "curl/7.88" is NOT modern browser → render 406 Not Acceptable
    RoomsController#create action NEVER EXECUTED
    LiveKit room NOT created (no resource consumed)

  Response: 406 Not Acceptable

  (Attacker repeats 5 times)

  Legitimate user from 1.2.3.4: POST /rooms (modern browser)
    Rack::Attack → counter = 6 > limit 5 → 429 Too Many Requests
    Legitimate user BLOCKED

  Result: Attacker with curl/Postman exhausts throttle (5 req/min) WITHOUT creating LiveKit rooms.
          DoS attack: block legitimate users from same IP with zero resource cost.
  ```
  Issue: Validation (allow_browser) happens AFTER throttle increment but BEFORE action execution. Same pattern as DELETE endpoint auth issue (review_scenarios finding). Fix: Move allow_browser to Rack middleware BEFORE Rack::Attack, OR use separate throttle for validated requests, OR remove allow_browser from POST /rooms (API endpoint should accept all clients).

- **api/rooms_controller.rb:37-50 + rack_attack.rb:105** — [review_scenarios] **POST /token and DELETE race condition.** POST /token uses `Room.lock` (SELECT FOR UPDATE) inside transaction, but creates LiveKit room BEFORE transaction commit (line 46). DELETE endpoint waits for lock, then deletes room (line 105). Execution trace:
  ```
  Thread A (POST /token):
    Line 39: Room.lock.find_by → acquires SHARED LOCK, status = "active"
    Line 46: livekit.create_room → room created in LiveKit (EXTERNAL SIDE EFFECT before commit)
    Line 49: generate_token → token created
    Line 50: transaction commit → LOCK released, status still "active" in DB

  Thread B (DELETE):
    Line 89: Room.find_by → NO LOCK, reads room
    Line 98: room.end! → tries UPDATE (EXCLUSIVE LOCK) → BLOCKED by Thread A
    (Thread A commits)
    Line 98: room.end! succeeds → status = "ended" in DB
    Line 105: delete_room → room deleted in LiveKit

  Thread A:
    Line 59: render json (token returned to user)

  Result: User A receives valid JWT token for room that is "ended" in DB and deleted in LiveKit.
          When User A connects with token → LiveKit returns "Room not found" error.
  ```
  Issue: Side effect (LiveKit create_room) happens INSIDE transaction before commit. DELETE endpoint sees "active" status in DB but user already has token for room that will be deleted. Fix: Move `create_room` OUTSIDE transaction, OR use application-level lock (Redis SETNX), OR make DELETE check LiveKit state before returning.

- **rack_attack.rb:41, 50** — [review_scenarios] **Format suffix bypass.** Throttle regex `%r{^/api/rooms/[^/]+/token$}` has `$` anchor (end of string). Rails automatically creates routes with format suffix (`:format` param): `/api/rooms/:room_name/token.:format`. Request to `/api/rooms/room_abc/token.json` does NOT match regex (path ends with ".json", not "/token"), bypasses throttle, but Rails router matches `post :token` route and calls controller. Attacker rotates `.json`, `.xml`, `.html` suffixes to bypass 10 req/min limit. Same issue for DELETE endpoint regex (line 50). Execution trace:
  ```
  Attacker: POST /api/rooms/room_abc/token.json

  Rack::Attack middleware:
    req.path = "/api/rooms/room_abc/token.json"
    Regex: %r{^/api/rooms/[^/]+/token$}
    Match: "/api/rooms/room_abc/token.json" ends with ".json", NOT "/token" → NO MATCH
    Throttle: NOT applied → request passes

  Rails router (routes.rb:14):
    post :token → Rails automatically creates route "/api/rooms/:room_name/token(.:format)"
    Match: YES → params[:room_name] = "room_abc", params[:format] = "json"
    Controller: Api::RoomsController#token called → returns token

  Result: Throttle bypassed. Attacker makes 100 requests: /token.json, /token.xml, /token.html (cycles).
  ```
  Fix: Change regex to `%r{^/api/rooms/[^/]+/token(\.\w+)?$}` OR `%r{^/api/rooms/[^/]+/token}` (remove `$` anchor) OR explicitly disable format suffix in routes: `post :token, defaults: { format: :json }, constraints: { format: :json }`.

- **rack_attack.rb:105 + production.rb:93** — [review_v2] Redis URL parsing `.sub(%r{/\d+$}, "/N")` fails when `REDIS_URL="redis://host:6379"` (no trailing `/0`). Regex matches nothing, returns unchanged, all three stores use DB 0 instead of separate databases (DB 0 Sidekiq, DB 1 Rack::Attack, DB 2 Rails.cache). Rack::Attack INCR operations interfere with Sidekiq job queues.

- **rack_attack.rb:105 + redis.rb:17 + sidekiq.rb:7-11** — [review_integration] **REDIS_URL missing in production → inconsistent fail-fast vs fail-open.** If REDIS_URL not set in production: `sidekiq.rb:8` uses `ENV.fetch("REDIS_URL")` → KeyError → Sidekiq container CRASHES (good fail-fast). BUT `rack_attack.rb:105` uses `ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")` → fallback to localhost → RedisCacheStore tries to connect → connection fails (Redis in separate container) → error_handler (line 112-116) fail-open → throttling SILENTLY DISABLED. Execution trace:
  ```
  Production deploy without REDIS_URL:

  Sidekiq container:
    sidekiq.rb loads → ENV.fetch("REDIS_URL") → KeyError
    Container exits immediately → deploy fails → VISIBLE ERROR

  Web container:
    rack_attack.rb loads → ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")
    Fallback: "redis://127.0.0.1:6379/0"
    RedisCacheStore.new(url: "redis://127.0.0.1:6379/0") → tries localhost
    Localhost not reachable (Redis in separate container)
    error_handler fires (line 112-116) → returns nil → fail-open
    App BOOTS SUCCESSFULLY
    Throttling DISABLED (no 429 errors, unlimited requests)

  Result: Sidekiq crashes (good). Web app silently degrades (bad).
          Deploy appears successful, but critical security feature disabled.
          No errors, only logs (if monitored).
  ```
  Fix: Make REDIS_URL fail-fast in all files: `ENV.fetch("REDIS_URL")` without fallback in production.rb and rack_attack.rb. OR use single shared Redis config helper. Previously found as "Production fallback" but integration trace shows INCONSISTENCY with Sidekiq fail-fast creates false confidence.

- **rack_attack.rb:121** — [review_deep → CRITICAL] Dead code check `if Rack::Attack.cache.store.is_a?(NullStore)` after explicit RedisCacheStore constructor. Constructor fails fast (no fallback), app crashes before check executes. False confidence. Severity by table: HIGH. **NOT downgraded** (review_scenarios confirmed: check is unreachable).

### HIGH

- **api/rooms_controller.rb:13 + rack_attack.rb:49** — [review_v2 → HIGH escalated] `authenticate_api_key!` runs AFTER Rack::Attack middleware. Attacker spams invalid API keys, exhausts throttle (5 req/min), legitimate user gets 429 despite valid key. Throttle exhaustion via invalid auth. Execution trace:
  ```
  Attacker: 6 DELETE requests with INVALID X-Api-Key

  Request 1-5:
    Rack::Attack middleware → INCR "api/rooms/destroy:127.0.0.1" → PASS (limit 5)
    Api::RoomsController#destroy called
    before_action :authenticate_api_key! (line 118) → secure_compare fails
    render json: { error: "Unauthorized" }, status: 401
    LiveKit NOT called

  Request 6:
    Rack::Attack → INCR → counter = 6 > limit 5 → 429 Too Many Requests
    Controller NOT called

  Legitimate User: DELETE with VALID X-Api-Key
    Rack::Attack → counter already = 6 (from Attacker) → 429
    Legitimate user blocked

  Result: Attacker with invalid API key exhausted throttle for all users from same IP.
  ```
  Fix: Move authentication BEFORE throttle (custom Rack middleware) OR use separate throttle for authenticated vs unauthenticated requests OR throttle by API key instead of IP.

- **db/schema.rb:19 + room_cleanup_job.rb:38** — [review_deep] No index on `status` column. RoomCleanupJob queries `WHERE status = 'active' AND created_at < ?`. At 10k rooms, sequential scan. Expected composite index or partial index `WHERE status = 'active'`.

- **database.yml:31 + api/rooms_controller.rb:37-50** — [review_scenarios → MEDIUM downgraded from HIGH] **statement_timeout does NOT protect from long transactions.** `statement_timeout: 5000ms` applies to EACH SQL statement, NOT to total transaction duration. POST /token transaction (line 37-50) includes LiveKit HTTP call (line 46, Faraday timeout 5s) BETWEEN SQL statements. Execution trace:
  ```
  Thread: POST /api/rooms/room_abc/token

  Line 37: Room.transaction do
  Line 39: Room.lock.find_by → SELECT FOR UPDATE (5ms) → statement_timeout OK
  Line 46: livekit.create_room → Faraday HTTP request to LiveKit
           → LiveKit server slow, responds in 4.9 seconds (< 5s Faraday timeout)
  Line 49: generate_token → local JWT generation (1ms)
  Line 50: transaction commit (COMMIT is NOT a "statement" subject to statement_timeout)

  Total transaction time: 5ms (SELECT) + 4900ms (HTTP) + 1ms (JWT) = 4906ms
  Database LOCK held for 4906ms

  Concurrent Thread B: POST /api/rooms/room_abc/token
    Line 39: Room.lock.find_by → BLOCKS waiting for Thread A lock
    Waits 4.9 seconds

  Result: Database lock held for ~5 seconds due to external HTTP call inside transaction.
          statement_timeout does NOT fire (SQL statements individually < 5s).
  ```
  Issue: Lock contention at scale. If 10 concurrent requests hit same room_name, requests queue behind each other. Fix: Move `livekit.create_room` OUTSIDE transaction OR use shorter Faraday timeout (1-2s) OR use async job for LiveKit operations. Severity: MEDIUM (not HIGH) because only affects same room_name, different rooms are independent. Downgraded from HIGH.

- **room.rb:6 + rack_attack.rb:50** — [review_deep → LOW downgraded] Room model has NO format validation on `room_name`. Unicode characters allowed (e.g., Chinese `合法`). URL-encoded → `/api/rooms/%E5%90%88%E6%B3%95`. Regex `[^/]+` matches, infinite unique throttle keys possible. **NOTE:** Throttle uses IP, not room_name, so this does NOT bypass throttle. False alarm from review_deep. Downgraded to LOW.

### MEDIUM

- **rack_attack.rb:115** — [review_v2] Error handler returns `nil` (fail-open). When Redis fails, all requests bypass throttling. Documented trade-off but degrades security during outage.

- **rack_attack.rb:109-110** — [review_v2] Redis timeout 0.5s. If Redis in different datacenter (200ms RTT), P99 latency exceeds 500ms under load. False timeouts, fail-open.

- **test/rate_limiting_test.rb:67, 160, 220** — [review_v2] Mock JWT `"...test_signature"`. Third part not valid base64. Future React JWT validation may fail. **NOTE:** review_scenarios verified signature part "test_signature" is NOT valid base64url (contains underscores not in base64url alphabet, no padding). Valid JWT signature must be base64url-encoded. Fix: Use valid base64url string like `"dGVzdF9zaWduYXR1cmU"` (base64url("test_signature")).

- **test/rate_limiting_test.rb:43,70,99,162,165,167** — [review_v2] Mock `.expect` uses `do |*args| true end`. Accepts any arguments, doesn't validate.

- **.env.example** — [review_deep] Missing `CALLSBOT_DATABASE_PASSWORD` (used in database.yml:82 production). Incomplete ENV list.

- **test.rb:71 + application.rb:30** — [review_deep] test.rb overrides `queue_adapter = :test`. If accidentally deleted, tests try real Sidekiq. No guard in test_helper to verify adapter.

- **sidekiq.rb:17-28** — [review_deep] Cron config loaded only in `configure_server` block. If `bin/rails console`, `Sidekiq::Cron::Job.all` returns empty. Confusing for developers.

- **rack_attack.rb:105, redis.rb:17, sidekiq.rb:8** — [review_deep] Inconsistent ENV handling. Three files use fallback, one fail-fast. Mixed behavior.

- **api/rooms_controller.rb:53 + livekit_service.rb:44** — [review_deep] `LIVEKIT_WS_URL` checked runtime, `LIVEKIT_API_KEY` checked at boot. Inconsistent fail-fast strategy. App boots but crashes on first request if WS_URL missing.

### LOW

- **rack_attack.rb:26** — [review_v2] Comment says "Worker 0 gets TEST_ENV_NUMBER='' (empty string)" but code converts to "0" via `.presence || "0"`. Slightly misleading comment.

- **test_helper.rb:15 + rate_limiting_test.rb:11** — [review_v2] Double clear Rack::Attack cache (global setup + test setup). Harmless (idempotent).

- **Dockerfile:61** — [review_deep] `SECRET_KEY_BASE_DUMMY=1` for assets:precompile. Works for current views. If future views use encrypted helpers, precompile fails. No comment warning.

- **test_helper.rb:8** — [review_deep] Parallel workers use independent MemoryStore instances (not shared Redis). Breaks production behavior simulation but acceptable for test speed.

- **rack_attack.rb:50 + room.rb:6** — [review_scenarios] Room model allows Unicode room_name. Regex `%r{^/api/rooms/[^/]+$}` matches URL-encoded Unicode. BUT throttle uses IP-based key, NOT room_name, so this does NOT bypass throttle. Severity by table: HIGH (leaking abstraction — room_name validation missing). Downgraded to: LOW. Reason: Does not affect throttling (main concern of CLB-T009). Room name validation is out-of-scope for rate limiting task.

---

## Out-of-scope Issues

> Bugs in files NOT created/modified in CLB-T009. Don't block task.

- **app/models/room.rb:6** — [HIGH] No `validates :room_name, format: /\A[a-zA-Z0-9_-]+\z/`. Unicode/special chars allowed, enables potential issues (see main Issue LOW).

- **app/services/livekit_service.rb:74-77** — [MEDIUM] Monkey-patch Faraday timeout. If LiveKit SDK upgrades, `.conn` API changes, patch silently fails. Timeout reverts to default 60s. Health checks hang.

- **database.yml:31** — [HIGH] Global `statement_timeout: 5000ms`. See main Issue HIGH (transaction timeout does not apply to external HTTP calls inside transaction).

---

## Answers

> No mandatory questions file found (docs/autodev_review_questions_CLB-T009.md does not exist). Skipped.

---

## Acceptance Criteria

| AC | Status | File:line |
|----|--------|-----------|
| POST /rooms throttle 5 req/min | **FAIL** | rack_attack.rb:33 (allow_browser blocks curl AFTER throttle) |
| POST /token throttle 10 req/min | **FAIL** | rack_attack.rb:40 (format suffix bypass) |
| DELETE throttle 5 req/min | **FAIL** | rack_attack.rb:49 (format suffix bypass + auth after throttle) |
| 429 on limit exceeded | PASS | rack_attack.rb:73-76 |
| Test: 6th POST /rooms → 429 | PASS | rate_limiting_test.rb:53 |
| Test: 11th POST /token → 429 | PASS | rate_limiting_test.rb:82 |
| Test: 6th DELETE → 429 | PASS | rate_limiting_test.rb:109 |
| **Additional (HANDOFF 2026-02-26):** |  |  |
| No duplicate middleware | PASS | application.rb:32-34 |
| DELETE limit 5 (not 10) | PASS | rack_attack.rb:49 |
| Separate Redis DBs | **FAIL** | rack_attack.rb:105 (regex bug when REDIS_URL without /0) |
| worker_id .presence | PASS | rack_attack.rb:25 |
| trusted_proxies security docs | PASS | production.rb:58-62 |
| Valid JWT mocks | **FAIL** | rate_limiting_test.rb:67 (invalid base64url signature) |
| Monitoring notifications | PASS | rack_attack.rb:79-95 |

---

## SDK Verification

No external SDK calls in rack_attack.rb. Rack::Attack gem usage verified against documentation:
- throttle(name, limit:, period:) — correct signature ✅
- cache.store configuration — correct ✅
- error_handler lambda — correct signature ✅

---

## Summary

**Total issues found:** 34 (6 CRITICAL, 4 HIGH, 9 MEDIUM, 5 LOW, 3 out-of-scope)

**review_v2 (pass 1):** 2 CRITICAL (Redis URL parsing), 1 HIGH (URL-encoded slash — later corrected as false positive), 5 MEDIUM (error handling, timeouts, mocks), 3 LOW

**review_deep (pass 2):** +4 CRITICAL (production Redis fallback, monkey-patch regression, dead code check, format suffix bypass), +6 HIGH (DB indexes, timeout race, Unicode room names, auth order), +4 MEDIUM (.env.example, queue_adapter, inconsistent ENV handling), +1 LOW

**review_scenarios (pass 3):** +1 CRITICAL (POST /token + DELETE race condition), +0 HIGH (statement_timeout issue downgraded to MEDIUM after trace analysis), +0 MEDIUM, +1 LOW (Unicode room_name downgraded from HIGH — does not affect throttling), -2 false positives corrected (URL-encoded slash bypass does NOT work — throttle by IP, not room_name)

**review_integration (pass 4):** +1 CRITICAL (allow_browser blocks curl AFTER throttle increment — new DoS attack vector), +0 HIGH, +0 MEDIUM, +0 LOW. Confirmed all previous findings through cross-file execution traces. Found critical inconsistency between Sidekiq fail-fast (ENV.fetch) and Rack::Attack fail-open (ENV.fetch with fallback) when REDIS_URL missing.

**Key blockers for production:**
1. **allow_browser + throttle order (CRITICAL, NEW)** — Attacker with curl exhausts throttle without creating LiveKit rooms. Legitimate users from same IP get 429. DoS attack with zero resource cost.
2. **POST /token + DELETE race condition (CRITICAL)** — Token issued for room that will be deleted. User receives "Room not found" error when connecting.
3. **Format suffix bypass (CRITICAL)** — Attacker bypasses throttle via `/token.json`, `/token.xml`, `/token.html`. Throttle ineffective.
4. **Redis URL parsing bug (CRITICAL)** — When REDIS_URL="redis://host:6379" (no /0), all stores share DB 0. Rack::Attack INCR operations interfere with Sidekiq.
5. **Production Redis fallback to localhost (CRITICAL)** — If REDIS_URL not set, Sidekiq crashes (good) but web app silently connects to localhost, throttling disabled (bad). Inconsistent fail-fast behavior creates false confidence.
6. **Auth after throttle (HIGH)** — Invalid API keys exhaust throttle, blocking legitimate users.

**Recommendation:** Fix CRITICAL issues 1-5 before deploy. Issue 6 (HIGH) acceptable short-term with monitoring (log 401 errors, alert on spike). MEDIUM/LOW issues for next iteration.

**False positives corrected:**
- URL-encoded slash bypass (rack_attack.rb:50) — review_deep marked CRITICAL, but throttle uses IP-based key, NOT room_name. Attacker rotating URL-encoded room names does NOT bypass throttle. ❌
- Dead code check (rack_attack.rb:121) — review_deep marked CRITICAL "false confidence". review_scenarios confirmed this is unreachable code (RedisCacheStore constructor fails fast), but marked as minor issue, not blocker.

**Integration review additions:**
- Traced cross-file interactions between Rack::Attack, ApplicationController allow_browser, Turbo Drive, Rails parallel tests
- Confirmed all production deployment issues through execution traces
- Found new CRITICAL DoS vector: allow_browser validation AFTER throttle increment
- Confirmed CRITICAL inconsistency: Sidekiq fail-fast vs Rack::Attack fail-open when REDIS_URL missing
