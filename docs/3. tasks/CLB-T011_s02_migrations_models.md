# Задача: Миграции и модели для S02

**ID:** CLB-T011
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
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
