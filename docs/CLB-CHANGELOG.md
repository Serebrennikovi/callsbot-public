# Changelog

Все заметные изменения в проекте документируются здесь.

Формат основан на [Keep a Changelog](https://keepachangelog.com/ru/1.0.0/).

---

## [Не выпущено]

### Добавлено

- 2026-02-24 — **CLB-T004 done**: Api::RoomsController#destroy — завершение комнаты через JSON API. DELETE /api/rooms/:room_name: вызывает LivekitService.delete_room (отключает всех участников), обновляет room.status="ended" + ended_at. Graceful handling при недоступности LiveKit (логирует ошибку, продолжает DB update). Тесты destroy action (4 tests). Routes: добавлен destroy в api namespace
- 2026-02-24 — **CLB-T003 done**: RoomsController — создание и join page (HTML). RoomsController с действиями new, create, show. Форма создания комнаты (new.html.erb), join page с React mount point (show.html.erb). Compensation при DB failure после LiveKit create. Api::RoomsController#token для генерации JWT (null_session, валидация имени). Routes: `/rooms` (new, create, show), `/api/rooms/:room_name/token`. Тесты контроллеров (24 tests)
- 2026-02-24 — **CLB-T002 done**: LivekitService — обёртка над livekit-server-sdk-ruby. Методы: create_room (idempotent, empty_timeout: 300), generate_token (roomJoin, canPublish, canSubscribe, canPublishData, roomAdmin), delete_room, list_rooms. Unit-тесты с mock (9 tests, 18 assertions)
- 2026-02-24 — **CLB-T001 done**: Rails-проект и инфраструктура. Gemfile (livekit-server-sdk, dotenv-rails, rack-attack, sidekiq, sidekiq-cron, connection_pool), esbuild config, .env.example, Redis initializer с ConnectionPool, миграция rooms (room_name unique index, status, topic, ended_at), модель Room с валидациями и scopes, unit-тесты (15 tests, 28 assertions), Docker setup (app + postgres + redis + sidekiq)
- 2026-02-24 — Инициализация проекта: структура docs/, гайды, HANDOFF, ARCHITECTURE
- 2026-02-24 — S02 v3.5: ревью задач T011–T019. Добавлены: DB индексы, toggle_ai auth check, error handling (/call, /schedule confirm), retry-safe reminder logic, RoomCleanupJob фильтр по scheduled_calls, удалён мусор от email invites, исправлена опечатка T015→T016, ai_enabled → S02 в architecture
- 2026-02-24 — S02 v3.6→v3.7: придирчивое ревью задач. Исправлено: T013 зависимость от T014 (build_room_buttons использует CalendarLinkService), T016 transaction для Room+ScheduledCall (предотвращение orphan Room), T017 фильтр rooms.status="active" (не напоминать про ended комнаты), T012 stub TelegramCommandHandler перенесён из заметок в AC, T015 edge case toggle_ai для S01-комнат (silent ignore), T018 заметка про DELETE body parsing в Rails, T019 добавлены error-path тесты (OpenAI failure, reminder skip ended room)
- 2026-02-24 — S02 v3.7: восьмое ревью (придирчивый). Исправлено: T015 добавлена зависимость от T002 (LivekitService для /call), спека S02 — добавлен метод `build_room_buttons(room, host_secret:)` в TelegramBotService, исправлена сигнатура toggle_ai (убран несуществующий параметр ai_button_text → читает room.ai_enabled), добавлен nil-check для callback_query.message (Telegram 48h limit) в спеку S02 и T015, T017 добавлена мягкая зависимость от T016 + заметка про Sidekiq config, T011 заметка про размер L→XL, T013 документирована цепочка зависимостей T011→T014→T013→T015, T019 добавлены тесты TTL expiry и expired message
