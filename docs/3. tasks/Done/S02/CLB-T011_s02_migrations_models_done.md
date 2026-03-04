# Задача: Миграции и модели для S02

**ID:** CLB-T011
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** L (граничит с XL — 12 файлов, но логически единый фундамент S02)
**Зависит от:** CLB-T001, CLB-T008

---

## Описание

Создать миграции и модели для Telegram-бота: таблица `users`, расширение `rooms` (host_id, host_secret, ai_enabled), таблица `scheduled_calls`. Настроить валидации, ассоциации и Redis connection через ConnectionPool.

---

## Файлы

| Файл | Действие |
|------|----------|
| `db/migrate/xxx_create_users.rb` | Создать |
| `db/migrate/xxx_add_host_fields_to_rooms.rb` | Создать |
| `db/migrate/xxx_add_ai_enabled_to_rooms.rb` | Создать |
| `db/migrate/xxx_create_scheduled_calls.rb` | Создать |
| `app/models/user.rb` | Создать |
| `app/models/scheduled_call.rb` | Создать |
| `app/models/room.rb` | Изменить — добавить ассоциации (belongs_to :host, has_many :scheduled_calls) |
| `config/initializers/redis.rb` | Изменить — ConnectionPool::Wrapper (если ещё не настроен) |
| `config/initializers/filter_parameter_logging.rb` | Изменить — добавить :host_secret, :hs |
| `Gemfile` | Изменить — добавить `connection_pool ~> 2.4` (если ещё нет) |
| `test/models/user_test.rb` | Создать |
| `test/models/scheduled_call_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] Миграция `create_users`: telegram_id (bigint, unique, not null, index), telegram_username (string, nullable), name (string, not null), role (string, default: "member"), language_code (string, default: "en"), timestamps
- [ ] Миграция `add_host_fields_to_rooms`: host_id (bigint FK → users, nullable), host_secret (string, nullable)
- [ ] Миграция `add_ai_enabled_to_rooms`: ai_enabled (boolean, default: true)
- [ ] Миграция `create_scheduled_calls`: user_id (FK, not null), room_id (FK, not null), topic (string, not null), scheduled_at (datetime, not null), telegram_chat_id (bigint, not null), reminder_sent (boolean, default: false), timestamps
- [ ] User model: валидации telegram_id (presence, uniqueness), name (presence)
- [ ] User model: `has_many :rooms, foreign_key: :host_id`; `has_many :scheduled_calls`
- [ ] ScheduledCall model: валидации topic (presence), scheduled_at (presence, future on create, max 30 days), user_id (presence), room_id (presence)
- [ ] ScheduledCall model: `belongs_to :user`; `belongs_to :room`
- [ ] Room model: `belongs_to :host, class_name: "User", optional: true`; `has_many :scheduled_calls`
- [ ] Redis initializer: `REDIS = ConnectionPool::Wrapper.new(size: 5, timeout: 3) { Redis.new(url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")) }`
- [ ] `filter_parameters += [:host_secret, :hs]`
- [ ] Index: `scheduled_calls(scheduled_at, reminder_sent)` — для SendReminderJob
- [ ] Index: `scheduled_calls(user_id)` — для /mycalls
- [ ] Index: `scheduled_calls(room_id)` — FK
- [ ] Index: `rooms(host_id)` — для лимита активных комнат
- [ ] Обновить `RoomCleanupJob` (из S01/T008): добавить фильтр по `scheduled_calls` — не завершать комнаты с будущими запланированными звонками (`LEFT JOIN scheduled_calls ... WHERE scheduled_at > Time.current`)
- [ ] `rails db:migrate` проходит без ошибок
- [ ] Тесты моделей проходят

---

## Заметки

- `host_id` nullable — комнаты из S01 (web-форма) не имеют хоста
- `ai_enabled` — отдельная миграция (логически независимо от host fields)
- `scheduled_at` валидация future — только при create, не при update

---

## Code Review (2026-03-04)

**Ревьюер:** Claude (chat review, чистый контекст)
**Предыдущие ревью T011:** нет (первое ревью)

### Общая оценка

Реализация качественная — миграции, модели, ассоциации, валидации, фикстуры, тесты написаны аккуратно и полностью покрывают AC. Все 4 миграции корректны, schema.rb консистентен, FK и индексы на месте, Room model сохранил обратную совместимость с S01 (optional: true). Ниже — найденные проблемы.

### HIGH

**H1. Нет теста для scheduled_calls фильтра в RoomCleanupJob**
- **Файл:** `test/jobs/room_cleanup_job_test.rb`
- **AC:** п.54 — «Обновить RoomCleanupJob: не завершать комнаты с будущими запланированными звонками»
- **Проблема:** Фильтр в `perform_cleanup` добавлен корректно (`.where.not(id: ScheduledCall.where("scheduled_at > ?", Time.current).select(:room_id))`), но ни один тест в `room_cleanup_job_test.rb` не создаёт `ScheduledCall` и не проверяет, что комната с будущим звонком НЕ завершается. Все 9 тестов — из S01/T008, ни один не покрывает новое поведение.
- **Риск:** Если кто-то случайно уберёт `.where.not(...)`, тесты останутся зелёными. Регрессия без защиты.
- **Фикс:** Добавить тест: создать stale active room + ScheduledCall с `scheduled_at: 2.hours.from_now` → `perform_now` → assert room stays active. Второй тест: scheduled_call в прошлом — room НЕ защищена → ends.
- **Статус:** ✅ FIXED — добавлены 2 теста в конец `test/jobs/room_cleanup_job_test.rb`:
  - `"stale room with future scheduled call is not ended"` — два stale rooms: один с SC в будущем (stays active), другой без (ends) — доказывает именно SC-фильтр, а не просто "все скипнуты"
  - `"stale room with only past scheduled call is ended"` — SC в прошлом не защищает; `save!(validate: false)` для bypass future-validation

**H2. Колонка `ai_enabled` допускает NULL**
- **Файл:** `db/migrate/20260304000003_add_ai_enabled_to_rooms.rb`
- **Проблема:** `add_column :rooms, :ai_enabled, :boolean, default: true` без `null: false`. PostgreSQL 11+ заполняет существующие строки через fast default, но колонка всё равно принимает NULL. `room.update_column(:ai_enabled, nil)` создаёт запись с `ai_enabled = NULL`. В будущем S03 агент проверяет `room.ai_enabled` — `nil` это falsy в Ruby, но `room.ai_enabled == false` не совпадёт с `nil`. Toggle код (`!room.ai_enabled` на NULL → true) работает, но семантика неоднозначна.
- **Риск:** Тонкий баг в S03 при проверке AI-флага, если по какой-то причине значение станет NULL.
- **Фикс:** Новая миграция `change_column_null :rooms, :ai_enabled, false, true` (заполнить NULL → true, потом запретить NULL).
- **Статус:** ✅ FIXED — создана `db/migrate/20260304000005_change_ai_enabled_not_null_on_rooms.rb` с `up/down`; 4-аргументная форма `change_column_null` атомарно заполняет NULL→true и добавляет NOT NULL. Обновлены `db/schema.rb` (версия `000005`, `null: false` на колонке).

### MEDIUM

**M1. Граничный тест 30 дней неточный**
- **Файл:** `test/models/scheduled_call_test.rb:59-62`
- **Проблема:** Тест `scheduled_at at exactly 30 days is valid` использует `29.days.from_now + 23.hours` (≈30d минус 1h). Модель использует `scheduled_at > 30.days.from_now` (строгое >), значит ровно `30.days.from_now` должно быть валидным. Но этот точный boundary НЕ тестируется. Если кто-то поменяет `>` на `>=`, тест не поймает.
- **Фикс:** Добавить `freeze_time` тест с `scheduled_at = 30.days.from_now` → assert valid, и `30.days.from_now + 1.second` → assert invalid.
- **Статус:** ✅ FIXED — тест заменён на `freeze_time { @sc.scheduled_at = 30.days.from_now; assert valid? }`. Добавлен отдельный тест `"scheduled_at just past 30 days is invalid"` с `freeze_time { ... + 1.second → assert invalid }`. Точный boundary покрыт.

**M2. REDIS Wrapper без явных Redis-таймаутов**
- **Файл:** `config/initializers/redis.rb:26-28`
- **Проблема:** `REDIS_POOL` явно задаёт `connect_timeout: 3, read_timeout: 3, write_timeout: 3`. `REDIS` (Wrapper) полагается на дефолты redis-rb (~5s). Непоследовательная политика таймаутов. TelegramCommandHandler использует `REDIS` для schedule flow state — при зависании Redis операция будет ждать 5s вместо 3s.
- **Фикс:** Добавить те же таймауты в `REDIS` Wrapper: `Redis.new(url: ..., connect_timeout: 3, read_timeout: 3, write_timeout: 3)`.
- **Статус:** ✅ FIXED — добавлены `connect_timeout: 3, read_timeout: 3, write_timeout: 3` в `Redis.new` внутри `REDIS` Wrapper. Политика таймаутов единообразна с `REDIS_POOL`.

### LOW

**L1. Нет валидации `role` в User model**
- **Файл:** `app/models/user.rb`
- **Проблема:** `role` имеет дефолт "member", но нет `validates :role, inclusion: { in: %w[member admin] }` (или аналогичного). Room model валидирует `status` через STATUSES — User model не следует этому паттерну.
- **Риск:** Невалидные роли попадут в БД. Для MVP допустимо, но стоит добавить при расширении ролей в S02+.
- **Статус:** ✅ FIXED — добавлена `validates :role, inclusion: { in: %w[member admin] }` в `app/models/user.rb`. Добавлены 2 теста в `test/models/user_test.rb`: `"role must be member or admin"` и `"role admin is valid"`.

### Что сделано хорошо

- `optional: true` на `belongs_to :host` — обратная совместимость с S01 комнатами без хоста
- `dependent: :nullify` на User→rooms, `dependent: :destroy` на User→scheduled_calls — правильная каскадная логика
- `inverse_of: :host` на User — предотвращает лишние запросы
- Тест `scheduled_at can be in the past on update` (travel) — покрывает edge case из AC
- Фикстуры с `past` (scheduled_at в прошлом) — корректно используют то, что fixtures bypass validations
- RoomCleanupJob: subquery вместо LEFT JOIN — избегает дублей при множественных scheduled_calls на одну комнату
- `telegram_chat_id` валидация — не в AC, но правильно (not null в БД заслуживает model-level защиты)

---

## Code Review #2 (2026-03-04)

**Ревьюер:** Claude (chat review, чистый контекст)
**Предыдущие ревью T011:** 1 (2026-03-04, 2H+2M+1L → все помечены FIXED)

### Общая оценка

Все предыдущие фиксы применены корректно. Однако паттерн «null: false для boolean/string с дефолтом» применён непоследовательно — зафиксирован только `ai_enabled`, но не `reminder_sent` и не `role` на уровне БД.

### MEDIUM

**M1. `reminder_sent` в `scheduled_calls` — отсутствует `null: false`**
- **Файл:** `db/migrate/20260304000004_create_scheduled_calls.rb:10`, `db/schema.rb:38`
- **Проблема:** `t.boolean :reminder_sent, default: false` без `null: false`. H2-фикс предыдущего ревью добавил 000005 для `ai_enabled`, но `reminder_sent` пропущен. `update_column(:reminder_sent, nil)` или raw SQL запишут NULL. `SendReminderJob` (T017) будет делать `WHERE reminder_sent = false` — NULL в SQL не равно `false` → напоминание тихо пропускается навсегда.
- **Риск:** Функциональный баг в S02: запланированный звонок без напоминания при NULL в поле.
- **Фикс:** Новая миграция `change_column_null :scheduled_calls, :reminder_sent, false, false`. Обновить schema.rb.

**M2. `role` в `users` — есть model-level validation, нет DB-level `null: false`**
- **Файл:** `db/migrate/20260304000001_create_users.rb:9`, `db/schema.rb:50`
- **Проблема:** L1-фикс предыдущего ревью добавил `validates :role, inclusion:` — правильно. Но `null: false` в миграции нет. `user.update_column(:role, nil)` обходит валидацию и пишет NULL. В S02 проверки `user.role == 'admin'` вернут false для nil — поведение некорректное, ошибки не будет.
- **Паттерн нарушен:** `name` имеет `null: false` в миграции, `role` — нет. `ai_enabled` исправили через 000005, `role` пропустили.
- **Фикс:** Новая миграция `change_column_null :users, :role, false, "member"`. Обновить schema.rb.

### LOW

**L1. `connection_pool` в Gemfile без version constraint (AC требует `~> 2.4`)**
- **Файл:** `Gemfile:38`
- **Проблема:** `gem "connection_pool"` без pin. AC явно указывает `~> 2.4`.
- **Фикс:** `gem "connection_pool", "~> 2.4"`

### Что сделано правильно

- H1-фикс: 2 теста с protected vs. unprotected room в одном run — доказательная ценность высокая
- H2-фикс: `change_column_null :rooms, :ai_enabled, false, true` — 4-аргументная форма, корректная
- M1-фикс: `freeze_time` + `30.days.from_now + 1.second` — точный boundary
- M2-фикс: таймауты `REDIS` Wrapper совпадают с `REDIS_POOL`
- L1-фикс: `validates :role, inclusion:` + 2 теста

### Сравнение с предыдущим ревью

**Хуже не стало.** 0H+2M+1L vs. 2H+2M+1L в предыдущем. Оба новых MEDIUM — прямые последствия неполного применения паттерна из предыдущих фиксов: `ai_enabled → null: false` исправлен, `reminder_sent` и `role` пропущены. Систематическая недоработка, не деградация кода.

---

## Фиксы по ревью (2026-03-04)

**Статус:** ✅ ALL FIXED (2 HIGH + 2 MEDIUM + 1 LOW)

### Изменённые файлы

| Файл | Фикс |
|------|------|
| `test/jobs/room_cleanup_job_test.rb` | H1: +2 теста для ScheduledCall фильтра (future SC protects, past SC doesn't) |
| `db/migrate/20260304000005_change_ai_enabled_not_null_on_rooms.rb` | H2: новая миграция NOT NULL на ai_enabled |
| `db/schema.rb` | H2: версия 000005, `null: false` на ai_enabled |
| `test/models/scheduled_call_test.rb` | M1: freeze_time граничный тест (30.days.from_now valid, +1.second invalid) |
| `config/initializers/redis.rb` | M2: connect/read/write таймауты в REDIS Wrapper |
| `app/models/user.rb` | L1: `validates :role, inclusion: { in: %w[member admin] }` |
| `test/models/user_test.rb` | L1: +2 теста (невалидная роль, role admin valid) |
