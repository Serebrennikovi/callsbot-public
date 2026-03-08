# Architecture: CallsBot

> Standalone видеозвонки с AI-агентом и Telegram-ботом.
> **Статус:** active
> **Последнее обновление:** 2026-03-08 (v4.1 — добавлен production runtime/monitoring для callsbot-ai)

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
# git pull → build → restart → migrations → health check
```

### AI Agent Runtime (production)

- AI-агент запускается **вне docker-compose** как отдельный systemd unit: `callsbot-ai.service`
- Команда: `/app/callsbot/.venv-agent/bin/python -m agent start` (`PYTHONPATH=/app/callsbot`)
- `AGENT_NAME` в unit-файле задан пустым (`Environment=AGENT_NAME=`), чтобы worker принимал room-jobs с `agentName: ""` от LiveKit auto-dispatch
- Переменные берутся из `/app/callsbot/.env.prod`
- `INTERNAL_SECRET` обязателен: без него agent не может пройти `X-Internal-Secret` auth к `GET /api/rooms/:room_name/info` и `POST /api/summaries`
- Internal HTTP вызовы агента к Rails идут с `X-Forwarded-Proto: https`, чтобы избежать `301` от `force_ssl` при `RAILS_API_URL=http://127.0.0.1:3000`
- Реализация realtime mode в `agent/agent.py` поддерживает разные SDK-подписи `RealtimeModel`/`AgentSession.start` (совместимость с API drift в `livekit-agents` 1.x)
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
- `Dockerfile` — production image
- `docker-compose.prod.yml` — production compose
- `scripts/deploy.sh` — deploy automation (build/up/migrate/rollback)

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
- `Api::RoomsController` — генерация JWT токенов (lazy LiveKit room creation, host_secret → roomAdmin, database lock для race condition), DELETE destroy (atomic update WHERE status='active'), GET info (internal, для агента). `protect_from_forgery with: :null_session`. Для DELETE: `host_secret` обязателен для room с `host_id`; legacy S01 room (без host_id) завершается идемпотентно без auth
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
- `RoomApp.jsx` — root, state machine (idle → joining → connected → error → ended), fetch timeout 30s, atomic state updates, reconnecting state, SameSite=Strict CSRF protection
- `GuestJoinForm.jsx` — ввод имени (1-30 символов, Latin + Cyrillic, trimmed validation)
- `VideoRoom.jsx` — `<LiveKitRoom>` + `<GridLayout>` + `<RoomAudioRenderer>`, connection timeout 10s, participant.sid keys, loading state
- `CustomControlBar.jsx` — mic, camera, leave (disconnect timeout 5s), AI voice toggle (S03)
- `ErrorBoundary.jsx` — React Error Boundary для graceful error handling

**Остальные страницы:** Rails views + Hotwire (Turbo + Stimulus)

### 3. Python AI Agent (двухрежимный pipeline)

- Auto-register mode — подключается только к комнатам с host_id (не к анонимным)
- **STT Mode (по умолчанию):** Whisper STT (~$0.006/мин) транскрибирует аудио всех участников. Realtime session НЕ активна
- **Realtime Mode (по запросу хоста):** OpenAI Realtime API для голосовых ответов. STT-транскрипт инжектится как контекст при включении
- Speaking toggle — **только хост** (roomAdmin) через data messages (explicit enable/disable, не toggle)
- Генерирует summary из STT-транскрипта через GPT-4o (Chat Completions) при завершении
- POST summary в Rails API с retry (httpx, 3 попытки, unique constraint предотвращает дубликаты)
- PoC (CLB-T020) завершён, pipeline реализован в production-коде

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
| [sdk_reference.md](5.%20unsorted/sdk_reference.md) | Справочник по SDK |
