# Architecture: CallsBot

> Standalone видеозвонки с AI-агентом и Telegram-ботом.
> **Статус:** active
> **Последнее обновление:** 2026-03-09 (v4.3 — консолидирована секция LiveKit в CallsBot)

---

## Диаграмма системы

```
┌──────────────────────────────────────────────────────────────────────┐
│                              VPS                                     │
│                                                                      │
│  ┌──────────────────────────────┐  ┌──────────────────────────┐     │
│  │   Ingress (production)       │  │   LiveKit Server         │     │
│  │   ngrok tunnel (systemd)     │  │   self-hosted on VPS     │     │
│  │                              │  │   :7880                  │     │
│  │   clbcalls.ngrok.app → :3000 │  │   :7881-7892 (RTC), :3478│    │
│  │   (Rails app only)           │  │                          │     │
│  └──────────┬───────────────────┘  └──────────────────────────┘     │
│             │                                  ▲                     │
│         ┌───┴───┐                              │                     │
│         ▼       ▼                   ┌──────────┴─────────────┐      │
│  ┌──────────────┐                   │  Python AI Agent       │      │
│  │  Rails App   │                   │  (livekit-agents)      │      │
│  │              │                   │  (OpenAI Realtime)     │      │
│  │  + Sidekiq   │                   │                        │      │
│  └──────┬───────┘                   └──────────┬─────────────┘      │
│         │                                      │                     │
│         ▼                                      │                     │
│  ┌──────────────┐  ┌──────────────┐            │                     │
│  │  PostgreSQL  │  │    Redis     │            │                     │
│  │  :5432       │  │    :6379     │            │                     │
│  └──────────────┘  └──────────────┘            │                     │
│                                                │                     │
│         ┌──────────────────────────────────────┘                     │
│         │ HTTP (X-Internal-Secret)                                   │
│         ▼                                                            │
│  ┌────────────────────────────────────────────────────────────┐     │
│  │  Rails API                                                  │     │
│  │  POST /api/summaries  ← Agent posts call summaries          │     │
│  └────────────────────────────────────────────────────────────┘     │
└──────────────────────────────────────────────────────────────────────┘
                          │
                          │ Telegram Bot API (webhook)
                          ▼
                   ┌──────────────┐
                   │   Telegram   │
                   │              │
                   │  /call       │
                   │  /schedule   │
                   │  /mycalls    │
                   └──────────────┘
```

---

## LiveKit в CallsBot

Секция описывает только текущее поведение runtime в коде (`app/`, `agent/`) без roadmap-допущений.

### Роль LiveKit и границы ответственности

- LiveKit отвечает за RTC-сессию (медиа, участники, data messages), но не за бизнес-статус звонка.
- Rails отвечает за бизнес-состояние комнаты (`rooms.status`, `host_secret`, `ai_enabled`) и выдачу JWT.
- Frontend (React-остров) управляет клиентским UX поверх событий LiveKit (`connected/reconnecting/disconnected`).
- Python AI Agent подключается в LiveKit как worker и общается с Rails по internal HTTP (`X-Internal-Secret`).

### Lifecycle комнаты

1. Создание:
   - Web-flow (`RoomsController#create`): сначала `LivekitService.create_room`, затем запись `rooms`.
   - Telegram `/call` (`TelegramCommandHandler#handle_call`): аналогично, сначала `create_room`, затем `rooms`.
   - Telegram `/schedule` (`do_schedule_confirm`): создаются только `rooms + scheduled_calls`; комната в LiveKit появится позже.
2. Первый join:
   - `POST /api/rooms/:room_name/token` (в транзакции с `Room.lock`) проверяет `rooms.status=active`, затем вызывает idempotent `LivekitService.create_room`.
   - Это даёт lazy-create для scheduled flow и защиту от гонки с `DELETE /api/rooms/:room_name`.
3. Завершение:
   - `Leave room` отключает только локального участника (`room.disconnect()`).
   - `End for everyone` вызывает `DELETE /api/rooms/:room_name` с `host_secret`; backend делает atomic `room.end!` и best-effort `LivekitService.delete_room`.
4. Фоновая синхронизация:
   - `RoomCleanupJob` (каждые 5 минут) сверяет активные DB-комнаты с `LivekitService.list_rooms`.
   - Комнаты, отсутствующие в LiveKit, помечаются `ended`; комнаты с future `scheduled_calls` исключаются из cleanup.

### Token и role model

- JWT генерируется в `LivekitService.generate_token` с `roomJoin/canPublish/canSubscribe/canPublishData=true`.
- `roomAdmin=true` выдаётся только при валидном `host_secret`; иначе участник получает guest-права.
- Identity префиксы: `host_*` и `guest_*` (используются и как fallback для host-авторизации в agent runtime).
- Internal endpoint `GET /api/rooms/:room_name/info` возвращает `has_host` (`host_id || host_secret`) и `ai_enabled`.

### Realtime-события и UX-поведение

- `VideoRoom` прокидывает callbacks `onReconnecting`, `onConnected`, `onDisconnected` из `LiveKitRoom` в `RoomApp`.
- `RoomApp` держит state machine `idle → joining → connected/reconnecting → ended|error`.
- `CustomControlBar` сбрасывает leave-flow при `RoomEvent.Reconnecting`/`RoomEvent.Disconnected`.
- `AiVoiceToggle` отправляет reliable data message `{type: "set_ai_speaking", enabled: boolean}`.
- Если комната ещё не `Connected`, toggle-операция ставится в очередь (таймаут подключения 15s); после отправки ждётся ack `ai_speaking_state` (таймаут 5s).

### Интеграция с AI-агентом

- Перед `ctx.connect()` агент вызывает `check_room_info`; комнаты без host или с `ai_enabled=false` пропускаются.
- Базовый режим: STT-only (`AutoSubscribe.AUDIO_ONLY`, Whisper STT, накопление транскрипта в `SttBuffer`).
- Realtime режим включается/выключается только сообщением хоста `set_ai_speaking`.
- Host-проверка в `agent/agent.py`: `permissions.room_admin|roomAdmin`, fallback по identity `host_*` для SDK-совместимости.
- Агент публикует состояние `ai_speaking_state` в комнату; при ошибках отдаёт `enabled:false` + `error`.
- На shutdown: stop realtime (если активен) → summary generation (`generate_summary`) → `POST /api/summaries` (retry 1/2/4s на transient errors). Если summary недоступен, отправляется transcript-only payload.
- Rails `Api::SummariesController` выполняет idempotent upsert по unique `room_id` и enqueue `DeliverSummaryJob` только на первом создании записи.

### Operational notes

- Критичные env для LiveKit-контура: `LIVEKIT_URL`, `LIVEKIT_WS_URL`, `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET`, `INTERNAL_SECRET`, `RAILS_API_URL`.
- Production AI worker идёт вне `docker-compose` через `callsbot-ai.service`; watchdog: `callsbot-ai-monitor.timer`.
- `/health` включает проверку LiveKit через `LivekitService.list_rooms` (с сервисными timeout).
- Типовые деградации:
  - LiveKit недоступен: token/create/delete операции возвращают service errors, room может завершиться только на DB-стороне.
  - Невалидный `host_secret`: `DELETE /api/rooms/:room_name` возвращает `401 Unauthorized`.
  - Отсутствует `INTERNAL_SECRET`: AI worker не стартует и не сможет пройти internal auth.

### Консолидация дублирующих фрагментов

- Удалено как дубль:
  - Детализированный разбор LiveKit lifecycle/token/destroy из bullet `Api::RoomsController` в разделе `Ключевые модули`.
  - Развёрнутый runtime-разбор STT/Realtime/data-messages из раздела `Python AI Agent`.
- Заменено ссылкой на эту секцию:
  - `Api::RoomsController` и `Python AI Agent` теперь дают краткое описание и отправляют к `LiveKit в CallsBot`.
  - `CustomControlBar` в модульном списке оставлен как инвентарь компонента, а поведенческие детали перенесены сюда.
- Оставлено без изменений (с обоснованием):
  - `LivekitService` и `RoomCleanupJob` остаются в `Ключевые модули` как инженерная карта кода (что где находится), без повторного deep-dive.

Связанные спецификации и справочник: [CLB-S01](2.%20specifications/CLB-S01_video_room_by_link.md), [CLB-S02](2.%20specifications/CLB-S02_telegram_bot.md), [CLB-S03](2.%20specifications/CLB-S03_ai_agent.md), [sdk_reference.md](5.%20unsorted/sdk_reference.md).

---

## Production Server (Max)

| Параметр | Значение |
|----------|----------|
| **IP** | 65.108.154.202 |
| **Провайдер** | Hetzner Cloud (Helsinki, hel1) |
| **OS** | Ubuntu 24.04 LTS |
| **CPU/RAM/Disk** | 2 vCPU / 2 GB / 38 GB SSD |
| **Docker** | 29.2.1, Compose v5.0.2 |
| **Путь проекта** | `/app/callsbot/` |
| **Ingress** | ngrok tunnel (systemd): `clbcalls.ngrok.app` → `:3000` |
| **AI worker runtime** | systemd: `callsbot-ai.service` (`python -m agent start`) |

### SSH доступ

```bash
ssh -i ~/.ssh/max_server root@65.108.154.202
```

### Deploy

```bash
# На сервере:
cd /app/callsbot && bash scripts/deploy.sh
# git pull → build (+ Storybook static) → restart → migrations → health check → Storybook check
```

### AI Agent Runtime (production)

- AI-агент запускается **вне docker-compose** как отдельный systemd unit: `callsbot-ai.service`
- Команда: `/app/callsbot/.venv-agent/bin/python -m agent start` (`PYTHONPATH=/app/callsbot`)
- `AGENT_NAME` в unit-файле задан пустым (`Environment=AGENT_NAME=`), чтобы worker принимал room-jobs с `agentName: ""` от LiveKit auto-dispatch
- Переменные берутся из `/app/callsbot/.env.prod`
- `INTERNAL_SECRET` обязателен: без него agent не может пройти `X-Internal-Secret` auth к `GET /api/rooms/:room_name/info` и `POST /api/summaries`
- Internal HTTP вызовы агента к Rails идут с `X-Forwarded-Proto: https`, чтобы избежать `301` от `force_ssl` при `RAILS_API_URL=http://127.0.0.1:3000`
- Реализация realtime mode в `agent/agent.py` поддерживает разные SDK-подписи `RealtimeModel`/`AgentSession.start` (совместимость с API drift в `livekit-agents` 1.x)
- Host authorization в `data_received` учитывает API drift SDK: сначала `test-token|roomAdmin`, затем fallback по identity `host_*`
- STT final-event parser учитывает несколько форматов (`final_transcript`, `SpeechEventType.FINAL_TRANSCRIPT`, enum-like `.name/.value`) для совместимости с версиями SDK
- Автомониторинг: `callsbot-ai-monitor.timer` (каждую минуту проверяет `callsbot-ai.service` и перезапускает при `inactive`)
- Подробный разбор production-инцидента AI toggle (2026-03-08): `docs/5. unsorted/CLB-AI-toggle-production-incident-2026-03-08.md`

Операционные команды:
```bash
# Статус и логи
systemctl status callsbot-ai.service --no-pager
journalctl -u callsbot-ai.service -n 100 --no-pager

# Watchdog
systemctl status callsbot-ai-monitor.timer --no-pager
systemctl list-timers | grep callsbot-ai-monitor
```

### Соседние сервисы на том же сервере

| Сервис | Порт | Описание |
|--------|------|----------|
| 3X-UI (VPN) | 443 | VLESS Reality + Xray |
| tmb-bot (TGB) | 5432 | Telegram MCP Bridge |
| Sternmeister | 8000 | WhatsApp bot (ngrok) |

---

## Dev Environment (Docker)

Вся разработка ведётся через Docker. НЕ устанавливать Ruby, PostgreSQL, Redis, Node.js локально.

```
docker-compose.yml
├── app          (Dockerfile.dev: Ruby 3.2 + Node.js 20)
├── postgres     (postgres:15-alpine)
├── redis        (redis:7-alpine)
├── sidekiq      (Dockerfile.dev, command: bundle exec sidekiq)
├── storybook    (Dockerfile.dev, command: npm run storybook, порт 6006)
└── agent-test   (agent/Dockerfile.test: Python 3.11, profile: test)
```

Ключевые команды:
```bash
docker compose up                    # все сервисы
docker compose run --rm app bin/rails test  # Rails тесты
docker compose run --rm agent-test   # Python agent тесты
docker compose run --rm app bin/rails db:migrate  # миграции
docker compose logs sidekiq          # логи sidekiq
```

Файлы:
- `docker-compose.yml` — dev-среда
- `Dockerfile.dev` — dev-контейнер
- `Dockerfile` — production image (включает `build-storybook → public/storybook/`)
- `docker-compose.prod.yml` — production compose
- `scripts/deploy.sh` — deploy automation (build/up/migrate/rollback + Storybook verify)

### Storybook (каталог UI-компонентов)

- **Dev:** `docker compose up storybook` → `http://localhost:6006`
- **Prod:** статическая сборка встроена в Docker image → `https://clbcalls.ngrok.app/storybook/`
- **Сборка:** `npm run build-storybook -- -o public/storybook` (запускается в `Dockerfile` при `docker build`)
- **Раздача:** Rails `public_file_server` отдаёт файлы из `public/storybook/` как статику
- **Проверки:**
  - `deploy.sh` — HTTP check `GET /storybook/index.html` (200 ожидается)
  - `playwright-smoke.js` — навигация на `/storybook/index.html` + скриншот
  - `playwright-storybook.js` — полный прогон всех stories (38 штук) с рендер-проверкой
- **Mock-слой:** `.storybook/mocks/` подменяет `@livekit/components-react` и `livekit-client` для изоляции от LiveKit сервера
- **Stories:** `app/javascript/components/*.stories.jsx` + `.storybook/stories/`
- Конфиг: `.storybook/main.js` (Vite + Tailwind 4 + LiveKit alias mocking)

---

## Tech Stack

| Слой | Технология |
|------|------------|
| Backend | Ruby on Rails 7.1 |
| Frontend | Rails views + Hotwire (Turbo + Stimulus) |
| Video Room UI | React-остров (`@livekit/components-react`) — только страница комнаты |
| JS Bundler | esbuild (jsbundling-rails) |
| CSS | Tailwind CSS + @livekit/components-styles |
| Database | PostgreSQL 15+ |
| Jobs | Sidekiq + Redis + sidekiq-cron |
| Video | LiveKit Server (self-hosted) + livekit-client JS |
| AI Agent | Python 3.10+, livekit-agents, OpenAI Realtime API |
| NLP | GPT-4o-mini (парсинг /schedule) через ruby-openai |
| TG Bot | telegram-bot-ruby, webhook mode |
| Ingress (prod) | ngrok tunnel (systemd), Caddy как альтернатива |

---

## Database Schema

```
users (CLB-S02)
├── id: bigint (PK)
├── telegram_id: bigint (unique, not null)
├── telegram_username: string
├── name: string (not null)
├── role: string (default: "member")
├── language_code: string (default: "en")
└── timestamps

rooms (CLB-S01, extended in S02)
├── id: bigint (PK)
├── room_name: string (unique, not null)
├── host_id: FK → users (nullable, added in S02)
├── host_secret: string (nullable, added in S02)
├── ai_enabled: boolean (default: true, added in S02)
├── status: string (active/ended)
├── topic: string
├── ended_at: datetime
└── timestamps

scheduled_calls (CLB-S02)
├── id: bigint (PK)
├── user_id: FK → users (not null)
├── room_id: FK → rooms (not null)  # Room DB-запись создаётся сразу. LiveKit room — лениво при первом join
├── topic: string (not null)
├── scheduled_at: datetime (not null)
├── telegram_chat_id: bigint (not null)
├── reminder_sent: boolean (default: false)
└── timestamps

call_summaries (CLB-S03)
├── id: bigint (PK)
├── room_id: FK → rooms (not null, unique)  # Один саммари на комнату
├── summary_text: text (not null)
├── transcript_text: text (nullable)
└── timestamps
```

### Порядок миграций

| Спека | Миграции |
|-------|----------|
| S01 | `create_rooms` |
| S02 | `create_users`, `add_host_fields_to_rooms`, `add_ai_enabled_to_rooms`, `create_scheduled_calls` |
| S03 | `create_call_summaries` |

---

## Ключевые модули

### 1. Rails App

**Контроллеры:**
- `RoomsController` — new, create, show (join page). Turbo visit control disabled на rooms#show. LIVEKIT_WS_URL validation
- `HealthController` — GET /health (PostgreSQL + Redis + LiveKit connectivity, singleflight pattern с mutex, 60s TTL cache, timeouts: PG 5s, Redis 3s, LiveKit 5s)
- `TelegramWebhooksController` — обработка TG команд и callback_query (с idempotency по update_id)
- `Api::RoomsController` — token/destroy/info endpoint'ы для room runtime (`protect_from_forgery with: :null_session`). Детали lifecycle, host auth и room roles — в секции `LiveKit в CallsBot`
- `Api::SummariesController` — приём саммари от AI агента (idempotent, unique constraint)

**Сервисы:**
- `LivekitService` — обёртка над livekit-server-sdk-ruby. Thread-safe singleton (Mutex), Faraday timeouts (open: 3s, read: 5s). Методы: create_room, generate_token, delete_room, list_rooms
- `TelegramBotService` — отправка сообщений в TG, inline-кнопки
- `TelegramCommandHandler` — роутинг команд, state machine для /schedule
- `ParseScheduleService` — NLP-парсинг /schedule через GPT-4o-mini
- `CalendarLinkService` — генерация Google Calendar deeplink

**Background Jobs:**
- `RoomCleanupJob` — синхронизация LiveKit ↔ DB (каждые 5 мин через sidekiq-cron, distributed lock через Redis, проверяет active rooms старше 10 мин, исключает scheduled rooms с будущими звонками)
- `SendReminderJob` — напоминания за 10 мин (cron каждую минуту, `FOR UPDATE SKIP LOCKED`)
- `DeliverSummaryJob` — отправка саммари в TG после звонка

### 2. Frontend

**React-остров (только rooms#show):**
- `RoomApp.jsx` — root, state machine (idle → joining → connected/reconnecting → error/ended), fetch timeout 30s, atomic state updates
- `GuestJoinForm.jsx` — ввод имени (1-30 символов, Latin + Cyrillic, trimmed validation)
- `VideoRoom.jsx` — `<LiveKitRoom>` + `<GridLayout>` + `<RoomAudioRenderer>`, loading/error state, participant.sid keys
- `CustomControlBar.jsx` — mic/camera/screenshare + leave flow + `AiVoiceToggle` (поведенческие детали см. `LiveKit в CallsBot`)
- `ErrorBoundary.jsx` — React Error Boundary для graceful error handling

**Остальные страницы:** Rails views + Hotwire (Turbo + Stimulus)

### 3. Python AI Agent (двухрежимный pipeline)

- Worker подключается к room job только после `check_room_info` (нужен host + `ai_enabled=true`)
- Режимы: STT-only по умолчанию, Realtime включается data message `set_ai_speaking` от хоста
- На shutdown публикуется summary/transcript в Rails (`POST /api/summaries`) с retry
- Детали event-потока, host auth fallback и operational guardrails — в секции `LiveKit в CallsBot`

### 4. Telegram Bot

- Webhook mode (POST /telegram/webhook) с idempotency (update_id в Redis)
- Команды: /start, /call, /schedule, /mycalls, /help
- /schedule: свободный текст → NLP парсинг → подтверждение inline-кнопками. Room DB-запись создаётся сразу, LiveKit room — лениво при первом join
- Inline-кнопки: URL (Join Room) и callback (schedule confirm/edit/cancel)
- Google Calendar deeplink — inline URL-кнопка в TG
- "End for Everyone" — только для хоста (roomAdmin) в CustomControlBar
- Redis connection через ConnectionPool (не deprecated Redis.current)
- Schedule flow TTL: 30 минут

---

## Rate Limiting (rack-attack)

| Endpoint | Limit | Period | Scope |
|----------|-------|--------|-------|
| POST /rooms | 5 requests | 60s | per IP |
| POST /api/rooms/:room_name/token | 10 requests | 60s | per IP |
| DELETE /api/rooms/:room_name | 5 requests | 60s | per IP |

**Конфигурация:**
- Лимиты соответствуют CLB-S01: 5/10/5 req/min per IP
- Test environment: MemoryStore per worker (namespace isolation для parallel tests)
- Production: временно MemoryStore (см. TODO в `production.rb`/`rack_attack.rb`), план возврата на Redis DB 1
- `trusted_proxies` настроены для корректного req.ip за reverse proxy ingress

---

## Redis Database Separation

| Database | Назначение | Конфигурация |
|----------|-----------|--------------|
| DB 0 | Sidekiq jobs + app Redis state | `REDIS_URL` (`REDIS_POOL`, `REDIS`) |
| DB 1 | Rack::Attack throttle counters | Плановая конфигурация (в коде временно MemoryStore) |
| DB 2 | Rails.cache (production) | Плановая конфигурация (в коде временно MemoryStore) |

> **Обоснование:** Разделение DB снижает interference между INCR/throttle и job queues. На текущем этапе production использует MemoryStore как временный fallback до возврата на RedisCacheStore.

---

## Аутентификация

| Контекст | Механизм |
|----------|----------|
| Browser → Join page | Публичный доступ (знание room_name) |
| Browser → Token API | Валидация name; host_secret → roomAdmin |
| Browser → DELETE API | `host_secret` для room с host_id; для legacy S01 room без host_id — идемпотентный end без auth |
| TG Bot → Rails | Telegram webhook secret_token |
| Rails → LiveKit | LiveKit API Key + Secret |
| Agent → LiveKit | LiveKit API Key + Secret |
| AI Agent → Rails API | X-Internal-Secret header |
| Rails → OpenAI | OPENAI_API_KEY (ruby-openai) |
| Agent → OpenAI | OPENAI_API_KEY (python openai) |

---

## Environment Variables

```bash
# Rails
RAILS_ENV=production
SECRET_KEY_BASE=...
DATABASE_URL=postgres://...

# Application
APP_BASE_URL=https://clbcalls.ngrok.app

# LiveKit (self-hosted)
LIVEKIT_URL=https://calls.callsbot.com
LIVEKIT_WS_URL=wss://calls.callsbot.com
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...

# Telegram
TELEGRAM_BOT_TOKEN=...
TELEGRAM_WEBHOOK_SECRET=...

# Redis
REDIS_URL=redis://127.0.0.1:6379/0  # DB 0 actively used (Sidekiq + app Redis)
# DB 1/DB 2 planned for Rack::Attack/Rails.cache after RedisCacheStore fix

# Internal
INTERNAL_SECRET=...
RAILS_API_URL=http://127.0.0.1:3000  # for agent -> Rails API

# OpenAI (для NLP-парсинга /schedule + AI agent summaries)
OPENAI_API_KEY=...
```

---

## Связанные документы

| Документ | Описание |
|----------|----------|
| [CLB-HANDOFF.md](CLB-HANDOFF.md) | Текущий статус, задачи |
| [CLB-CHANGELOG.md](CLB-CHANGELOG.md) | История изменений |
| [CLB-S01](2.%20specifications/CLB-S01_video_room_by_link.md) | Видеокомната по ссылке |
| [CLB-S02](2.%20specifications/CLB-S02_telegram_bot.md) | Telegram-бот |
| [CLB-S03](2.%20specifications/CLB-S03_ai_agent.md) | AI-агент в звонке |
| [CLB-S04](2.%20specifications/CLB-S04_production_deployment.md) | Production Deployment на VPS |
| [CLB-S05](2.%20specifications/CLB-S05_storybook_and_livekit_architecture.md) | Storybook + LiveKit architecture |
| [sdk_reference.md](5.%20unsorted/sdk_reference.md) | Справочник по SDK |
