# LiveKit (Zoom v4.0)

Модуль видеозвонков на LiveKit с полным контролем UI. Реализован как devapp типа `livekit`
(в интерфейсе помечен как "Zoom v4.0"). Поддерживает:
- авто-join для хоста после создания комнаты
- вход авторизованных пользователей по карточке
- guest join по публичной ссылке `/call/:roomName`
- screen share и адаптивные режимы отображения
- серверный AI-агент (Bizzy/GPT) через LiveKit Agents

> **Важно:** LiveKit токены не сохраняются в `devapp_content`, используются только in-memory.

## Структура папки

```
livekit/
├── api/
│   └── livekit.ts                 # Edge Functions client
├── components/
│   ├── LiveKitDevappCard.tsx      # Карточка звонка + polling статуса
│   ├── LiveKitFullScreen.tsx      # Fullscreen/popup, view modes, error UI
│   ├── LiveKitControls.tsx        # Mute/Camera/ScreenShare/Leave + AI кнопка
│   ├── CustomVideoLayout.tsx      # Screen share fix (TrackPublished events)
│   ├── LiveKitCardSkeleton.tsx    # Skeleton during creation
│   ├── PermissionDenied.tsx       # UI разрешений
│   ├── ConnectionError.tsx        # UI ошибок/ре-коннекта
│   ├── JoinPreview.tsx            # Auth join preview
│   └── GuestJoinForm.tsx          # Guest join form
├── hooks/
│   ├── useLiveKitAgentAI.ts       # Server-side agent dispatch (primary)
│   ├── useLiveKitAI.ts            # Legacy browser AI (fallback)
│   ├── useLiveKitAudioMixer.ts    # Legacy audio mixing (fallback)
│   └── useMediaPermissions.ts     # Camera/mic permissions
├── pages/
│   └── JoinCallPage.tsx           # /call/:roomName (public)
├── styles/
│   └── livekit.css
└── index.ts
```

## Основные флоу

1. **Host create + auto-join**
   - `ThreadActions` → `livekit-room` → devapp message (placeholder → финальные данные)
   - Авто-открытие `LiveKitFullScreen` с токеном хоста

2. **Auth join по карточке**
   - `LiveKitDevappCard` → `livekit-token` → `LiveKitFullScreen`

3. **Guest join по ссылке**
   - `/call/:roomName` → `JoinCallPage` → `livekit-join` → `LiveKitFullScreen`

4. **Завершение звонка (host)**
   - `livekit-end-room` удаляет комнату и обновляет `livekit_rooms.ended_at`
   - Карточка обновляет статус через `livekit-room-status` polling

5. **AI агент (S09)**
   - Host нажимает кнопку AI → `dispatch-agent` → Bizzy agent подключается как участник

## Компоненты

| Компонент | Назначение |
|----------|------------|
| `LiveKitDevappCard` | Карточка звонка в чате, copy link, join, end meeting, статус/participants |
| `LiveKitFullScreen` | Контейнер звонка (fullscreen/popup), view modes, error states |
| `LiveKitControls` | Кастомные контролы + AI кнопка (host only) |
| `CustomVideoLayout` | Правильный screen share (реагирует на TrackPublished) |
| `JoinCallPage` | Публичный join flow `/call/:roomName` |
| `PermissionDenied` | UI отказа камеры/микрофона |
| `ConnectionError` | UI ошибок подключения/room ended/reconnecting |

## Хуки

| Хук | Назначение |
|-----|------------|
| `useLiveKitAgentAI` | Dispatch/Disconnect AI agent, статус `dispatching/connected/speaking` |
| `useMediaPermissions` | Проверка/запрос camera+mic |
| `useLiveKitAI` | Legacy browser AI (Realtime WebRTC) |
| `useLiveKitAudioMixer` | Legacy audio mixing (echo-safe) |

## API / Edge Functions (полный список по LiveKit)

| Function | Auth | Назначение |
|----------|------|------------|
| `livekit-room` | JWT | Создание комнаты + токен хоста + `shareUrl` |
| `livekit-token` | JWT | Токен участника (host получает `roomAdmin`) |
| `livekit-join` | Public | Guest join, rate limit, `identity=guest_*` |
| `livekit-room-status` | JWT | Статус комнаты + `participantCount` |
| `livekit-end-room` | JWT (host) | Завершение комнаты |
| `dispatch-agent` | JWT (host) | Диспетчеризация AI агента |
| `get-chat-history` | Internal/JWT | История чата (agent + клиент) |
| `create-reminder` | Internal | Создание напоминаний (agent) |
| `learn-phrase` | Internal | Обучение фраз для бота (advanced) |
| `perplexity-search` | Public | Web search для `web_search` |
| `summarize-url` | Public | URL read (`url_read`), Firecrawl + fallback |
| `generate-youtube-summary` | Public | YouTube summary (`youtube_summary`) |
| `simli-session` | Public | Simli avatar session (backlog) |

## Данные и модели

- `LiveKitDevappData` (`src/types/devapp.ts`):
  - `roomName`, `topic`, `hostId`, `hostName`, `shareUrl`, `status?`, `createdAt`, `isCreating?`
- `livekit_rooms` (Supabase):
  - `room_name`, `host_id`, `devapp_id`, `ended_at`
- `identity`:
  - auth users → `userId` (нужно для `get_user_info`)
  - guests → `guest_<random>`

## AI Agent (S09)

- **Frontend:** `useLiveKitAgentAI` в `LiveKitControls` (host-only)
- **dispatch-agent:** проверяет JWT + host по `livekit_rooms`, формирует metadata
  (`userId`, `roomName`, `conversationId?`, `botProfileId?`) и делает dispatch
- **bizzy-agent (Python):** подключается как `bizzy-ai` (display name: GPT)
  и слушает `agent_leave` data message для выхода
- **Tools:** `web_search`, `url_read`, `youtube_summary`, `get_chat_history`,
  `create_reminder`, `end_call`, `get_user_info`, `learn_phrase`

## Практики / Debugging (S09)

- **`conversationId` обязателен** для `send_chat_message`, `get_chat_history`, `create_reminder`.
  Если отсутствует — пользователь видит toast, а система пытается восстановить/создать 1:1 переписку.
- **GPT должен быть участником чата** (`conversation_participants`, id `00000000-0000-0000-0000-000000000001`).
  Если `send-chat-message` возвращает 403 — проверь, что GPT добавлен в conversation.
- **Триггер `prevent_duplicate_conversations`** должен пропускать ботов и любые групповые чаты,
  иначе dispatch-agent не сможет добавить GPT.
- **Auto-summary:** при завершении звонка агент пишет итог в чат через `send-chat-message`.

## Маршруты

- `/call/:roomName` - публичный join flow (см. `src/pages/JoinCall.tsx`)
- Devapp карточка в чате: `Devapp.tsx` → `LiveKitDevappCard`

## Зависимости

- `@livekit/components-react`
- `@livekit/components-styles`
- `livekit-client`

## Секреты и переменные окружения (только названия)

**Supabase (Edge Functions, LiveKit scope):**
- `LIVEKIT_URL` (HTTPS для server SDK; клиенту возвращаем `wss://`)
- `LIVEKIT_API_KEY`
- `LIVEKIT_API_SECRET`
- `APP_BASE_URL` (генерация `shareUrl`)
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY`
- `BIZZY_INTERNAL_SECRET` (agent → Edge Functions)
- `PERPLEXITY_API_KEY` (web_search + fallback)
- `FIRECRAWL_API_KEY` (URL scraping)
- `LOVABLE_API_KEY` (AI gateway для summarize/youtube)
- `YOUTUBE_API_KEY` (опционально, метаданные)
- `SIMLI_API_KEY` (опционально, backlog)

**EC2 (bizzy-agent):**
- `LIVEKIT_URL`
- `LIVEKIT_API_KEY`
- `LIVEKIT_API_SECRET`
- `OPENAI_API_KEY`
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `BIZZY_INTERNAL_SECRET`

**Frontend (public env):**
- `VITE_SUPABASE_URL` (guest join)
- `VITE_SUPABASE_ANON_KEY` (guest join)

**Internal auth header:**
- `x-bizzy-internal-secret` (для `get-chat-history`, `create-reminder`, `learn-phrase`)

## Настройки внешних сервисов (LiveKit)

**LiveKit Server (EC2):**
- DNS: `calls.bizdevim.com`
- Nginx reverse proxy 443 → 7880 (WebSocket upgrade)
- TLS: Let's Encrypt
- Порты SG: `443/tcp`, `7880/tcp`, `7881/tcp`, `7882-7892/udp`, `3478/udp` (TURN)
- TURN включен в `livekit.yaml` (без отдельного coturn)
- `emptyTimeout` комнаты: 300s (room stays alive 5 мин после выхода всех)

**OpenAI Realtime (agent):**
- Доступ по `OPENAI_API_KEY`
- Используется `livekit-plugins-openai` (voice `alloy`)

**Perplexity:**
- API key `PERPLEXITY_API_KEY`
- Модель `sonar` (chat/completions)

**Firecrawl:**
- API key `FIRECRAWL_API_KEY`
- `scrape` endpoint, формат `markdown`, `onlyMainContent=true`

**Lovable AI Gateway:**
- `LOVABLE_API_KEY`
- Endpoint `https://ai.gateway.lovable.dev/v1/chat/completions`
- Модель `google/gemini-2.5-flash`

**YouTube Data API (опционально):**
- `YOUTUBE_API_KEY` для метаданных

**Simli (backlog):**
- `SIMLI_API_KEY`
- Edge Function `simli-session` для session + ICE servers

## Связанные документы

- `docs/2. specifications/S08_livekit_calls.md`
- `docs/2. specifications/S09_livekit_ai_agent.md`
- `docs/3. tasks/Done/S08_livekit_calls_done/`
- `docs/3. tasks/Done/S09_livekit_ai_agent_done/`
- `docs/5. unsorted/S09_livekit_ai_agent_test_guide.md`
