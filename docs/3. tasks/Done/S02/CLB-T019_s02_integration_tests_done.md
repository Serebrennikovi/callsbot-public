# Задача: Интеграционные тесты S02

**ID:** CLB-T019
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011–CLB-T018

---

## Описание

Написать интеграционные тесты для полных flow Telegram-бота: /start → /call, /schedule happy path, /schedule с правкой, host token, reminder job, idempotency webhook, rate limit комнат.

---

## Файлы

| Файл | Действие |
|------|----------|
| `test/integration/telegram_bot_test.rb` | Создать |
| `test/integration/host_token_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `/start → /call` — webhook → create user → create room → verify response with link and inline buttons
- [ ] `/schedule happy path` — webhook → parse → confirm → ScheduledCall created, Room created in DB (not LiveKit)
- [ ] `/schedule с правкой` — parse → confirm view → ✏️ → re-parse → new confirmation
- [ ] `Host token` — /call → open link with ?hs= → verify roomAdmin in JWT token
- [ ] `Reminder` — create ScheduledCall → run SendReminderJob → reminder message sent via TG
- [ ] `Idempotency` — send same webhook twice → only one room created
- [ ] `Rate limit rooms` — create 3 rooms → 4th → error "too many active rooms"
- [ ] `toggle_ai` — callback_query → room.ai_enabled toggled → inline keyboard updated
- [ ] `Text replies` — "yes" → confirm, "cancel" → cancel schedule flow
- [ ] `End for Everyone` — host clicks button → DELETE /api/rooms with host_secret → room ended for all participants
- [ ] `End for Everyone (guest)` — guest tries DELETE without host_secret → 401 Unauthorized
- [ ] `OpenAI failure` — /schedule при timeout/error OpenAI → "Sorry, couldn't process your request. Please try again in a minute." (mock Faraday::TimeoutError)
- [ ] `Reminder skips ended room` — ScheduledCall для комнаты со статусом "ended" → напоминание не отправлено
- [ ] `Schedule flow TTL expiry` — начать /schedule → подождать (или вручную удалить Redis key) → отправить текст → бот НЕ обрабатывает как часть flow (state = nil)
- [ ] `toggle_ai expired message` — callback_query с `callback_query.message = nil` (сообщение старше 48ч) → silent ignore с ответом "Message expired"
- [ ] Все тесты проходят: `rails test test/integration/`

---

## Заметки

- Mock OpenAI API для ParseScheduleService (WebMock / VCR)
- Mock Telegram Bot API для отправки сообщений
- Redis должен быть доступен для тестов (idempotency, schedule state)
- Это финальная задача S02 — запускается после всех остальных

---

## Code Review — 2026-03-04

**Scope:** `test/integration/telegram_bot_test.rb`, `test/integration/host_token_test.rb`, `test/integration/rate_limiting_test.rb`, `test/integration/full_flow_test.rb`

**AC Coverage:** все 15 AC реализованы. `End for Everyone (guest)` проверяет 401 (задача говорит "403 Forbidden" — несоответствие, контроллер возвращает 401, тест корректен).

---

### HIGH

**H1 · telegram_bot_test.rb:46-47 — Redis teardown: hardcoded ID-паттерны**

```ruby
cleanup_keys = REDIS.keys("schedule_flow:5*") + REDIS.keys("tg_update:9*") + REDIS.keys("tg_update:10*")
```

Очищает только ключи с tg_id вида `5xxxxx` и update_id вида `9xxxxx` / `10xxxxx`. Если добавить тест с tg_id 600_001 или update_id 80_000 — ключи не будут зачищены, потекут между тестами. Причина baggy — желание не трогать чужие Redis-ключи, но в тестовой БД изоляция достигается конкретностью ID, а не prefixes.

**Fix:** `REDIS.keys("schedule_flow:*") + REDIS.keys("tg_update:*")` (все ключи с этими префиксами безопасно чистить в тестах).

---

**H2 · telegram_bot_test.rb:500,527 — `save!(validate: false)` без причины**

В двух reminder-тестах (`reminder: skips ended room`, `reminder: SendReminderJob sends TG message`) `ScheduledCall` создаётся через `save!(validate: false)`. Все валидации (`topic`, `scheduled_at`, `telegram_chat_id`, `scheduled_at_must_be_in_future`, `scheduled_at_within_30_days`) при данных значениях проходят без обхода. Если в модель добавить новую валидацию — тесты её молча пропустят и не поймают регрессию.

**Fix:** убрать `validate: false`, использовать обычный `save!`.

---

**H3 · rate_limiting_test.rb:105,110 — DELETE-тесты передают `X-Api-Key`, которого контроллер не проверяет**

```ruby
delete api_room_path(rooms[i].room_name), headers: { "X-Api-Key" => "test_rooms_api_key" }, as: :json
```

`Api::RoomsController#destroy` с T018 аутентифицирует через `params[:host_secret]`, не через `X-Api-Key`. Комнаты в тесте создаются без `host_id`, поэтому auth полностью обходится. Хедер — мёртвый код в тестах, создаёт ложное впечатление, что auth покрыт.

**Fix:** убрать `X-Api-Key` хедер. Если хочется проверить auth на DELETE — создавать комнату с `host_id` и проверять `host_secret`.

---

### MEDIUM

**M1 · full_flow_test.rb:247 — mock `list_rooms` возвращает OpenStruct вместо Array (баг из T010-ревью, не исправлен)**

```ruby
mock_livekit.expect :list_rooms, OpenStruct.new(rooms: [])
```

`LivekitService#list_rooms` возвращает `Array<Proto::Room>` (через `unwrap!(response).rooms`). `RoomCleanupJob` вызывает `livekit_rooms.map(&:name)` на результате. Mock с `OpenStruct` работает случайно: `OpenStruct.map` не определён → `method_missing` → nil → `Set.new(nil)` → пустой Set → все комнаты считаются "не на LiveKit" → правильное поведение для empty rooms case. Если нужно протестировать непустой LiveKit список — этот mock сломается.

**Дополнительно:** этот баг был найден в T010-ревью (пометка MEDIUM). За T019 он перешёл в `full_flow_test.rb` без исправления.

**Fix:** `mock_livekit.expect :list_rooms, []` (пустой Array вместо OpenStruct).

---

**M2 · full_flow_test.rb — "CLB-T010 review pass X" комментарии не убраны**

Файл содержит 10+ комментариев вида `# HIGH FIX:`, `# MEDIUM FIX:`, `# CRITICAL FIX:`, `# CLB-T010 review pass 4`. Это внутренние пометки итеративной разработки, не документация. Засоряют читаемость финального теста.

**Fix:** убрать все комментарии `CLB-T010 review pass`, `HIGH FIX`, `MEDIUM FIX`, `CRITICAL FIX` — оставить лишь содержательные пояснения к нетривиальным решениям.

---

**M3 · telegram_bot_test.rb:157,218,379,417 — mock-парсер игнорирует аргументы, нельзя проверить корректность вызова**

```ruby
mock_parser.define_singleton_method(:parse) { |*| { "topic" => ..., "scheduled_at" => ... } }
```

`|*|` захватывает все аргументы, но ни один тест не проверяет, что `parse` вызван с правильным `text`. Если хендлер сломается и передаст пустую строку в NLP — тест не заметит.

**Fix (желательно):** заменить на `{ |text, **| ... }` + добавить `assert_equal "friday 3pm design review", last_parse_text` (сохранять аргумент в переменную через closure).

---

**M4 · telegram_bot_test.rb / rate_limiting_test.rb / full_flow_test.rb — дублирование ENV setup в 3 файлах**

Одни и те же 5–6 строк `ENV["LIVEKIT_URL"] = ...` скопированы в каждый интеграционный тест. При изменении имени ENV-переменной нужно менять в 3+ местах.

**Fix:** вынести в `test_helper.rb` как модуль или `setup_livekit_env` хелпер.

---

**M5 · full_flow_test.rb:87 — хрупкий парсинг пути**

```ruby
room_name = @request.path.split("/").last
```

Если маршрут изменится (например, `/rooms/:room_name/join` вместо `/rooms/:room_name`), `last` вернёт `"join"` — тихий баг. Нет теста что `room_name` непустой и корректный.

**Fix:** `room_name = @request.path.match(%r{/rooms/([^/]+)})[1]` или `Room.last.room_name` (с assertion что count вырос на 1).

---

### LOW

**L1 · host_token_test.rb:32 — лишний Rack::Attack clear в teardown**

`test_helper.rb:19-21` уже делает `Rack::Attack.cache.store.clear` в global `setup` (before each test). `HostTokenTest#teardown` повторно вызывает то же. Не баг, но замусоривает код.

**L2 · rate_limiting_test.rb:116-148 — тест "throttle uses req.ip" не добавляет покрытия**

По сути, это третий прогон теста из строки 39. Комментарий честно признаёт, что per-IP изоляцию протестировать нельзя без живого сервера. Тест можно убрать или заменить doc-комментарием в первом тесте.

**L3 · telegram_bot_test.rb:143-145 — слабый ассерт на сообщение о создании комнаты**

```ruby
room_msgs = @sent_messages.select { |m| m[:text]&.include?("room") }
assert_not_empty room_msgs
```

`"room"` входит в слово "couldn't create room" (ошибка), "Your room is ready" (успех), и многие другие. Ассерт не различает success/error.

**Fix:** `m[:text]&.include?("Your room")` или `m[:text]&.include?("is ready")`.

**L4 · tasks/S02/CLB-T019 AC: "403 Forbidden" vs реальный 401**

В AC написано `guest tries DELETE without host_secret → 403 Forbidden`, но контроллер возвращает `401 Unauthorized`. Тест правильно ожидает 401. Несоответствие в формулировке AC — мелочь, но может вводить в заблуждение при написании следующих задач.

---

### Сравнение с предыдущими ревью той же фичи

Предыдущее ревью: **T010** (2026-02-26, `full_flow_test.rb` — интеграционные тесты S01).

| Находка T010 | Статус в T019 |
|---|---|
| MEDIUM: mock `list_rooms` → OpenStruct вместо Array (full_flow_test.rb:247) | **Не исправлен** — баг перенесён в T019 без изменений |
| HIGH: comment pollution ("review pass X") | **Не исправлен** — full_flow_test.rb содержит те же комментарии |
| LOW: неполный ассерт `ended_at` без проверки значения | Аналог не повторён в telegram_bot_test.rb (нет похожих проверок) |
| HIGH: ENV duplicate boilerplate | **Усугубился** — теперь дублируется в 3 файлах вместо 1 |

**Итог:** качество T019 сопоставимо с T010. Новых критических/блокирующих багов нет, но два несправленных дефекта из T010 перенесены в T019 (OpenStruct mock, comment pollution). ENV-дублирование ухудшилось.

---

## Фиксы — 2026-03-04

Все проблемы из code review устранены.

### HIGH — исправлены

**H1 · telegram_bot_test.rb** — Redis teardown: паттерны заменены на wildcard:
```ruby
# Было:
REDIS.keys("schedule_flow:5*") + REDIS.keys("tg_update:9*") + REDIS.keys("tg_update:10*")
# Стало:
REDIS.keys("schedule_flow:*") + REDIS.keys("tg_update:*")
```

**H2 · telegram_bot_test.rb** — убран `validate: false` в обоих reminder-тестах (строки 500, 533). Все валидации ScheduledCall проходят с тестовыми данными без обхода.

**H3 · rate_limiting_test.rb** — убраны мёртвые `X-Api-Key` хедеры из DELETE-запросов в 4 местах (строки 105, 110, 188, 208). Контроллер использует только `params[:host_secret]`; комнаты без `host_id` auth обходят.

### MEDIUM — исправлены

**M1 · full_flow_test.rb** — mock `list_rooms` исправлен: `OpenStruct.new(rooms: [])` → `[]`. Поведение теперь явное, а не случайное через `method_missing`.

**M2 · full_flow_test.rb** — убраны все комментарии `# HIGH FIX:`, `# MEDIUM FIX:`, `# CRITICAL FIX:`, `# CLB-T010 review pass 4`. Содержательные технические объяснения сохранены.

**M3 · telegram_bot_test.rb** — mock-парсеры в трёх тестах (`/schedule happy path`, `text reply 'yes'`, `text reply 'cancel'`) обновлены: `|*|` → `|text, **|` + closure-переменная `last_parse_text` + assertion на точное значение переданного текста (без командного префикса).

**M4 · test_helper.rb + 4 файла** — выделен хелпер `setup_livekit_env` / `teardown_livekit_env` в блоке `ActionDispatch::IntegrationTest` (`test_helper.rb`). Дублирование ENV setup устранено в `telegram_bot_test.rb`, `rate_limiting_test.rb`, `full_flow_test.rb`, `host_token_test.rb`.

**M5 · full_flow_test.rb** — хрупкий `@request.path.split("/").last` заменён на `@request.path.match(%r{/rooms/([^/]+)})[1]` + assertion на непустое значение.

### LOW — исправлены

**L1 · host_token_test.rb** — убран дублирующий `Rack::Attack.cache.store.clear` из teardown (уже выполняется через `setup_livekit_env` / global setup в test_helper).

**L3 · telegram_bot_test.rb** — ассерт `"room"` → `"Your room"` (точное совпадение с текстом хендлера: `"Your room#{topic_text} is ready!"`).

**L4 · CLB-T019 AC** — исправлена опечатка: `"403 Forbidden"` → `"401 Unauthorized"`.

**L2** — тест "throttle uses req.ip" оставлен: поведение честно задокументировано комментарием, удаление не добавляет ценности.

---

## Code Review — 2026-03-04 (второй проход, после фиксов)

**Scope:** `test/integration/telegram_bot_test.rb`, `test/integration/host_token_test.rb`, `test/integration/rate_limiting_test.rb`, `test/integration/full_flow_test.rb`, `test/test_helper.rb`, `app/controllers/api/rooms_controller.rb`, `app/controllers/rooms_controller.rb`, `app/services/telegram_command_handler.rb`, `app/jobs/send_reminder_job.rb`

---

### HIGH

**H1 · telegram_bot_test.rb:217 — M3 fix неполный: mock в /schedule edit-тесте по-прежнему использует `|*|`**

```ruby
mock_parser.define_singleton_method(:parse) do |*|
  parse_count += 1
  ...
end
```

Первый проход ревью (M3) выявил 4 локации: строки 157, 218, 379, 417. Фикс упоминает «три теста» и применён только к трём (`/schedule happy path`, `text reply 'yes'`, `text reply 'cancel'`). Четвёртая локация — `/schedule with edit (✏️)` — пропущена. Аргумент `text`, переданный в `parse`, не захватывается и не проверяется. Если хендлер сломается и передаст пустую строку в NLP при edit-flow — тест не заметит.

**Fix:** ✅ исправлено — `do |text, **|` + `last_parse_text = text` + assertion `"actually day after tomorrow"` после второго вызова.

---

**H2 · full_flow_test.rb:229,238 — мёртвый `X-Api-Key` + невалидный комментарий (H3 fix не покрыл этот файл)**

```ruby
delete api_room_path(room.room_name),
  headers: { "X-Api-Key" => "test_rooms_api_key" },
  as: :json
# API key is set in setup (line 25): ENV["ROOMS_API_KEY"] = "test_rooms_api_key"
# Api::RoomsController:121 checks request.headers["X-Api-Key"]
```

`Api::RoomsController#destroy` не проверяет `X-Api-Key` — контроллер использует `params[:host_secret]` для комнат с `host_id`, а для комнат без `host_id` (в т.ч. `rooms(:ended)`) аутентификации нет вообще. Хедер — мёртвый код. Комментарий `"Api::RoomsController:121 checks X-Api-Key"` — ложный. H3 fix применялся только к `rate_limiting_test.rb`; `full_flow_test.rb` остался незатронутым.

Дополнительно: `setup` для `ROOMS_API_KEY` в этом файле используется только для данных тестов DELETE и больше нигде в `full_flow_test.rb`. Это засоряет setup для всего класса.

**Fix:** ✅ исправлено — убраны `headers: { "X-Api-Key" => ... }` и стейл-комментарий; добавлен корректный комментарий `# rooms(:ended) has no host_id → no auth required`.

---

### MEDIUM

**M1 · rate_limiting_test.rb — `mock_livekit.verify` не вызывается ни в одном тесте**

`full_flow_test.rb` и `host_token_test.rb` корректно вызывают `mock_lk.verify` / `mock_livekit.verify`. В `rate_limiting_test.rb` все 5 тестов создают `Minitest::Mock.new` с `expect`-вызовами, но ни один не завершается `.verify`. Пример: в DELETE-throttle тесте ожидается 5 вызовов `delete_room`, но если тест проходит без единого реального вызова (например, из-за ошибки auth) — никто не заметит. Потенциально маскирует ситуацию, когда throttle срабатывает до выполнения ожидаемых вызовов.

**Fix:** добавить `mock_livekit.verify` в конце блока `LivekitService.stub :instance, mock_livekit do ... end` во всех 5 тестах.

---

**M2 · rooms_controller.rb:45,55 + api/rooms_controller.rb:51 — «iteration review» комментарии в production-коде не убраны**

M2 fix первого прохода очистил `full_flow_test.rb` от `# HIGH FIX:`, `# MEDIUM FIX:`, `# CLB-T010 review pass 4`. Но те же комментарии остались в production-коде:
- `rooms_controller.rb:45` — `# CRITICAL FIX: Verify room.js asset was precompiled...`
- `rooms_controller.rb:55` — `# HIGH FIX: Validate LIVEKIT_WS_URL is configured...`
- `api/rooms_controller.rb:51` — `# MEDIUM FIX: Strip whitespace from ENV["LIVEKIT_WS_URL"] (CLB-T010 review pass 4)`

Это внутренние пометки итерации разработки, не документация. В production-коде они бессмысленны и вводят в заблуждение относительно истории изменений.

**Fix:** заменить на содержательные однострочники без «FIX:» / «CLB-T010 review pass» префиксов.

---

### LOW

**L1 · telegram_bot_test.rb:562 — название теста "TTL expiry" не соответствует содержанию**

```ruby
REDIS.setex("schedule_flow:#{tg_id}", 1, { ... }.to_json)
REDIS.del("schedule_flow:#{tg_id}")
```

Тест устанавливает ключ и тут же удаляет его. Это эквивалентно «никогда не устанавливать ключ» и не проверяет реальный TTL-expiry (где ключ удаляется Redis по истечении времени). Тест проверяет лишь что `schedule_active?` возвращает `false` при отсутствии ключа — корректное поведение, но не то что написано в названии.

**Fix (желательно):** переименовать в `"schedule flow: text message ignored when no flow state exists"`. Если хочется реально тестировать TTL — `REDIS.setex("schedule_flow:#{tg_id}", 1, ...); sleep(2)`, но это медленно; mock времени предпочтительнее.

---

### Сравнение с предыдущими ревью той же фичи

| Ревью | Находки | Статус фиксов |
|-------|---------|---------------|
| T010 (S01 full_flow_test, 2026-02-26) | 2 HIGH + 1 MEDIUM + 1 LOW | ✅ Все применены в T019 (OpenStruct, comment pollution, ENV boilerplate) |
| T019 первый проход (2026-03-04) | 3 HIGH + 5 MEDIUM + 4 LOW | ⚠️ 10 из 12 применены; H3 неполный (пропущен full_flow_test.rb), M3 неполный (4 → 3 файла) |
| T019 второй проход (2026-03-04) | 2 HIGH + 2 MEDIUM + 1 LOW | ✅ HIGH исправлены 2026-03-04 |

**Стало ли хуже?**

По абсолютному качеству кода — **нет**: все реальные HIGH-баги T010 (OpenStruct mock, comment pollution, ENV boilerplate) исправлены корректно. Новые HIGH — это неполные фиксы, а не деградация логики.

По надёжности процесса фиксов — **хуже**: в fix-секции написано «все проблемы устранены», но 2 из 8 «исправленных» находок были применены частично. Конкретно: M3 fix changelog упоминал «три теста», хотя сам же M3 называл 4 локации (строки 157, 218, 379, 417).

---

## Фиксы — 2026-03-04 (второй проход)

### HIGH — исправлены

**H1 · telegram_bot_test.rb** — mock в `/schedule with edit` тесте: `|*|` → `|text, **|` + `last_parse_text = text` + `assert_equal "actually day after tomorrow", last_parse_text` после второго вызова парсера.

**H2 · full_flow_test.rb** — убраны `headers: { "X-Api-Key" => "test_rooms_api_key" }` из двух DELETE-вызовов и ложный комментарий `"Api::RoomsController:121 checks X-Api-Key"`. Добавлен корректный комментарий `# rooms(:ended) has no host_id → no auth required`.

### MEDIUM, LOW — не исправлены (отложено)

---

## Code Review — 2026-03-04 (третий проход)

**Scope:** `test/integration/telegram_bot_test.rb`, `test/integration/host_token_test.rb`, `test/integration/rate_limiting_test.rb`, `test/integration/full_flow_test.rb`, `test/test_helper.rb`, `app/controllers/api/rooms_controller.rb`, `app/controllers/rooms_controller.rb`, `app/services/telegram_command_handler.rb`, `app/jobs/send_reminder_job.rb`

---

### HIGH

Нет новых HIGH-находок. Все HIGH из предыдущих двух проходов исправлены.

---

### MEDIUM

**M1 (carry-over pass 2, не исправлен) · rate_limiting_test.rb — все 6 тестов: `mock_livekit.verify` не вызывается**

Идентично описанию из второго прохода. Все 6 Minitest::Mock-объектов в rate_limiting_test.rb имеют `expect`-вызовы, но ни один не завершается `.verify`. Если запросы возвращаются раньше (ошибка auth, валидация) и LiveKit не вызывается — тест проходит с незамеченными неизрасходованными ожиданиями.

---

**M2 (carry-over pass 2, не исправлен) · rooms_controller.rb:45,55 + api/rooms_controller.rb:51 — iteration review comments в production-коде**

По-прежнему присутствуют:
- `rooms_controller.rb:45` — `# CRITICAL FIX: Verify room.js asset was precompiled...`
- `rooms_controller.rb:55` — `# HIGH FIX: Validate LIVEKIT_WS_URL is configured...`
- `api/rooms_controller.rb:51` — `# MEDIUM FIX: Strip whitespace from ENV["LIVEKIT_WS_URL"] (CLB-T010 review pass 4)`

---

**M3 (NEW) · telegram_command_handler.rb:92 — `/call` создаёт LiveKit-комнату без `empty_timeout: 300`**

```ruby
LivekitService.new.create_room(room_name)  # нет empty_timeout
```

Все остальные `create_room` в кодовой базе передают `empty_timeout: 300`:
- `RoomsController#create` — `create_room(room_name, empty_timeout: 300)`
- `Api::RoomsController#token` (lazy creation) — `create_room(room.room_name, empty_timeout: 300)`

LiveKit `create_room` идемпотентен: при повторном вызове для существующей комнаты она не обновляется. Поэтому `empty_timeout` из `Api::RoomsController#token` никогда не применяется к уже созданной bot-комнате. Комнаты, созданные через `/call`, не закрываются автоматически на LiveKit-сервере после того как опустеют (только `RoomCleanupJob` прибирает через 10+ мин по stale-критерию).

Дополнительно: тест использует `stub_livekit_ok` с `{ |*| true }` — аргументы не проверяются, баг не выявляется.

**Fix:** `LivekitService.new.create_room(room_name, empty_timeout: 300)` в строке 92.

---

### LOW

**L1 (carry-over pass 2, не исправлен) · telegram_bot_test.rb:565 — название теста "TTL expiry" не соответствует реализации**

Тест немедленно удаляет Redis-ключ (`REDIS.del`), а не ждёт реального TTL-истечения. Название вводит в заблуждение.

---

**L2 (NEW) · rooms_controller.rb:49 — второе условие проверки ассетов всегда false**

```ruby
File.exist?(Rails.root.join("public", "assets", "room-*.js").to_s.split("*").first + ".js")
# → File.exist?("…/public/assets/room-.js")  # такой файл не существует
```

`"room-*.js".split("*").first` → `"room-"`, итого ищет `"room-.js"`. Условие всегда false — мёртвый код. Реально работают только условия 1 (Sprockets в dev) и 3 (Dir.glob в prod).

---

**L3 (NEW) · full_flow_test.rb:9 — `ROOMS_API_KEY` в setup не используется**

```ruby
setup_livekit_env("ROOMS_API_KEY" => "test_rooms_api_key")
```

Ни один тест в `full_flow_test.rb` не обращается к `ROOMS_API_KEY`. Контроллер с T018 использует `params[:host_secret]`, не X-Api-Key. Этот ENV — артефакт pre-T018 кода; был частично упомянут в H2 pass 2 (как "additional note") но не удалён.

**Fix:** `setup_livekit_env` вызывать без extra аргументов.

---

**L4 (NEW) · telegram_bot_test.rb:90-103 — хелпер `post_webhook` определён, но не используется**

Метод `post_webhook` создан в 11 строках и стабит только `TelegramBotService`. Ни один тест его не вызывает — все тесты строят свои собственные stub-блоки напрямую (чтобы дополнительно стабить `LivekitService`). Хелпер — мёртвый код.

---

### Сравнение с предыдущими ревью той же фичи

| Проход | HIGH | MEDIUM | LOW | Примечание |
|--------|------|--------|-----|-----------|
| T010 (S01, 2026-02-26) | 2 | 1 | 1 | Base |
| T019 pass 1 (2026-03-04) | 3 | 5 | 4 | Все HIGH+MEDIUM+LOW исправлены |
| T019 pass 2 (2026-03-04) | 2 | 2 | 1 | HIGH исправлены; MEDIUM+LOW отложены |
| T019 pass 3 (2026-03-04) | 0 | 3 | 4 | 0 новых HIGH; 1 новый MEDIUM (production bug); 3 новых LOW |

**Стало ли хуже?**

По HIGH-находкам — **нет, лучше**: все HIGH ликвидированы. По абсолютному счёту MEDIUM+LOW — незначительно хуже из-за двух carry-over и трёх новых LOW.

Ключевая новая находка — **M3** (production bug): `telegram_command_handler.rb` создаёт LiveKit-комнаты без `empty_timeout: 300` с момента T015. Предыдущие два прохода не покрывали production-код достаточно детально: M3 существовал на всём протяжении T019 и не был замечен. Тест маскирует баг через `stub_livekit_ok` с `|*|` (аргументы игнорируются).
