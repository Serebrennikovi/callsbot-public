# Changelog

Все заметные изменения в проекте CallsBot документируются здесь.

Формат основан на [Keep a Changelog](https://keepachangelog.com/ru/1.0.0/),
и этот проект придерживается [Semantic Versioning](https://semver.org/lang/ru/).

## [Не выпущено]

### Добавлено

- 2026-03-08 - CLB-T038: добавлены Storybook stories для `GuestJoinForm`, `ErrorDisplay`, `LeaveActionDialog` (happy-path + edge/error), проверена сборка `build-storybook` в Docker, без изменений runtime-кода.
- **CLB-T037: Storybook инфраструктура** (2026-03-08) — Storybook 8.6.14 (`@storybook/react-vite`), Tailwind 4 через `@tailwindcss/vite` в `viteFinal`, Docker-сервис `storybook` (порт 6006, auto npm install), mock-layer LiveKit в `.storybook/mocks/` (`useSyncExternalStore` reactive store, `useRoomContext`/`useParticipants`/`useTracks`/`useTrackToggle`/`useConnectionState` хуки, `LiveKitRoom`/`GridLayout`/`ParticipantTile` мок-компоненты, 5 сценариев в toolbar, `withPlaceholder`/`onlySubscribed` поддержка, error/disconnect/reconnecting lifecycle). 4 code review passes, финал: 0 CRITICAL/0 HIGH.
- **CLB-T029: Интеграционные тесты S03** (2026-03-05) — добавлены `test/integration/summaries_flow_test.rb` (full flow для `POST /api/summaries`, duplicate idempotency, 401 invalid secret, 404 room not found) и `agent/tests/test_integration.py` (empty transcript skip, retry 500→201, skip anonymous/private room); таргетные прогоны: Python `4 tests OK`, Rails `4 runs, 34 assertions, OK`.
- **CLB-T028: React AI Voice toggle UI** (2026-03-05) — добавлен `app/javascript/components/AiVoiceToggle.jsx` (кнопка только для хоста, гостевой индикатор `AI Active`, pending-state с 5s timeout, обработка `ai_speaking_state/error`), обновлены `RoomApp.jsx`/`VideoRoom.jsx`/`CustomControlBar.jsx` для полного flow `ai_enabled` из `POST /api/token` и отправки `set_ai_speaking` по reliable data message.
- **CLB-T027: Python Agent summary pipeline** (2026-03-05) — добавлен `agent/summary.py` (`generate_summary` через GPT-4o Chat Completions, `temperature=0.3`, `max_tokens=1500`, empty transcript => `None`), расширен `agent/api_client.py` (`post_summary` на `POST /api/summaries` с `X-Internal-Secret`, payload `room_name/summary_text/transcript_text`, retry 1s/2s/4s для 5xx и connection errors), обновлён `agent/agent.py` (shutdown pipeline с `stop_realtime`, full transcript, summary generation + post, timeout 60s), добавлены unit-тесты `agent/tests/test_summary.py` и обновлены `test_api_client.py` + `test_agent_realtime.py` (22 tests, OK).
- **CLB-T025: Python Agent STT pipeline** (2026-03-05) — реализованы `agent/agent.py` (WorkerOptions + `callsbot-ai` + `AUDIO_ONLY`), `agent/stt_buffer.py`, `agent/api_client.py` (`check_room_info` с retry 1s/2s/3 attempts), unit-тесты `agent/tests`, обновлены `agent/.env.example` и `agent/requirements.txt`, выполнен Docker runtime smoke: `python -m agent dev` (worker registered в LiveKit).
- **CLB-T023: summaries controller endpoint** (2026-03-05) — добавлен `POST /api/summaries` с internal auth (`X-Internal-Secret`), idempotent upsert через `find_or_create_by` для `CallSummary`, `201` при первом создании, `200` при retry/duplicate, `401` для invalid secret, `404` для unknown room, enqueue `DeliverSummaryJob` только для новой записи; добавлены интеграционные тесты.
- **CLB-T022: rooms info internal endpoint** (2026-03-05) — добавлен `GET /api/rooms/:room_name/info` для Python-агента; internal auth через `X-Internal-Secret`/`INTERNAL_SECRET`; reusable `Api::BaseController#authenticate_internal!`; покрытие тестами для 200/401/404 и `has_host` true/false.
- **CLB-T034: E2E prod testing** (2026-03-04) — `/health` 200 OK, порт закрыт (только `127.0.0.1:3001`), rebuild образа
- **CLB-T033: Docker launch** (2026-03-04) — standalone `docker-compose.prod.yml`, все 4 контейнера healthy, db:migrate
- **CLB-T032: Production environment** (2026-03-04) — `.env.prod` с LiveKit self-hosted (ротированный API key), Telegram Bot, OpenAI credentials; `docker-compose.prod.yml` (port 3001→3000, postgres на 15432)
- **CLB-T031: ngrok tunnel** (2026-03-04) — systemd service `ngrok-callsbot`, домен `clbcalls.ngrok.app`, порт 3001, активен с 2026-02-27
- **CLB-T030: Подготовка сервера** (2026-03-04) — swap 4GB (swappiness=10), Docker 29.2.1 + Compose v5.0.2, SSH deploy key для GitHub (`id_ed25519_callsbot`), jq 1.7.1

- **CLB-T010: E2E и интеграционные тесты** (2026-02-26)
  - Полное покрытие интеграционными тестами для S01 (test/integration/full_flow_test.rb)
  - 98 тестов, 327 assertions, 0 failures, 0 errors
  - Тесты покрывают:
    - Happy path: создание комнаты → join page → получение токена
    - Room ended: попытка join завершённой комнаты → 404
    - Invalid name: валидация имени (пустое, спецсимволы, Unicode, max length)
    - Rate limiting: 6-й POST /rooms → 429
    - Room cleanup: синхронизация LiveKit ↔ DB через RoomCleanupJob
    - DELETE idempotency: повторное удаление → 200
    - DB save failure compensation: откат LiveKit room при ошибке сохранения
  - AutoDev multi-pass review: 36 багов найдено и исправлено (2 CRITICAL, 3 HIGH, 20 MEDIUM, 11 LOW)
  - Manual code review: архитектурный анализ, риск-оценка фиксов
  - Production readiness: 9/10 (ready for S01 launch)

### Исправлено

- 2026-03-08 - AI toggle startup UX fix: `AiVoiceToggle` больше не блокируется на старте до `Connected`; клик в `connecting`/`reconnecting` кладётся в очередь и публикуется после подключения (таймаут ожидания подключения 15s), чтобы первый клик не терялся.
- **CLB-T010 review fixes (AutoDev pass 2):**
  - CRITICAL: Mock `list_rooms` теперь возвращает SDK-compatible структуру `OpenStruct.new(rooms: [])` вместо plain Array
  - CRITICAL: Предотвращена data loss в RoomCleanupJob (корректная mock структура)
  - HIGH: `Room.create!(created_at: ...)` теперь использует `update_column` вместо игнорирования параметра
  - HIGH: Удалены dead code Turbo event listeners из room.js (memory leak fix)
  - HIGH: Mock `generate_token` заменён на реальный для верификации keyword arguments
  - MEDIUM: ENV["LIVEKIT_WS_URL"] теперь trim whitespace перед использованием
  - MEDIUM: JSON.parse защищён проверкой response.media_type
  - MEDIUM: NAME_REGEX edge cases (special chars, max length, Unicode)
  - MEDIUM: Добавлены тесты DELETE idempotency и DB save compensation
  - MEDIUM: Test isolation улучшен (Rack::Attack cache clear в teardown ensure)
  - И 11 MEDIUM + 11 LOW багов

## [0.1.0] - 2026-02-24

### Добавлено

- **CLB-T001: Room model** - Модель комнаты с валидацией и состояниями
- **CLB-T002: LivekitService** - Сервис для работы с LiveKit SDK (thread-safe singleton)
- **CLB-T003: RoomsController** - Контроллер создания и отображения комнат
- **CLB-T004: Api::RoomsController** - API для получения токенов и удаления комнат
- **CLB-T005: HealthController** - Health check endpoint
- **CLB-T006: Rails views** - Базовые view для создания и join комнат
- **CLB-T007: React компоненты** - React-остров для видеокомнаты (LiveKit Components)
- **CLB-T008: RoomCleanupJob** - Job для синхронизации LiveKit ↔ DB
- **CLB-T009: Rate limiting** - Rack::Attack для защиты от abuse

### Технические детали

- Rails 7.2 + PostgreSQL + Redis
- LiveKit Server SDK v0.9 (Twirp-based)
- React 18 + LiveKit Components (React-остров на esbuild)
- Sidekiq для фоновых задач
- Rack::Attack для rate limiting
- Docker development environment

### Документация

- CLB-S01: Спецификация "Видеокомната по ссылке" v3.0
- CLB-architecture.md: Техническая архитектура
- sdk_reference.md: LiveKit Ruby SDK справочник
- Deployment guide для Makov server (Hetzner)
