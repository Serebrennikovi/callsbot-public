# Передача работы: CallsBot

**Дата:** 2026-02-24
**Статус:** Setup
**Архитектура:** см. [CLB-architecture.md](CLB-architecture.md)
**История:** см. [CLB-CHANGELOG.md](CLB-CHANGELOG.md)
**Последнее обновление:** 2026-03-10 — CLB-T041 (landing-page flow реализован, тесты зелёные, ожидает `$accept`)

---

## Критически важно

| Что | Статус | Пояснение |
|-----|--------|-----------|
| Код Bizdevim | ЗАПРЕЩЁН | Этически нельзя использовать код из remix-of-bizdevim. Только LiveKit SDK (open-source) |
| LiveKit Server | Новый на VPS | Полная независимость от calls.bizdevim.com |

---

## Документация

### Структура папок

| Папка | Назначение |
|-------|------------|
| `docs/1. business requirements/` | Бизнес-требования |
| `docs/2. specifications/` | Технические спецификации |
| `docs/3. tasks/` | Задачи на выполнение |
| `docs/4. guides/` | Гайды и инструкции |
| `docs/5. unsorted/` | Несортированные материалы |
| `docs/6. backlog/` | Отложенные задачи |

### Ключевые документы

| Документ | Описание |
|----------|----------|
| [CLB-architecture.md](CLB-architecture.md) | Архитектура системы |
| [CLB-HANDOFF.md](CLB-HANDOFF.md) | Этот документ — точка входа |
| [CLB-CHANGELOG.md](CLB-CHANGELOG.md) | Журнал изменений |
| [README.md](../README.md) | Обзор проекта |

### Спецификации

| ID | Документ | Описание | Статус | Версия |
|----|----------|----------|--------|--------|
| CLB-S01 | [CLB-S01_video_room_by_link.md](2.%20specifications/CLB-S01_video_room_by_link.md) | Видеокомната по ссылке (Rails + LiveKit + React-остров) | `draft` | v3.0 |
| CLB-S02 | [CLB-S02_telegram_bot.md](2.%20specifications/CLB-S02_telegram_bot.md) | Telegram-бот (/call, /schedule, напоминания, Google Calendar deeplink) | `draft` | v3.7 |
| CLB-S03 | [CLB-S03_ai_agent.md](2.%20specifications/CLB-S03_ai_agent.md) | AI-агент (двухрежимный: Whisper STT + OpenAI Realtime) | `draft` | v3.6 |
| CLB-S04 | [CLB-S04_production_deployment.md](2.%20specifications/CLB-S04_production_deployment.md) | Production deployment на VPS | `draft` | v1.0 |
| CLB-S05 | [CLB-S05_storybook_and_livekit_architecture.md](2.%20specifications/CLB-S05_storybook_and_livekit_architecture.md) | Storybook каталог UI + расширение LiveKit архитектуры | `draft` | v1.1 |

### Справочники

| Документ | Описание |
|----------|----------|
| [sdk_reference.md](5.%20unsorted/sdk_reference.md) | Справочник по SDK: LiveKit, Telegram Bot, livekit-agents |

### Гайды

| Гайд | Описание |
|------|----------|
| [Конвенции документации](4.%20guides/doc_conventions.md) | Конвенции именования документов |
| [Как писать спецификации](4.%20guides/specifications_guide.md) | Как писать спецификации |
| [Декомпозиция](4.%20guides/task_decomposition_guide.md) | Декомпозиция спек на задачи |

---

## Сделано

| Задача | Описание | Дата |
|--------|----------|------|
| CLB-T040 | Консолидация секции `LiveKit в CallsBot` в `CLB-architecture.md` (v4.3): роль LiveKit, lifecycle комнаты, token/role model, realtime events, AI-агент интеграция, operational notes. Консолидация дублей из модульных разделов. CR1: 0C+0H+3M+4L (все 20 утверждений фактически корректны). | 2026-03-09 |
| CLB-T039 | Stories для LiveKit/network-компонентов (`AiVoiceToggle`, `CustomControlBar`, `VideoRoom`, `RoomApp`, `ErrorBoundary`) с изолированными mock-сценариями (connected/reconnecting/disconnected/error, host/guest). Unified `withMockedFetch` decorator. 2 code review passes (CR1: 2H+4M+4L → CR2: 0H+4M+5L). | 2026-03-08 |
| CLB-T038 | Stories для базовых UI-компонентов Storybook: `GuestJoinForm`, `ErrorDisplay`, `LeaveActionDialog` (happy-path + edge/error состояния), сборка `build-storybook` в Docker, runtime-код без изменений. | 2026-03-08 |
| CLB-T037 | Storybook инфраструктура: Storybook 8.6 + `@storybook/react-vite` + Tailwind 4 (`@tailwindcss/vite`) + Docker сервис (порт 6006) + mock-layer LiveKit (`useSyncExternalStore`, scenarios toolbar, reactive track state, error propagation). 4 code review passes (9→10→9→9 issues, финал: 0 CRITICAL/HIGH). | 2026-03-08 |
| CLB-T036 | Единая кнопка Leave + host-диалог: убрана отдельная "End for Everyone", добавлен `LeaveActionDialog` (Cancel/Leave only me/End for everyone), focus trap, AbortController timeout, loading states, room event reset. 2 code review passes (6→2 issues). | 2026-03-08 |
| CLB-T029 | Интеграционные тесты S03: `test/integration/summaries_flow_test.rb` (full flow/idempotency/401/404 + response JSON id) + `agent/tests/test_integration.py` (13 tests: retry, skip, realtime-shutdown, summary-timeout fallback, shutdown-timeout, audio_tasks cleanup, start/shutdown handler registration) | 2026-03-07 |
| CLB-T028 | React AI Voice toggle UI: `AiVoiceToggle` (host button + guest indicator), reliable data message `set_ai_speaking`, ack `ai_speaking_state`, pending+5s timeout, `ai_enabled` prop flow (`/api/token` → RoomApp → VideoRoom → CustomControlBar) | 2026-03-05 |
| CLB-T027 | Python Agent summary pipeline: `generate_summary()` via GPT-4o Chat Completions, shutdown callback (stop_realtime → full transcript → summary → POST), `post_summary()` with retry 1/2/4 on 5xx+connection errors, unit tests (`test_summary`, `test_api_client`, `test_agent_realtime`) | 2026-03-05 |
| CLB-T026 | Python Agent Realtime mode: host-only `set_ai_speaking`, AgentSession start/stop, STT transcript injection (20k), `ai_speaking_state` broadcasts, error fallback, unit tests | 2026-03-05 |
| CLB-T024 | DeliverSummaryJob: отправка meeting summary хосту в Telegram, skip+log для no-host/no-telegram_id, job tests (3 сценария), Docker test run (7 runs, 31 assertions) | 2026-03-05 |
| CLB-T025 | Python Agent STT pipeline: entrypoint `callsbot-ai`, `SttBuffer`, `check_room_info` retry, unit tests, Docker runtime smoke (`python -m agent dev`) | 2026-03-05 |
| CLB-T023 | POST /api/summaries: internal auth + idempotent upsert + enqueue DeliverSummaryJob only on create + tests (201/200/401/404) | 2026-03-05 |
| CLB-T022 | GET /api/rooms/:room_name/info (internal endpoint + reusable authenticate_internal! + tests) | 2026-03-05 |
| CLB-T021 | Миграция call_summaries + модель CallSummary + has_one :call_summary + model tests | 2026-03-05 |
| CLB-T020 | PoC AI pipeline: agent/poc_agent.py + requirements + env template + POC_RESULTS с API фиксацией | 2026-03-05 |
| CLB-T019 | Интеграционные тесты S02: telegram_bot, host_token, rate_limiting, full_flow — 15 AC, 3 code review passes | 2026-03-04 |
| CLB-T017 | SendReminderJob: FOR UPDATE SKIP LOCKED, напоминания за 10 мин, sidekiq-cron каждую минуту, 7 тестов | 2026-03-04 |
| CLB-T016 | /schedule flow: state machine (Redis), NLP (ParseScheduleService), confirm/edit/cancel, GETDEL race fix, HTML escape, 26 тестов | 2026-03-04 |
| CLB-T035 | deploy.sh: validate → git pull → build → restart → migrations (rollback) → cleanup | 2026-03-05 |
| CLB-T034 | E2E prod: /health 200, порт 3001 только localhost, все контейнеры healthy | 2026-03-04 |
| CLB-T033 | Docker build + up: app, sidekiq, postgres, redis — standalone docker-compose.prod.yml | 2026-03-04 |
| CLB-T032 | .env.prod + docker-compose.prod.yml на сервере; LiveKit/Telegram/OpenAI credentials | 2026-03-04 |
| CLB-T031 | ngrok tunnel systemd service (clbcalls.ngrok.app) — активен с 2026-02-27 | 2026-03-04 |
| CLB-T030 | Подготовка сервера: swap 4GB, Docker 29.2.1, SSH-ключ GitHub, jq | 2026-03-04 |
| CLB-T015 | TelegramCommandHandler — /start, /help, /call [topic], /mycalls, toggle_ai callback, schedule flow interruption; 20 tests | 2026-03-04 |
| CLB-T014 | CalendarLinkService (Google Calendar deeplink) + ParseScheduleService (GPT-4o-mini NLP); ruby-openai ~> 7.0 | 2026-03-04 |
| CLB-T013 | TelegramBotService — send_message/typing/edit, join_button, ai_toggle_button, schedule_confirm_buttons, build_room_buttons | 2026-03-04 |
| CLB-T012 | TelegramWebhooksController (webhook, secret-token auth, idempotency, rake set_webhook, stub TelegramCommandHandler) | 2026-03-04 |
| CLB-T011 | Миграции S02 (users, host fields, ai_enabled NOT NULL, scheduled_calls) + модели с валидациями, ассоциации, ConnectionPool, тесты | 2026-03-04 |
| CLB-T009 | Rate limiting (rack-attack: 5 req/min /rooms, 10 req/min /api/token, 5 req/min DELETE, Redis DB 1, fail-open, trusted_proxies security docs, parallel tests isolation, monitoring) | 2026-02-26 |
| CLB-T007 | React-остров видеокомнаты (RoomApp, VideoRoom, CustomControlBar, GuestJoinForm, ErrorDisplay) | 2026-02-25 |
| CLB-T008 | RoomCleanupJob — синхронизация LiveKit ↔ DB (sidekiq-cron every 5 min) | 2026-02-25 |
| CLB-T006 | Frontend-инфраструктура (npm, esbuild, entrypoint, React placeholder) | 2026-02-25 |
| CLB-T005 | Health check endpoint (GET /health), singleflight caching, timeouts | 2026-02-25 |
| CLB-T004 | Api::RoomsController — token + destroy (JSON API), code review fixes | 2026-02-25 |
| CLB-T003 | RoomsController — new, create, show (HTML) + Api::RoomsController#token | 2026-02-24 |
| CLB-T002 | LivekitService — обёртка над LiveKit SDK | 2026-02-24 |
| CLB-T001 | Rails-проект, БД, миграция rooms, зависимости | 2026-02-24 |

---

## Текущая работа

### CLB-S05: Storybook + LiveKit Architecture (P1)

Спека: [CLB-S05_storybook_and_livekit_architecture.md](2.%20specifications/CLB-S05_storybook_and_livekit_architecture.md) (v1.1)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T037](3.%20tasks/Done/S05/CLB-T037_s05_storybook_infrastructure_setup_done.md)~~ | ~~Storybook инфраструктура (Storybook 8 + react-vite builder + Tailwind4 + Docker run mode + `.storybook/mocks`)~~ | L | — | ✅ 2026-03-08 |
| ~~[CLB-T038](3.%20tasks/Done/S05/CLB-T038_s05_storybook_base_components_stories_done.md)~~ | ~~Stories для базовых UI-компонентов без LiveKit context (`GuestJoinForm`, `ErrorDisplay`, `LeaveActionDialog`)~~ | M | T037 | ✅ 2026-03-08 |
| ~~[CLB-T039](3.%20tasks/Done/S05/CLB-T039_s05_storybook_room_flows_and_livekit_mocks_done.md)~~ | ~~Stories для LiveKit/network-компонентов (`AiVoiceToggle`, `CustomControlBar`, `VideoRoom`, `RoomApp`, `ErrorBoundary`)~~ | L | T037 | ✅ 2026-03-08 |
| ~~[CLB-T040](3.%20tasks/Done/S05/CLB-T040_s05_livekit_architecture_section_expansion_done.md)~~ | ~~Консолидация секции `LiveKit в CallsBot` в архитектуре и синхронизация ссылок~~ | S | — | ✅ 2026-03-09 |

### UX Fix: Unified Leave Button (P0)

Спека: [CLB-S02_telegram_bot.md](2.%20specifications/CLB-S02_telegram_bot.md) (v3.8, R14)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T036](3.%20tasks/Done/S02/CLB-T036_s02_unified_leave_button_host_dialog_done.md)~~ | ~~Единая кнопка Leave + host-диалог (заменяет две кнопки Leave/End)~~ | M | T018, T028 | ✅ 2026-03-08 |

### Deploy на VPS (P0 — критично!)

Спека: [CLB-S04_production_deployment.md](2.%20specifications/CLB-S04_production_deployment.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T030](3.%20tasks/Done/S04/CLB-T030_deploy_server_preparation_done.md)~~ | ~~Подготовка сервера (swap, SSH-ключ GitHub)~~ | S | — | ✅ 2026-03-04 |
| ~~[CLB-T031](3.%20tasks/Done/S04/CLB-T031_deploy_ngrok_setup_done.md)~~ | ~~Настройка ngrok tunnel (systemd service)~~ | M | T030 | ✅ 2026-03-04 |
| ~~[CLB-T032](3.%20tasks/Done/S04/CLB-T032_deploy_env_configuration_done.md)~~ | ~~Конфигурация production (.env.prod, docker-compose)~~ | S | T030, T031 | ✅ 2026-03-04 |
| ~~[CLB-T033](3.%20tasks/Done/S04/CLB-T033_deploy_docker_launch_done.md)~~ | ~~Запуск Docker-контейнеров (build, up, migrations)~~ | M | T030, T031, T032 | ✅ 2026-03-04 |
| ~~[CLB-T034](3.%20tasks/Done/S04/CLB-T034_deploy_e2e_testing_done.md)~~ | ~~E2E тестирование на production~~ | S | T033 | ✅ 2026-03-04 |
| ~~[CLB-T035](3.%20tasks/Done/S04/CLB-T035_deploy_automation_script_done.md)~~ | ~~Автоматизация деплоя (deploy.sh script)~~ | S | T033, T034 | ✅ 2026-03-05 |

### UX Fix: Landing page перед видеокомнатой (P0)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| [CLB-T041](3.%20tasks/S01/CLB-T041_s01_landing_page.md) | Landing page перед видеокомнатой (anti-Zoom interception) | M | — | `in_progress` |

### CLB-S01: Видеокомната по ссылке (P0)

Спека: [CLB-S01_video_room_by_link.md](2.%20specifications/CLB-S01_video_room_by_link.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T001](3.%20tasks/Done/S01/CLB-T001_s01_rails_project_setup_done.md)~~ | ~~Rails-проект, БД, миграция rooms, зависимости~~ | L | — | ✅ 2026-02-24 |
| ~~[CLB-T002](3.%20tasks/Done/S01/CLB-T002_s01_livekit_service_done.md)~~ | ~~LivekitService — обёртка над LiveKit SDK~~ | S | T001 | ✅ 2026-02-24 |
| ~~[CLB-T003](3.%20tasks/Done/S01/CLB-T003_s01_rooms_controller_html_done.md)~~ | ~~RoomsController — new, create, show (HTML)~~ | M | T001, T002 | ✅ 2026-02-24 |
| ~~[CLB-T004](3.%20tasks/Done/S01/CLB-T004_s01_api_rooms_controller_done.md)~~ | ~~Api::RoomsController — token, destroy (JSON)~~ | M | T001, T002 | ✅ 2026-02-25 |
| ~~[CLB-T005](3.%20tasks/Done/S01/CLB-T005_s01_health_endpoint_done.md)~~ | ~~Health check endpoint (GET /health)~~ | S | T001, T002 | ✅ 2026-02-25 |
| ~~[CLB-T006](3.%20tasks/Done/S01/CLB-T006_s01_frontend_infrastructure_done.md)~~ | ~~Frontend-инфраструктура (npm, esbuild, entrypoint)~~ | S | T003 | ✅ 2026-02-25 |
| ~~[CLB-T007](3.%20tasks/Done/S01/CLB-T007_s01_react_island_video_room_done.md)~~ | ~~React-компоненты видеокомнаты (RoomApp, VideoRoom, Controls)~~ | M | T006, T004 | ✅ 2026-02-25 |
| ~~[CLB-T008](3.%20tasks/Done/S01/CLB-T008_s01_room_cleanup_job_done.md)~~ | ~~RoomCleanupJob — синхронизация LiveKit ↔ DB~~ | M | T001, T002 | ✅ 2026-02-25 |
| ~~[CLB-T009](3.%20tasks/Done/S01/CLB-T009_s01_rate_limiting_done.md)~~ | ~~Rate limiting (rack-attack)~~ | S | T001, T003, T004 | ✅ 2026-02-26 |
| [CLB-T010](3.%20tasks/S01/CLB-T010_s01_unit_integration_tests.md) | E2E и интеграционные тесты | S | T001–T009 | `needs_review` |

### CLB-S02: Telegram-бот (P0)

Спека: [CLB-S02_telegram_bot.md](2.%20specifications/CLB-S02_telegram_bot.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T011](3.%20tasks/Done/S02/CLB-T011_s02_migrations_models_done.md)~~ | ~~Миграции (users, host fields, ai_enabled, scheduled_calls) + модели с валидациями~~ | L | T001, T008 | ✅ 2026-03-04 |
| ~~[CLB-T012](3.%20tasks/Done/S02/CLB-T012_s02_telegram_webhook_controller_done.md)~~ | ~~TelegramWebhooksController — webhook, auth, idempotency, rake task~~ | M | T011 | ✅ 2026-03-04 |
| ~~[CLB-T013](3.%20tasks/Done/S02/CLB-T013_s02_telegram_bot_service_done.md)~~ | ~~TelegramBotService — отправка сообщений, inline-кнопки~~ | S | T011, T014 | ✅ 2026-03-04 |
| ~~[CLB-T014](3.%20tasks/Done/S02/CLB-T014_s02_calendar_link_service_done.md)~~ | ~~CalendarLinkService + ParseScheduleService (NLP через GPT-4o-mini)~~ | M | T011 | ✅ 2026-03-04 |
| ~~[CLB-T015](3.%20tasks/Done/S02/CLB-T015_s02_telegram_command_handler_done.md)~~ | ~~TelegramCommandHandler — /start, /help, /call, /mycalls, toggle_ai~~ | L | T002, T011–T014 | ✅ 2026-03-04 |
| ~~[CLB-T016](3.%20tasks/Done/S02/CLB-T016_s02_schedule_flow_done.md)~~ | ~~/schedule flow — state machine + NLP + подтверждение + правки~~ | L | T015 | ✅ 2026-03-04 |
| ~~[CLB-T017](3.%20tasks/Done/S02/CLB-T017_s02_send_reminder_job_done.md)~~ | ~~SendReminderJob — напоминания за 10 мин (sidekiq-cron, SKIP LOCKED)~~ | M | T011, T013 (мягко: T016) | ✅ 2026-03-04 |
| ~~[CLB-T018](3.%20tasks/Done/S02/CLB-T018_s02_host_token_end_for_everyone_done.md)~~ | ~~Host Token + End for Everyone (API + frontend)~~ | M | T004, T007, T011 | ✅ 2026-03-04 |
| ~~[CLB-T019](3.%20tasks/Done/S02/CLB-T019_s02_integration_tests_done.md)~~ | ~~Интеграционные тесты S02 (все flow)~~ | M | T011–T018 | ✅ 2026-03-04 |

### CLB-S03: AI-агент в звонке (P1)

Спека: [CLB-S03_ai_agent.md](2.%20specifications/CLB-S03_ai_agent.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| ~~[CLB-T020](3.%20tasks/Done/S03/CLB-T020_s03_poc_ai_pipeline_done.md)~~ | ~~PoC — валидация AI pipeline (STT, Realtime, инжект контекста). **Блокер для T025–T027**~~ | L | LiveKit dev | ✅ 2026-03-05 |
| ~~[CLB-T021](3.%20tasks/Done/S03/CLB-T021_s03_call_summaries_migration_done.md)~~ | ~~Миграция call_summaries + модель CallSummary (unique index на room_id)~~ | S | T001 | ✅ 2026-03-05 |
| ~~[CLB-T022](3.%20tasks/Done/S03/CLB-T022_s03_rooms_info_endpoint_done.md)~~ | ~~GET /api/rooms/:room_name/info — internal endpoint для агента~~ | S | T001, T004 | ✅ 2026-03-05 |
| ~~[CLB-T023](3.%20tasks/Done/S03/CLB-T023_s03_summaries_controller_done.md)~~ | ~~Api::SummariesController — POST /api/summaries (idempotent upsert)~~ | M | T021, T022 | ✅ 2026-03-05 |
| ~~[CLB-T024](3.%20tasks/Done/S03/CLB-T024_s03_deliver_summary_job_done.md)~~ | ~~DeliverSummaryJob — отправка саммари хосту в Telegram~~ | S | T023, T013 | ✅ 2026-03-05 |
| ~~[CLB-T025](3.%20tasks/Done/S03/CLB-T025_s03_python_agent_stt_done.md)~~ | ~~Python Agent: STT pipeline (Whisper, SttBuffer, check_room_info)~~ | M | T020 | ✅ 2026-03-05 |
| ~~[CLB-T026](3.%20tasks/Done/S03/CLB-T026_s03_python_agent_realtime_done.md)~~ | ~~Python Agent: Realtime mode + speaking toggle (data messages)~~ | M | T025 | ✅ 2026-03-05 |
| ~~[CLB-T027](3.%20tasks/Done/S03/CLB-T027_s03_python_agent_summary_done.md)~~ | ~~Python Agent: генерация саммари (GPT-4o) + POST в Rails (retry)~~ | M | T025, T023 | ✅ 2026-03-05 |
| ~~[CLB-T028](3.%20tasks/Done/S03/CLB-T028_s03_ai_voice_toggle_ui_done.md)~~ | ~~React: кнопка AI Voice toggle в CustomControlBar (host-only)~~ | S | T007, T018 | ✅ 2026-03-05 |
| ~~[CLB-T029](3.%20tasks/Done/S03/CLB-T029_s03_integration_tests_done.md)~~ | ~~Интеграционные тесты S03 (Rails + Python, full flow)~~ | M | T020–T028 | ✅ 2026-03-05 |

---

## Backlog

| Задача | Описание | Статус |
|--------|----------|--------|
| — | ActionCable для live room status | `backlog` |
| — | TG группы (бот в групповых чатах) | `backlog` |
| — | Google Calendar интеграция | `backlog` |

---

## Запуск

### Prerequisites

- **Docker** и **Docker Compose** — единственное требование
- **Python 3.10+** — для AI агента (S03, запускается отдельно)

> **ВАЖНО:** НЕ устанавливать Ruby, PostgreSQL, Redis, Node.js локально. Вся разработка через Docker.

### Quick Start

```bash
# 1. Configure environment
cp .env.example .env
# Edit .env with your keys

# 2. Build and start
docker compose up -d postgres redis
docker compose build app
docker compose run --rm app bundle install
docker compose run --rm app npm install
docker compose run --rm app bin/rails db:create db:migrate

# 3. Start all services
docker compose up

# App: http://localhost:3000
```

### Тестирование

```bash
docker compose run --rm -e RAILS_ENV=test app bin/rails db:create db:migrate
docker compose run --rm -e RAILS_ENV=test app bin/rails test
```

---

## Правила для AI-агента

### Выбор следующей задачи

1. Проверить секцию "Текущая работа"
2. Приоритеты сверху вниз
3. Пропускать `done` и зачёркнутые
4. Выбрать первую задачу со статусом `draft` или `pending`

### Завершение задачи

1. Выполнить все критерии приёмки
2. Перенести task-файл в `docs/3. tasks/Done/SNN/` и добавить суффикс `_done.md` (не в корень `Done/`)
3. Обновить статус/ссылку в CLB-HANDOFF.md
4. Добавить запись в CLB-CHANGELOG.md

### Git-коммиты

1. **Коммитить ТОЛЬКО по явной просьбе пользователя**
2. **НЕ коммитить только документацию** без изменений в коде

---

## Контекст проекта

**CallsBot** — standalone видеозвонки с AI-ассистентом и Telegram-ботом.

**Tech Stack:**
- Backend: Ruby on Rails 7+
- Frontend: Rails views + Hotwire/Stimulus + LiveKit JS SDK
- AI Agent: Python (livekit-agents + OpenAI Realtime)
- Database: PostgreSQL
- Jobs: Sidekiq + Redis
- Video: LiveKit (self-hosted на VPS)
- Bot: Telegram Bot API

**Ссылки:**
- Repo: https://github.com/Serebrennikovi/callsbot

---

_Последнее обновление: 2026-03-08 (CLB-T039 accepted — Stories для LiveKit/network-компонентов done)_
