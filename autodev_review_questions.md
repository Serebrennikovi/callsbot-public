# Review Questions: CLB-T010

**Generated:** 2026-02-27
**Review Type:** review_v2 (поиск багов — security, SDK correctness, error handling, production readiness)
**Scope:** test/integration/full_flow_test.rb

---

## Questions

### test/integration/full_flow_test.rb (Integration tests)

#### Security & SDK Correctness

- Q1: full_flow_test.rb:63-64 — Тест ожидает вызов `create_room` с `empty_timeout: 300`. SDK reference (docs/5. unsorted/sdk_reference.md:88-90) показывает что метод принимает именованные параметры. Но mock использует `expect` с позиционными и именованными аргументами одновременно: `expect :create_room, mock_room_data, [ String ], empty_timeout: 300`. Верифицирует ли Minitest::Mock корректность именованных параметров? Или этот тест пропустит ситуацию если код передаст `empty_timeout: 600`?

- Q2: full_flow_test.rb:49 — Комментарий говорит "use REAL generate_token" для проверки `room_admin: false` и JWT signature. Но LivekitService#generate_token (app/services/livekit_service.rb:101) имеет параметр `room_admin: false` с дефолтом. Если тест вызовет метод БЕЗ указания `room_admin:`, он всё равно получит false. Как тест гарантирует, что production код ЯВНО передаёт `room_admin: false` а не полагается на дефолт?

- Q3: full_flow_test.rb:186 — Тест проверяет что `"Пользователь"` (кириллица) возвращает 200 OK. Но не проверяет РЕАЛЬНЫЙ вызов SDK. NAME_REGEX в Api::RoomsController:15 разрешает `\p{L}` (Unicode letters). Но SDK LiveKit (sdk_reference.md:103) генерирует JWT с полем `name`. Есть ли ограничения на Unicode в LiveKit JWT? Пропустит ли LiveKit кириллицу или выбросит encoding error при подключении клиента?

- Q4: full_flow_test.rb:276-289 — Тест DELETE idempotency использует `headers: { "X-Api-Key" => "test_rooms_api_key" }`. Api::RoomsController#destroy (app/controllers/api/rooms_controller.rb:120-134) проверяет API key через `ActiveSupport::SecurityUtils.secure_compare`. Но тест НЕ проверяет что происходит при НЕПРАВИЛЬНОМ ключе. Есть ли тест для случая unauthorized DELETE? Что вернёт endpoint: 401 или 403?

#### Production Readiness & Environment

- Q5: full_flow_test.rb:18-22 — Setup устанавливает ENV переменные для LiveKit. Dockerfile (Dockerfile:8) использует Ruby 3.2.10. Gemfile (Gemfile:25) требует `livekit-server-sdk ~> 0.9`. SDK reference (sdk_reference.md:12) указывает минимум Ruby >= 2.6.0. Но Dockerfile.dev (Dockerfile.dev:1) использует `ruby:3.2.10-slim`. Совпадает ли версия Ruby между dev и production? Если в dev 3.2.10, а в production 3.2.9 — может ли это вызвать несовместимость?

- Q6: full_flow_test.rb:107 — Тест проверяет `response.media_type` перед JSON.parse. RoomsController#show (app/controllers/rooms_controller.rb:58-73) валидирует и strip'ит `ENV["LIVEKIT_WS_URL"]`. Но что происходит если в production ENV переменная установлена но пустая строка (`LIVEKIT_WS_URL=""`)? Метод `&.strip` вернёт `""`, проверка `.present?` вернёт false, raise LivekitService::Error. Но тест использует `ENV["LIVEKIT_WS_URL"] = "wss://test.livekit.cloud"` (непустая строка). Есть ли тест для случая `ENV["LIVEKIT_WS_URL"] = "   "` (только пробелы)?

- Q7: Dockerfile:34 — Production использует Node.js 20.18.1 установленный через node-build. package.json (package.json:11) требует `esbuild ^0.19.0`. Но Dockerfile.dev (Dockerfile.dev:13-15) устанавливает Node через `setup_20.x` (текущая 20.x версия). Если в dev установится Node 20.20.0, а в production 20.18.1 — может ли это вызвать различия в поведении esbuild? Есть ли гарантия что esbuild 0.19 совместим с обеими версиями Node?

- Q8: full_flow_test.rb:45 — Teardown использует `ensure` блок для очистки Rack::Attack cache. config/initializers/rack_attack.rb:26 создаёт отдельный MemoryStore для каждого test worker'а с namespace `"rack_attack_test_worker_#{worker_id}"`. Но в production (rack_attack.rb:109-120) используется RedisCacheStore с отдельной БД (DB 1). Если в production Redis недоступен при старте, Rack::Attack.cache.store.clear вызовет exception? Или error_handler (rack_attack.rb:115-119) перехватит?

#### Database & Performance

- Q9: schema.rb:24 — Есть индекс `index_rooms_on_room_name` (unique). Api::RoomsController#token (app/controllers/api/rooms_controller.rb:39) делает `Room.lock.find_by(room_name: params[:room_name])`. Это SELECT ... FOR UPDATE WHERE room_name = ?. Postgres использует индекс для WHERE или делает full table scan? Если индекс НЕ используется для lock — каждый токен запрос будет lock'ать всю таблицу.

- Q10: full_flow_test.rb:233 — Тест создаёт stale_room и устанавливает `created_at: 15.minutes.ago` через `update_column`. RoomCleanupJob (app/jobs/room_cleanup_job.rb:38) фильтрует `where("created_at < ?", STALE_THRESHOLD.ago)`. Есть ли индекс на `created_at`? schema.rb (db/schema.rb) показывает только индекс на `room_name`. Если таблица содержит 10000 ended rooms — каждый запуск job сделает full table scan?

- Q11: full_flow_test.rb:247 — Mock возвращает `OpenStruct.new(rooms: [])` (пустой массив). RoomCleanupJob:56-57 вызывает `livekit_rooms.map(&:name)`. Но SDK reference (sdk_reference.md:131-132) показывает что `list_rooms` возвращает Twirp response с `.data.rooms` (не просто `.rooms`). LivekitService#list_rooms (app/services/livekit_service.rb:131-132) вызывает `unwrap!(response).rooms`. Если LiveKit вернёт `response.data = nil` (вместо пустого массива) — что произойдёт? unwrap! вернёт nil, `.rooms` вызовет NoMethodError?

#### Error Handling

- Q12: full_flow_test.rb:66-77 — Hybrid mock подменяет `create_room` но оставляет `generate_token` реальным. LivekitService#generate_token (app/services/livekit_service.rb:101-114) НЕ вызывает внешние API — только генерирует JWT локально. Но что если `@api_secret` в тесте короче 32 байт? JWT библиотека (HS256) требует минимум 256 бит (32 байта) для HMAC. Тест использует `"test_api_secret_that_is_long_enough_for_jwt"` (43 символа). Если production ENV["LIVEKIT_API_SECRET"] = "short" (5 символов) — что произойдёт: JWT библиотека raise exception или создаст слабый токен?

- Q13: full_flow_test.rb:32 — Тест использует `begin...ensure` для teardown и проверяет три варианта ENV restore: nil (delete), "" (пустая строка), value (restore). LivekitService#initialize (app/services/livekit_service.rb:44-46) использует `ENV.fetch` который raise KeyError если ключ отсутствует. Но что если между тестами ENV["LIVEKIT_API_KEY"] установлена в nil? `ENV.delete("LIVEKIT_API_KEY")` удалит ключ, следующий тест вызовет `LivekitService.instance` и получит KeyError. Есть ли guard для этого case?

- Q14: RoomCleanupJob (app/jobs/room_cleanup_job.rb:77-81) использует Redis SET NX EX для distributed lock. Но acquire_lock (room_cleanup_job.rb:73-82) возвращает `true` в test environment (line 74). Это значит в parallel тестах ДВА worker'а могут одновременно запустить RoomCleanupJob.perform_now без блокировки. Если оба worker'а обрабатывают одну и ту же stale room — Room#end! (app/models/room.rb:24-40) использует `update_all` с WHERE condition. Это атомарно, но оба worker'а вызовут end! дважды. Логирование (room_cleanup_job.rb:50) произойдёт дважды для одной room. Это ожидаемое поведение для тестов?

- Q15: full_flow_test.rb:306-307 — Тест ожидает что после DB save failure LiveKit room будет удалена (compensation). Mock ожидает `delete_room` вызов. Но RoomsController#create (app/controllers/rooms_controller.rb:31-35) оборачивает compensation в rescue блок который ловит `LivekitService::Error, ::Faraday::Error`. Если delete_room выбросит ДРУГУЮ exception (например StandardError или Timeout::Error) — exception пробросится наружу и тест упадёт. Достаточно ли этого rescue для production? Или нужен fallback на StandardError?

### Cross-file (Integration между компонентами)

- Q16: Api::RoomsController (app/controllers/api/rooms_controller.rb:4) наследует ApplicationController. ApplicationController (app/controllers/application_controller.rb:3) устанавливает `allow_browser versions: :modern`. Но Api::RoomsController:6-7 переопределяет на `allow_browser versions: :all`. routes.rb (config/routes.rb:12-16) определяет API namespace с `only: [:destroy]` и member action `:token`. Означает ли это что POST /api/rooms/:room_name/token доступен для старых браузеров (IE11)? Или Rails routing требует чтобы controller был в API namespace для применения `versions: :all`?

- Q17: ApplicationController (app/controllers/application_controller.rb:8-16) устанавливает SameSite=Strict для session cookies. Api::RoomsController (app/controllers/api/rooms_controller.rb:9) использует `protect_from_forgery with: :null_session` (отключает CSRF для JSON API). Но комментарий в ApplicationController:6-7 говорит "This prevents CSRF attacks on JSON API endpoints". Если клиент делает fetch() с credentials: 'include' из другого домена (cross-origin) — SameSite=Strict заблокирует cookie. Но API endpoint НЕ требует cookie (null_session). Означает ли это что SameSite=Strict защищает только HTML endpoints (RoomsController) а не API endpoints?

- Q18: rooms/show.html.erb (app/views/rooms/show.html.erb:6) устанавливает `<meta name="turbo-visit-control" content="reload">`. room.js (app/javascript/entrypoints/room.js:175-180) комментарий говорит что Turbo NEVER fires events потому что всегда full page reload. Но что если пользователь нажмёт browser back button из другой страницы НАЗАД на /rooms/:room_name? Turbo cache может восстановить DOM с `data-initialized="true"` но без React root. room.js:103-105 проверяет `currentRoot !== null` чтобы предотвратить blank screen. Но если currentRoot === null (после cleanup) а container.dataset.initialized === 'true' — код пропустит инициализацию и вернёт blank screen. Правильна ли логика на line 103?

### Production Deployment Path

- Q19: Dockerfile (Dockerfile:61) запускает `SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile` для production. package.json (package.json:5) определяет build script с `--minify --format=iife --outdir=app/assets/builds`. Но RoomsController#show (app/controllers/rooms_controller.rb:48-53) проверяет наличие precompiled asset через `Rails.application.assets&.find_asset("room")` ИЛИ `Dir.glob(Rails.root.join("public", "assets", "room-*.js"))`. В production режиме (config.assets.compile=false) Rails.application.assets будет nil. Значит проверка полагается только на Dir.glob. Но что если assets:precompile создал файл `room-abc123.js` в `app/assets/builds/` а НЕ скопировал в `public/assets/`? Sprockets копирует в public при precompile? Или нужен дополнительный шаг?

- Q20: Dockerfile (Dockerfile:46) устанавливает npm packages через `npm ci` с package-lock.json. Но Dockerfile.dev (Dockerfile.dev:23) использует `npm install` БЕЗ --frozen-lockfile. Если разработчик добавит новый пакет через `npm install livekit-client@^2.5.0` в dev — package-lock.json обновится до 2.5.x. Затем production build через `npm ci` установит 2.5.x. Но если в Gemfile есть ограничение на версию SDK — несоответствие версий между Ruby SDK (livekit-server-sdk 0.9) и JS SDK (livekit-client 2.5) может вызвать протокольную несовместимость. Есть ли CI проверка совместимости версий?

- Q21: rack_attack.rb (config/initializers/rack_attack.rb:108) использует regex `sub(%r{(/\d+)?$}, "/1")` для замены DB номера на `/1`. Если `ENV["REDIS_URL"] = "redis://host:6379"` (БЕЗ trailing slash) — regex заменит на `redis://host:6379/1`. Но если `ENV["REDIS_URL"] = "redis://host:6379/"` (С trailing slash) — regex заменит `/` на `/1` → `redis://host:6379/1`. Оба варианта корректны. Но что если `ENV["REDIS_URL"] = "redis://host:6379/0/"` (DB 0 с trailing slash)? Regex заменит `/0/` на `/1` → `redis://host:6379/1/` (ДВОЙНОЙ slash). Redis client распарсит как `redis://host:6379/1/` или выбросит URI parse error?

- Q22: RoomCleanupJob (app/jobs/room_cleanup_job.rb:90-96) использует Lua script для atomic lock release. Sidekiq default queue adapter в Rails (config/application.rb) — `:async` (in-memory, не persisted). Но CLB-S01 требует Sidekiq с Redis. Если в production НЕ настроен `config.active_job.queue_adapter = :sidekiq` — job будет запускаться через AsyncAdapter (который НЕ поддерживает Redis locks). acquire_lock вернёт true (потому что Redis доступен), но job execution будет в memory thread pool. При restart сервера — все in-flight jobs потеряются. Есть ли проверка в initializer что queue_adapter === :sidekiq в production?

---

## Summary

**Total questions:** 22

**Categories:**
- Security & SDK Correctness: 4 questions (Q1-Q4)
- Production Readiness & Environment: 4 questions (Q5-Q8)
- Database & Performance: 3 questions (Q9-Q11)
- Error Handling: 4 questions (Q12-Q15)
- Cross-file Integration: 3 questions (Q16-Q18)
- Production Deployment Path: 4 questions (Q19-Q22)

**Key risks identified for verification:**
1. SDK mock может не верифицировать именованные параметры корректно (Q1, Q2)
2. Unicode в LiveKit JWT может вызвать encoding errors (Q3)
3. Версии Ruby/Node между dev и production могут различаться (Q5, Q7)
4. Отсутствие индексов на `created_at` для cleanup job (Q10)
5. Weak JWT secret не проверяется (Q12)
6. Race conditions в parallel тестах для cleanup job (Q14)
7. Assets precompile path может быть некорректным для production (Q19)
8. Queue adapter может быть async вместо sidekiq (Q22)
