# Передача работы: CallsBot

**Дата:** 2026-02-24
**Статус:** Setup
**Архитектура:** см. [CLB-architecture.md](CLB-architecture.md)
**История:** см. [CLB-CHANGELOG.md](CLB-CHANGELOG.md)
**Последнее обновление:** 2026-02-24 — CLB-T004 done (Api::RoomsController#destroy)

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
| CLB-T004 | Api::RoomsController#destroy — завершение комнаты (JSON API) | 2026-02-24 |
| CLB-T003 | RoomsController — new, create, show (HTML) + Api::RoomsController#token | 2026-02-24 |
| CLB-T002 | LivekitService — обёртка над LiveKit SDK | 2026-02-24 |
| CLB-T001 | Rails-проект, БД, миграция rooms, зависимости | 2026-02-24 |

---

## Текущая работа

### CLB-S01: Видеокомната по ссылке (P0)

Спека: [CLB-S01_video_room_by_link.md](2.%20specifications/CLB-S01_video_room_by_link.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| [CLB-T001](3.%20tasks/CLB-T001_rails_project_setup.md) | Rails-проект, БД, миграция rooms, зависимости | L | — | `done` |
| [CLB-T002](3.%20tasks/CLB-T002_livekit_service.md) | LivekitService — обёртка над LiveKit SDK | S | T001 | `done` |
| ~~[CLB-T003](3.%20tasks/Done/CLB-T003_rooms_controller_html_done.md)~~ | ~~RoomsController — new, create, show (HTML)~~ | M | T001, T002 | ✅ 2026-02-24 |
| [CLB-T004](3.%20tasks/CLB-T004_api_rooms_controller.md) | Api::RoomsController — token, destroy (JSON) | M | T001, T002 | `done` |
| [CLB-T005](3.%20tasks/CLB-T005_health_endpoint.md) | Health check endpoint (GET /health) | S | T001, T002 | `draft` |
| [CLB-T006](3.%20tasks/CLB-T006_frontend_infrastructure.md) | Frontend-инфраструктура (npm, esbuild, entrypoint) | S | T003 | `draft` |
| [CLB-T007](3.%20tasks/CLB-T007_react_island_video_room.md) | React-компоненты видеокомнаты (RoomApp, VideoRoom, Controls) | M | T006, T004 | `draft` |
| [CLB-T008](3.%20tasks/CLB-T008_room_cleanup_job.md) | RoomCleanupJob — синхронизация LiveKit ↔ DB | M | T001, T002 | `draft` |
| [CLB-T009](3.%20tasks/CLB-T009_rate_limiting.md) | Rate limiting (rack-attack) | S | T001, T003, T004 | `draft` |
| [CLB-T010](3.%20tasks/CLB-T010_unit_integration_tests.md) | E2E и интеграционные тесты | S | T001–T009 | `draft` |

### CLB-S02: Telegram-бот (P0)

Спека: [CLB-S02_telegram_bot.md](2.%20specifications/CLB-S02_telegram_bot.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| [CLB-T011](3.%20tasks/CLB-T011_s02_migrations_models.md) | Миграции (users, host fields, ai_enabled, scheduled_calls) + модели с валидациями | L | T001, T008 | `draft` |
| [CLB-T012](3.%20tasks/CLB-T012_telegram_webhook_controller.md) | TelegramWebhooksController — webhook, auth, idempotency, rake task | M | T011 | `draft` |
| [CLB-T013](3.%20tasks/CLB-T013_telegram_bot_service.md) | TelegramBotService — отправка сообщений, inline-кнопки | S | T011, T014 | `draft` |
| [CLB-T014](3.%20tasks/CLB-T014_calendar_link_service.md) | CalendarLinkService + ParseScheduleService (NLP через GPT-4o-mini) | M | T011 | `draft` |
| [CLB-T015](3.%20tasks/CLB-T015_telegram_command_handler.md) | TelegramCommandHandler — /start, /help, /call, /mycalls, toggle_ai | L | T002, T011–T014 | `draft` |
| [CLB-T016](3.%20tasks/CLB-T016_schedule_flow.md) | /schedule flow — state machine + NLP + подтверждение + правки | L | T015 | `draft` |
| [CLB-T017](3.%20tasks/CLB-T017_send_reminder_job.md) | SendReminderJob — напоминания за 10 мин (sidekiq-cron, SKIP LOCKED) | M | T011, T013 (мягко: T016) | `draft` |
| [CLB-T018](3.%20tasks/CLB-T018_host_token_end_for_everyone.md) | Host Token + End for Everyone (API + frontend) | M | T004, T007, T011 | `draft` |
| [CLB-T019](3.%20tasks/CLB-T019_s02_integration_tests.md) | Интеграционные тесты S02 (все flow) | M | T011–T018 | `draft` |

### CLB-S03: AI-агент в звонке (P1)

Спека: [CLB-S03_ai_agent.md](2.%20specifications/CLB-S03_ai_agent.md)

| Задача | Описание | Размер | Зависит от | Статус |
|--------|----------|--------|------------|--------|
| [CLB-T020](3.%20tasks/CLB-T020_s03_poc_ai_pipeline.md) | PoC — валидация AI pipeline (STT, Realtime, инжект контекста). **Блокер для T025–T027** | L | LiveKit dev | `draft` |
| [CLB-T021](3.%20tasks/CLB-T021_s03_call_summaries_migration.md) | Миграция call_summaries + модель CallSummary (unique index на room_id) | S | T001 | `draft` |
| [CLB-T022](3.%20tasks/CLB-T022_s03_rooms_info_endpoint.md) | GET /api/rooms/:room_name/info — internal endpoint для агента | S | T001, T004 | `draft` |
| [CLB-T023](3.%20tasks/CLB-T023_s03_summaries_controller.md) | Api::SummariesController — POST /api/summaries (idempotent upsert) | M | T021, T022 | `draft` |
| [CLB-T024](3.%20tasks/CLB-T024_s03_deliver_summary_job.md) | DeliverSummaryJob — отправка саммари хосту в Telegram | S | T023, T013 | `draft` |
| [CLB-T025](3.%20tasks/CLB-T025_s03_python_agent_stt.md) | Python Agent: STT pipeline (Whisper, SttBuffer, check_room_info) | M | T020 | `draft` |
| [CLB-T026](3.%20tasks/CLB-T026_s03_python_agent_realtime.md) | Python Agent: Realtime mode + speaking toggle (data messages) | M | T025 | `draft` |
| [CLB-T027](3.%20tasks/CLB-T027_s03_python_agent_summary.md) | Python Agent: генерация саммари (GPT-4o) + POST в Rails (retry) | M | T025, T023 | `draft` |
| [CLB-T028](3.%20tasks/CLB-T028_s03_ai_voice_toggle_ui.md) | React: кнопка AI Voice toggle в CustomControlBar (host-only) | S | T007, T018 | `draft` |
| [CLB-T029](3.%20tasks/CLB-T029_s03_integration_tests.md) | Интеграционные тесты S03 (Rails + Python, full flow) | M | T020–T028 | `draft` |

### Deploy на VPS (P1)

| Задача | Описание | Статус |
|--------|----------|--------|
| — | Caddy, systemd (Rails + AI Agent), LiveKit server, agent/README.md | `pending` |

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
2. Обновить статус в CLB-HANDOFF.md
3. Добавить запись в CLB-CHANGELOG.md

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

_Последнее обновление: 2026-02-24 (CLB-T004 done — Api::RoomsController#destroy)_
