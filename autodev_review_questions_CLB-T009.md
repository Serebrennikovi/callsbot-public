# Review Questions: CLB-T009 (review_integration)

**Generated:** 2026-02-26
**Review Type:** review_integration (cross-file interactions and production deployment)
**Scope:** config/initializers/rack_attack.rb, test/integration/rate_limiting_test.rb, config/application.rb, test/test_helper.rb, config/environments/production.rb, config/environments/test.rb, app/controllers/api/rooms_controller.rb, config/routes.rb, config/initializers/redis.rb, config/initializers/sidekiq.rb

---

## Questions

### rack_attack.rb + application.rb (Middleware Stack)

- Q1: application.rb:32-34 коммент говорит "Rack::Attack middleware is auto-loaded by rack-attack gem's Railtie" и "No need to manually add it here". Проверь rack-attack gem (Gemfile:31 version ~> 6.7): в каком порядке Railtie вставляет Rack::Attack middleware относительно ActionDispatch::Session, protect_from_forgery, ApplicationController before_action?
- Q2: rack_attack.rb загружается как initializer (config/initializers/*). Rails initializers выполняются ПОСЛЕ загрузки middleware stack. Что произойдёт с запросами, которые придут между моментом когда Rack::Attack middleware вставлен в stack (через Railtie) и моментом когда rack_attack.rb initializer присваивает Rack::Attack.cache.store? Будет ли Rack::Attack.cache.store nil при первом запросе?
- Q3: Rack::Attack.cache.store присваивается в rack_attack.rb:26 (test) и rack_attack.rb:106 (production). Rack::Attack middleware выполняется ДО контроллера. application_controller.rb:8 — before_action :set_samesite_cookie_policy. Может ли Rack::Attack читать cookies установленные в before_action (которые выполняются ПОСЛЕ middleware)?

### rack_attack.rb + production.rb (Redis DB Separation)

- Q4: production.rb:93 — `redis_cache_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0").sub(%r{/\d+$}, "/2")`. rack_attack.rb:105 использует `.sub(%r{/\d+$}, "/1")`. Проверь regex: если `REDIS_URL="redis://host:6379"` (БЕЗ `/0` в конце) — матчится ли regex `%r{/\d+$}`? Что вернёт `.sub` если regex не матчится?
- Q5: production.rb:93 и rack_attack.rb:105 используют regex substitution для database номера. Если REDIS_URL содержит query parameters (`redis://host:6379/0?timeout=5`) — куда подставится `/1`? Результат: `redis://host:6379/1?timeout=5` или `redis://host:6379/0?timeout=5/1`?
- Q6: sidekiq.rb:8 использует `ENV.fetch("REDIS_URL")` в production (fail-fast). redis.rb:17, production.rb:93, rack_attack.rb:105 используют `ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")` (fallback). В production если REDIS_URL не установлен — какие компоненты упадут при boot, а какие подключатся к localhost и создадут silent security degradation?

### rack_attack.rb + routes.rb (Endpoint Matching)

- Q7: rack_attack.rb:41 — regex `%r{^/api/rooms/[^/]+/token$}`. routes.rb:14 — `post :token` внутри `member do`. Проверь Rails routes: создаётся ли автоматически route с `(.:format)` суффиксом? Выполни `bin/rails routes | grep token` — какой exact path pattern?
- Q8: rack_attack.rb:41 — regex заканчивается на `$` (end of string anchor). Если клиент отправит `POST /api/rooms/room_abc/token.json` — regex матчнется (path заканчивается на `.json`, не на `token`)? Rack::Attack throttle сработает? Rails router (routes.rb:14 `post :token`) матчнется и вызовет Api::RoomsController#token?
- Q9: rack_attack.rb:50 — `%r{^/api/rooms/[^/]+$}` для DELETE endpoint. Regex проверяет path, но НЕ проверяет HTTP метод. Если клиент отправит `GET /api/rooms/room_abc` — throttle сработает? routes.rb:12 `only: [:destroy]` создаёт только DELETE route. GET вернёт 404 (no route), но throttle уже посчитал запрос?

### rack_attack.rb + api/rooms_controller.rb (Authentication Order)

- Q10: api/rooms_controller.rb:13 — `before_action :authenticate_api_key!, only: [:destroy]`. Rack::Attack middleware выполняется ДО контроллера. Если атакующий отправляет 10 DELETE запросов с INVALID X-Api-Key — throttle посчитает все 10 запросов ДО того как authenticate_api_key! (строка 129) вернёт 401?
- Q11: api/rooms_controller.rb:129 — `secure_compare` constant-time для защиты от timing attacks. Но если throttle срабатывает на 6-м запросе (429) ДО authenticate_api_key! — защищает ли constant-time comparison от брутфорса? Или throttle делает timing attack бессмысленным?
- Q12: rack_attack.rb:50 использует `req.ip` для DELETE throttle. production.rb:63-67 настраивает `trusted_proxies = ["10.0.0.0/8", ...]`. Если Rails развёрнут БЕЗ reverse proxy (Caddy не настроен, порт 3000 открыт напрямую в интернет) — может ли атакующий отправить header `X-Forwarded-For: 10.0.0.1` чтобы `req.ip` стал `10.0.0.1` и обойти throttle rotating fake IPs?

### rack_attack.rb + production.rb (Trusted Proxies Security)

- Q13: production.rb:58-62 — комментарий SECURITY WARNING говорит "If Rails app is exposed directly to the internet... attackers can spoof X-Forwarded-For header". Но rack_attack.rb НЕ проверяет этот сценарий runtime. Как именно атакующий может обойти throttle если порт 3000 случайно открыт в firewall? Какой header и какое значение IP нужно отправить?
- Q14: production.rb:63 — `trusted_proxies = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]`. Docker default bridge network использует `172.17.0.0/16`. Проверь: `172.17.0.0/16` входит в `172.16.0.0/12` по битовой маске? (`172.16.0.0/12` покрывает `172.16.0.0` - `172.31.255.255`)
- Q15: production.rb:63 trusted_proxies включает приватные диапазоны. Rack::Attack throttle по `req.ip`. Rails читает X-Forwarded-For и берёт ПЕРВЫЙ IP из списка или ПОСЛЕДНИЙ (rightmost untrusted)? Если первый — compromised контейнер внутри Docker network может подделать X-Forwarded-For и обойти throttle?

### rack_attack.rb + test_helper.rb (Parallel Tests)

- Q16: rack_attack.rb:25 — `worker_id = ENV["TEST_ENV_NUMBER"].presence || "0"`. test_helper.rb:8 — `parallelize(workers: :number_of_processors)`. Проверь Rails parallel tests: какие значения принимает ENV["TEST_ENV_NUMBER"] для 4 workers? Worker 0 получает `""` (empty string) или `nil`? Workers 1-3 получают `"1"`, `"2"`, `"3"`?
- Q17: rack_attack.rb:26 — каждый worker создаёт отдельный MemoryStore с namespace `rack_attack_test_worker_#{worker_id}`. test_helper.rb:15 — `Rack::Attack.cache.store.clear` в global setup. Если parallel tests запускаются — setup выполняется В КАЖДОМ worker'е отдельно или один раз глобально?
- Q18: test.rb:26 — `config.cache_store = :null_store`. rack_attack.rb:21-27 переопределяет `Rack::Attack.cache.store` на MemoryStore в test environment. `Rails.cache` и `Rack::Attack.cache` — это один и тот же объект или разные? Проверь: `Rails.cache.object_id == Rack::Attack.cache.store.object_id`?

### rack_attack.rb + Dockerfile (Production Deployment)

- Q19: Dockerfile:61 — `SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile`. Этот шаг запускает Rails environment в production mode. rack_attack.rb:100-126 выполняется при `Rails.env.production?`. Что произойдёт если REDIS_URL не установлен во время `docker build`? rack_attack.rb:105 использует fallback `"redis://127.0.0.1:6379/0"` и попытается подключиться к localhost — docker build упадёт или продолжится?
- Q20: Dockerfile:8 — `RUBY_VERSION=3.2.10`. Gemfile:31 — `gem "rack-attack", "~> 6.7"`. Проверь rack-attack gem requirements: совместима ли rack-attack 6.7.0 с Ruby 3.2.10? Есть ли breaking changes в Ruby 3.2 fiber scheduler или GVL которые могут сломать rack-attack?
- Q21: Dockerfile:85 — `CMD ["./bin/rails", "server"]`. bin/docker-entrypoint:9-11 выполняет `db:prepare` только для rails server. docker-compose.yml:52-72 или Dockerfile NOTES:96-98 показывают Sidekiq контейнер с `command: bundle exec sidekiq`. При старте Sidekiq выполнится ли rack_attack.rb:100-126 блок? Sidekiq загружает Rails.application environment?

### rack_attack.rb + docker-compose.yml (Development Redis)

- Q22: docker-compose.yml:45 — `REDIS_URL: redis://redis:6379/0`. rack_attack.rb:21-27 — в test environment создаётся MemoryStore, НЕ Redis. В development environment (application.rb загружается, rack_attack.rb:21 проверяет `Rails.env.test?` возвращает false) какой cache store использует Rack::Attack? `Rails.cache` (default :memory_store в dev) или Redis?
- Q23: docker-compose.yml:45 и :68 — оба контейнера (app и sidekiq) используют `REDIS_URL: redis://redis:6379/0`. rack_attack.rb:9-14 комментарий говорит про DB separation (DB 0 Sidekiq, DB 1 Rack::Attack, DB 2 Rails.cache). Но separation применяется только в production (rack_attack.rb:100 `if Rails.env.production?`)? В development все компоненты используют DB 0?
- Q24: docker-compose.yml:52-72 — Sidekiq контейнер. sidekiq.rb:17-28 — cron jobs загружаются в `configure_server` block через `config.on(:startup)`. Если Sidekiq перезапущен (`docker-compose restart sidekiq`) — cron schedule перезагружается? Или старые jobs остаются в Redis и дублируются при `Sidekiq::Cron::Job.load_from_hash`?

### routes.rb + api/rooms_controller.rb (Member Routes)

- Q25: routes.rb:14 — `post :token` внутри `member do` block. Rails создаёт path helper `token_api_room_path(room_name)`. Проверь generated route: `bin/rails routes | grep token` — HTTP path `/api/rooms/:room_name/token` или `/api/rooms/token/:room_name`? Member routes добавляют action ПОСЛЕ :id param?
- Q26: routes.rb:12 — `resources :rooms, only: [:destroy], param: :room_name`. api/rooms_controller.rb:89 — `Room.find_by(room_name: params[:room_name])`. Если room_name содержит slash (`room/with/slashes`) — Rails router распарсит `:room_name` до первого слэша? Что попадёт в `params[:room_name]`? Сработает ли throttle regex `[^/]+`?
- Q27: routes.rb:12 и :14 используют `:room_name` param. room.rb:6 — `validates :room_name, presence: true, uniqueness: true`. НЕТ validates format. Можно ли создать room с именем содержащим symbols которые сломают throttle regex или routing (например `../../../etc/passwd`)?

### application_controller.rb + api/rooms_controller.rb (CSRF Inheritance)

- Q28: application_controller.rb:8 — `before_action :set_samesite_cookie_policy`. api/rooms_controller.rb:4 наследует ApplicationController. Этот before_action выполняется для Api::RoomsController? Или api/rooms_controller.rb:9 `protect_from_forgery with: :null_session` отключает session cookies полностью?
- Q29: application_controller.rb:3 — `allow_browser versions: :modern`. api/rooms_controller.rb:7 переопределяет на `allow_browser versions: :all`. Проверь Rails middleware: allow_browser — это middleware или controller-level concern? Выполняется ли allow_browser check ДО или ПОСЛЕ Rack::Attack middleware?
- Q30: application_controller.rb:16 — `request.session_options[:same_site] = :strict`. api/rooms_controller.rb использует JSON API (`as: :json` в тестах). Если mobile app (не браузер) отправляет POST /api/rooms/token — Rails пытается установить session cookie с SameSite=Strict? Cookie отправляется в response для JSON API?

### production.rb + application.html.erb (Asset Pipeline)

- Q31: production.rb:30 — `config.assets.compile = false`. application.html.erb:16 — `stylesheet_link_tag "application"`. Если `assets:precompile` пропущен (CI/CD ошибка, забыли запустить) — что произойдёт при GET /rooms/new в production? Rails вернёт 500 (asset not found) или 404 для CSS/JS файла?
- Q32: Dockerfile:61 — `SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile`. production.rb:52 — `config.force_ssl = true`. Во время `docker build` (assets:precompile) force_ssl применяется к asset URLs? Или asset_host (production.rb:33 commented out) не настроен и URLs relative?
- Q33: application.html.erb:17 — `javascript_include_tag "application"`. package.json:5 — build script `esbuild ... --outdir=app/assets/builds`. Dockerfile:55 удаляет `app/assets/builds/*`, затем :61 запускает `assets:precompile`. Проверь package.json scripts: какая команда вызывается через `assets:precompile`? Есть ли `build:js` task в Rakefile?

### production.rb + rack_attack.rb (Cache Store Initialization Order)

- Q34: production.rb:94-100 — `config.cache_store = :redis_cache_store` присваивается в `Rails.application.configure` блоке. rack_attack.rb:106 — `Rack::Attack.cache.store = ActiveSupport::Cache::RedisCacheStore.new(...)`. Проверь Rails boot sequence: `config/environments/*.rb` загружается ДО или ПОСЛЕ `config/initializers/*.rb`?
- Q35: production.rb:94-100 — Rails.cache использует DB 2, timeout 0.5s. rack_attack.rb:106-117 — Rack::Attack использует DB 1, timeout 0.5s. Оба создают RedisCacheStore с одинаковыми connect/read/write timeout параметрами. Создаются ли отдельные Redis connection pools или переиспользуется один pool?
- Q36: rack_attack.rb:112-116 — `error_handler: lambda { ... nil }` для fail-open. production.rb:94-100 НЕ устанавливает error_handler для Rails.cache RedisCacheStore. Если Redis down — `Rails.cache.read` raises exception или возвращает nil? Приложение crashs с 500?

### test.rb + rate_limiting_test.rb (Queue Adapter Isolation)

- Q37: test.rb:71 — `config.active_job.queue_adapter = :test`. rate_limiting_test.rb не использует jobs напрямую сейчас. Но api/rooms_controller.rb может вызывать `SomeJob.perform_later` в будущем. Если test.rb случайно удалён — application.rb:30 устанавливает `:sidekiq`. Тесты попытаются подключиться к реальному Redis?
- Q38: test_helper.rb:15 очищает Rack::Attack cache. НЕ очищает ActiveJob test queue. Если тесты создают background jobs — jobs накапливаются между тестами? Или `:test` adapter автоматически очищается при каждом test case?
- Q39: test.rb:26 — `config.cache_store = :null_store`. rack_attack.rb переопределяет `Rack::Attack.cache.store` на MemoryStore. Но rooms_controller.rb или api/rooms_controller.rb может вызывать `Rails.cache.fetch`. В тестах `Rails.cache.fetch` возвращает nil (null_store discards всё) — это ломает caching логику?

### Cross-file: Turbo + Rack::Attack

- Q40: application.html.erb:17 — `javascript_include_tag "application"` подключает Turbo (package.json:15 `@hotwired/turbo-rails`). Turbo Drive включён по умолчанию. Rack::Attack throttle считает каждый HTTP request. Если пользователь кликает по links быстро (Turbo делает fetch вместо full page reload) — каждый Turbo fetch считается в throttle?
- Q41: application.html.erb:7 — `csrf_meta_tags`. Turbo автоматически читает CSRF token из meta tag и добавляет в fetch requests. api/rooms_controller.rb:9 — `protect_from_forgery with: :null_session`. Если Turbo делает `POST /api/rooms/token` — Rails проверяет CSRF token или null_session отключает проверку для JSON?
- Q42: Turbo Drive кэширует страницы в памяти браузера (preview cache). Если пользователь открыл `/rooms/room_abc`, затем другую страницу, затем нажал "назад" — браузер восстанавливает из cache БЕЗ HTTP запроса? Или Turbo всегда делает conditional GET с If-None-Match? Rack::Attack видит этот "request"?

### Cross-file: Production Readiness

- Q43: .env.example:28 — `REDIS_URL=redis://127.0.0.1:6379/0`. production.rb:93, rack_attack.rb:105, redis.rb:17 все используют fallback к `"redis://127.0.0.1:6379/0"`. Если в production REDIS_URL не установлен — все три компонента попытаются подключиться к localhost. Docker контейнер НЕ имеет localhost Redis (Redis в отдельном контейнере). Приложение упадёт при boot (connection error) или после первого запроса (lazy connection)?
- Q44: database.yml:82 — `password: <%= ENV["CALLSBOT_DATABASE_PASSWORD"] %>`. .env.example НЕ содержит CALLSBOT_DATABASE_PASSWORD. Если deploy в production без этой variable — Rails упадёт при `db:prepare` (bin/docker-entrypoint:10) или при первом DB query?
- Q45: Dockerfile:81 — `ENTRYPOINT ["/rails/bin/docker-entrypoint"]`. bin/docker-entrypoint:19 — `exec "${@}"`. Если production Rails server стартует БЕЗ LIVEKIT_URL ENV var — rack_attack.rb:100-126 выполнится (Rails env loads), но livekit_service.rb может упасть. На каком этапе приложение упадёт — при boot или при первом запросе?

### Cross-file: Monitoring and Observability

- Q46: rack_attack.rb:79-84 — `ActiveSupport::Notifications.subscribe("rack.attack")` для мониторинга throttled requests. production.rb:78 — `config.logger = ActiveSupport::Logger.new(STDOUT)`. Если Rack::Attack throttle срабатывает 1000 раз в минуту (DDoS) — все 1000 log entries записываются в STDOUT? Есть ли rate limiting для логов?
- Q47: rack_attack.rb:89-95 — `subscribe("cache_error.active_support")` для Redis failures. Но production.rb:94-100 Rails.cache RedisCacheStore НЕ имеет error_handler. Если Redis down — сколько cache_error notifications будет? По одному на каждый запрос или batched?
- Q48: rack_attack.rb:92-93 — комментарий предлагает `Sentry.capture_exception`. Gemfile НЕ содержит `sentry-ruby` gem. Если разкомментировать строку 93 — приложение упадёт при boot (NameError: uninitialized constant Sentry) или только при первой cache error (NoMethodError)?

### Cross-file: Deployment Path

- Q49: Dockerfile:96-98 NOTES — пример docker-compose для Sidekiq показывает `command: ["bundle", "exec", "sidekiq"]` (array syntax). docker-compose.yml:56 использует `command: bundle exec sidekiq` (string syntax). Оба варианта работают с ENTRYPOINT? Проверь bin/docker-entrypoint:19 — `exec "${@}"` expects array или string?
- Q50: production.rb:58-62 — комментарий упоминает Caddy reverse proxy. Проверь проект: есть ли Caddyfile или `config/caddy.conf` или `docs/*caddy*`? Если нет — где документирован deployment с Caddy? Если deploy БЕЗ Caddy — trusted_proxies будет доверять всем X-Forwarded-For headers?

---

## Total Questions: 50

**Distribution by category:**
- **Middleware Stack & Initialization Order:** 8 questions (Q1-Q3, Q34, Q43-Q45)
- **Redis DB Separation & Fallbacks:** 6 questions (Q4-Q6, Q22-Q23, Q43)
- **Routes & Throttle Regex Matching:** 6 questions (Q7-Q9, Q25-Q27)
- **Authentication & Security:** 6 questions (Q10-Q15)
- **Parallel Tests & Isolation:** 6 questions (Q16-Q18, Q37-Q39)
- **Dockerfile & Production Build:** 5 questions (Q19-Q21, Q31-Q33)
- **Cache Store Integration:** 3 questions (Q34-Q36)
- **Turbo Integration:** 3 questions (Q40-Q42)
- **Monitoring & Observability:** 3 questions (Q46-Q48)
- **Deployment Configuration:** 4 questions (Q24, Q49-Q50, Q44)

**Focus areas (review_integration specific):**
1. **Cross-file взаимодействия:** Middleware order (Rack::Attack vs ApplicationController vs protect_from_forgery), cache store initialization (environments/*.rb vs initializers/*.rb), Turbo fetch + CSRF + throttle
2. **Production deployment path:** Dockerfile asset precompile → REDIS_URL fallback → Sidekiq ENTRYPOINT → Caddy missing, trusted_proxies security
3. **Regex edge cases:** Format suffix bypass (routes with `.:format` vs throttle regex with `$`), query params in REDIS_URL breaking `.sub()` substitution
4. **Test environment isolation:** Parallel workers + separate MemoryStore namespaces, test.rb :null_store vs rack_attack.rb MemoryStore override
5. **Integration gaps:** .env.example missing CALLSBOT_DATABASE_PASSWORD, Caddyfile not documented, Sentry commented out but gem not installed
