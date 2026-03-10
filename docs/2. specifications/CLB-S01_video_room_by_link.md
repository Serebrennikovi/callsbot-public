# Спецификация: Видеокомната по ссылке

**ID:** CLB-S01
**Статус:** draft
**Версия:** 3.4
**Дата:** 2026-03-10

---

## Цель

Пользователь может создать видеокомнату и пригласить других по ссылке. Гость открывает ссылку, вводит имя и попадает в групповой видеозвонок. Это базовый инкремент — рабочий видеозвонок без Telegram-бота и AI.

В S01 комнаты полностью анонимные: нет аутентификации, нет понятия «хост». Все участники равны — могут только «Leave Room». Аутентификация, управление пользователями и «End for Everyone» (хост) появляются в CLB-S02.

---

## Scope

### Входит:
- Rails-приложение (rails new, PostgreSQL, модель Room)
- LivekitService — обёртка над livekit-server-sdk-ruby
- Создание комнаты (HTML-форма, временный UI до TG-бота)
- Landing page перед звонком + Join flow по `?join=1`
- React-остров для видеокомнаты (`@livekit/components-react`)
- Управление видео/аудио (mute, camera toggle, leave)
- Завершение комнаты
- Health check endpoint (`GET /health` — PostgreSQL + Redis + LiveKit connectivity)
- Rate limiting (`rack-attack`)

### Не входит:
- Таблица `users` и аутентификация (CLB-S02)
- Telegram-бот (CLB-S02)
- AI-агент (CLB-S03). Агент не подключается к анонимным комнатам (без host_id)
- Запланированные звонки и напоминания (CLB-S02)
- Screen sharing (v2)
- Запись звонков
- ActionCable / live room status
- Deploy на VPS
- Observability и structured logging (отдельная задача)

---

## Принятые решения

| # | Вопрос | Решение | Обоснование |
|---|--------|---------|-------------|
| R1 | Фреймворк видеокомнаты | React-остров | `@livekit/components-react` даёт GridLayout, Controls, RoomAudioRenderer, media permissions из коробки. Без React — ~1500 строк ручного кода |
| R2 | Таблица `users` в S01 | Нет | В S01 нет аутентификации. Users создаётся в S02 при `/start` в Telegram |
| R3 | `host_id` в rooms | Нет в S01 | Без users нет хоста. host_id добавляется в S02 |
| R4 | `join_token` в rooms | Убрано | Ни одна спека не использует это поле. Удалено из архитектуры |
| R5 | CSRF на API endpoints | `null_session` | Api::RoomsController — JSON API, вызывается из React через fetch. `protect_from_forgery with: :null_session` |
| R6 | LiveKit ↔ DB lifecycle | Cleanup job | LiveKit auto-delete (empty_timeout) не синхронизирован с DB. Нужен `RoomCleanupJob` |
| R7 | Завершение комнаты | Leave + empty_timeout | В S01 нет хоста — только "Leave Room" (disconnect). Комната завершается по empty_timeout (300 сек) + RoomCleanupJob. "End for Everyone" появляется в S02 (только хост) |
| R8 | Lazy creation для scheduled rooms | Token endpoint создаёт LiveKit room | `POST /api/rooms/:room_name/token` вызывает `create_room` (idempotent). Scheduled rooms из S02 создаются на LiveKit только при первом join |

---

## Архитектура и структура

### Rails-приложение

```
app/
├── controllers/
│   ├── rooms_controller.rb          # show, new, create
│   └── api/
│       └── rooms_controller.rb      # POST token, DELETE destroy (JSON API, null_session)
├── models/
│   ├── room.rb
│   └── application_record.rb
├── services/
│   └── livekit_service.rb
├── views/
│   └── rooms/
│       ├── landing.html.erb         # Landing page (без React/WebRTC)
│       ├── show.html.erb            # React room (рендер только при ?join=1)
│       └── new.html.erb             # Create room form (временный UI)
└── javascript/
    ├── components/
    │   ├── RoomApp.jsx              # Root: join form → video room
    │   ├── GuestJoinForm.jsx        # Ввод имени
    │   ├── VideoRoom.jsx            # <LiveKitRoom> wrapper
    │   └── CustomControlBar.jsx     # Mic, camera, leave
    └── entrypoints/
        └── room.js                  # Mount React в #livekit-root
```

### Зависимости (Gemfile)

```ruby
gem "livekit-server-sdk", "~> 0.9"
gem "dotenv-rails"
gem "rack-attack", "~> 6.7"
```

### Зависимости (package.json)

```json
{
  "livekit-client": "^2.x",
  "react": "^18.x",
  "react-dom": "^18.x",
  "@livekit/components-react": "^2.x",
  "@livekit/components-styles": "^1.x"
}
```

> esbuild (jsbundling-rails) поддерживает JSX из коробки для `.jsx` файлов. Дополнительная конфигурация не требуется. Формат `--format=iife` (не `esm`) — для совместимости с Rails asset pipeline (`<script>` без `type="module"`).

---

## Модели данных / БД

### Таблица rooms

| Поле | Тип | Ограничения |
|------|-----|-------------|
| id | bigint | PK |
| room_name | string | unique, not null, index |
| status | string | default: "active" |
| topic | string | nullable |
| ended_at | datetime | nullable |
| created_at | datetime | |
| updated_at | datetime | |

**Валидации (Room model):**
- `room_name`: presence, uniqueness
- `status`: inclusion in `%w[active ended]`

> Таблица `users`, поле `host_id` и поле `join_token` из ранних версий архитектуры убраны из S01. Users и host_id создаются в CLB-S02.

---

## API Endpoints

### GET /health (JSON)

**Назначение:** Health check — проверка подключения к PostgreSQL, Redis и LiveKit.

**Логика:**
1. `ActiveRecord::Base.connection.execute("SELECT 1")` → PostgreSQL OK
2. `REDIS.ping` → Redis OK
3. `LivekitService.new.list_rooms` → LiveKit OK (rescue → fail)

**Response 200:**
```json
{ "status": "ok", "postgres": "ok", "redis": "ok", "livekit": "ok" }
```

**Response 503:**
```json
{ "status": "error", "postgres": "ok", "redis": "ok", "livekit": "error" }
```

> Controller: `HealthController` (отдельный, вне `Api::` namespace).

---

### GET /rooms/new (HTML)

**Назначение:** Форма создания комнаты (временный UI до Telegram-бота).

**UI:** Поле «Topic» (optional) + кнопка «Create Room».

---

### POST /rooms (HTML)

**Назначение:** Создать комнату. После создания — redirect сразу в React-комнату (создатель минует landing).

**Логика:**
1. Валидировать CSRF-токен (стандартный Rails)
2. Генерировать `room_name = "room_#{SecureRandom.alphanumeric(12)}"`
3. `LivekitService.create_room(room_name, empty_timeout: 300)`
4. Создать запись `Room` в БД (status: "active", topic: params[:topic])
5. Redirect на `GET /rooms/:room_name?join=1&hs=<host_secret>`

**Ошибки:**
- LiveKit недоступен → flash error, render :new
- DB save fails после create_room → `LivekitService.delete_room(room_name)` (compensation), flash error, render :new

---

### GET /rooms/:room_name (HTML)

**Назначение:** Landing page (anti-Zoom interception) и точка входа в React-комнату.

**Логика:**
1. Найти `Room` по `room_name`
2. Если не найден → 404
3. Если `join != "1"` → render `landing.html.erb` (без `room.js`)
4. Если `join == "1"` и `status == "ended"` → render `landing.html.erb` с «This room has ended»
5. Если `join == "1"` и `status == "active"` → validate assets + `LIVEKIT_WS_URL`, затем render `show.html.erb` с React mount point

**Матрица поведения:**

| Состояние комнаты | URL | Результат |
|-------------------|-----|-----------|
| active | `/rooms/:name` | Landing page + кнопка `Join Call` |
| active | `/rooms/:name?join=1` | React room (`show.html.erb` + `room.js`) |
| ended | `/rooms/:name` | Landing с `This room has ended` |
| ended | `/rooms/:name?join=1` | Landing с `This room has ended` |

`landing.html.erb` показывает `room.topic` (или дефолт `You've been invited to a video call`) и строит ссылку `Join Call` на `?join=1`, сохраняя `?hs=` если он пришёл в исходном URL.

> **Важно:** `room.js` подключается только при `?join=1` для active-комнаты. Landing не загружает React/WebRTC.

---

### POST /api/rooms/:room_name/token (JSON)

**Назначение:** Получить JWT-токен для подключения к LiveKit.

> **CSRF:** `Api::RoomsController` наследует от `ActionController::Base` или `ApplicationController` с `protect_from_forgery with: :null_session` — JSON API вызывается из React через fetch, стандартный Rails CSRF-токен неприменим.

**Request body:**
```json
{
  "name": "John"
}
```

**Логика:**
1. Найти `Room` по `room_name`, проверить что `status == "active"`
2. Валидировать `name`: 1-30 символов, только буквы (латиница + кириллица), цифры, пробелы
3. `LivekitService.create_room(room_name, empty_timeout: 300)` — idempotent, создаёт комнату на LiveKit если не существует (lazy creation для scheduled rooms из S02)
4. Генерировать `identity = "guest_#{SecureRandom.alphanumeric(8)}"`
5. `LivekitService.generate_token(room_name, identity, name)`
6. Вернуть JSON

**Response 200:**
```json
{
  "token": "eyJ...",
  "server_url": "wss://calls.callsbot.com",
  "identity": "guest_abc12345"
}
```

**Response 404:**
```json
{ "error": "Room not found or ended" }
```

**Response 422:**
```json
{ "error": "Name is required (1-30 characters)" }
```

---

### DELETE /api/rooms/:room_name (JSON)

**Назначение:** Завершить комнату (API endpoint, используется в S02 хостом).

> **CSRF:** `Api::RoomsController` с `protect_from_forgery with: :null_session`.

**Логика:**
1. Найти Room по `room_name`
2. `LivekitService.delete_room(room_name)` — отключает всех участников
3. Обновить Room: `status = "ended"`, `ended_at = Time.current`

**Response 200:**
```json
{ "status": "ended" }
```

> **В S01:** Endpoint существует для API/программного использования и для S02 (host "End for Everyone"). В S01 **фронтенд не вызывает DELETE** — участники нажимают "Leave Room" (disconnect), комната завершается по `empty_timeout` (300 сек) на LiveKit, RoomCleanupJob синхронизирует DB.
>
> **В S02:** Хост получает кнопку "End for Everyone" в CustomControlBar, которая вызывает DELETE с host_secret.

---

## Сервисы

### LivekitService

```ruby
class LivekitService
  def initialize
    @client = LiveKit::RoomServiceClient.new(
      ENV["LIVEKIT_URL"],
      api_key: ENV["LIVEKIT_API_KEY"],
      api_secret: ENV["LIVEKIT_API_SECRET"]
    )
  end

  def create_room(room_name, empty_timeout: 300)
    @client.create_room(room_name, empty_timeout: empty_timeout)
  end

  def generate_token(room_name, identity, name, room_admin: false)
    token = LiveKit::AccessToken.new(
      api_key: ENV["LIVEKIT_API_KEY"],
      api_secret: ENV["LIVEKIT_API_SECRET"]
    )
    token.identity = identity
    token.name = name
    token.video_grant = LiveKit::VideoGrant.new(
      roomJoin: true,
      room: room_name,
      canPublish: true,
      canSubscribe: true,
      canPublishData: true,
      roomAdmin: room_admin
    )
    token.to_jwt
  end

  def delete_room(room_name)
    @client.delete_room(room: room_name)
  end

  def list_rooms
    @client.list_rooms
  end
end
```

> Добавлен `canPublishData: true` — нужен для data messages (используется в S03 для toggle AI speaking).

---

## Frontend (React-остров)

### Концепция

Вся Rails-часть приложения работает на Hotwire (Turbo + Stimulus). Только страница видеокомнаты (`rooms#show`) использует React-компонент, смонтированный в `<div id="livekit-root">`. Это изолированный «остров» — React не влияет на остальные страницы.

### Entrypoint

```javascript
// app/javascript/entrypoints/room.js
import React from "react";
import { createRoot } from "react-dom/client";
import RoomApp from "../components/RoomApp";

const container = document.getElementById("livekit-root");
if (container) {
  const { roomName, wsUrl, tokenUrl } = container.dataset;
  createRoot(container).render(
    <RoomApp roomName={roomName} wsUrl={wsUrl} tokenUrl={tokenUrl} />
  );
}
```

**esbuild конфигурация (package.json):**
```json
{
  "scripts": {
    "build": "esbuild app/javascript/application.js app/javascript/entrypoints/room.js --bundle --sourcemap --format=iife --outdir=app/assets/builds --loader:.js=jsx --loader:.jsx=jsx"
  }
}
```

> **CSS:** `@livekit/components-styles` — CSS-файл. esbuild с `--bundle` обрабатывает CSS-импорты из JS автоматически и генерирует отдельный `.css` файл в `outdir`. Подключить в layout: `<%= stylesheet_link_tag "room" %>`.

### Дерево компонентов

```
RoomApp (state machine: idle → joining → connected → error → ended)
│
├── [idle] GuestJoinForm
│   └── Поле имени + кнопка «Join Room»
│
├── [joining] Спиннер «Connecting...»
│
├── [connected] VideoRoom
│   └── <LiveKitRoom serverUrl={wsUrl} token={token}>
│       ├── <GridLayout>
│       │   └── <ParticipantTile /> (для каждого участника)
│       ├── <RoomAudioRenderer />
│       └── <CustomControlBar>
│           ├── Toggle Microphone
│           ├── Toggle Camera
│           └── Leave Room (disconnect)
│
├── [error] Сообщение об ошибке + кнопка «Try Again»
│
└── [ended] «This room has ended»
```

### Компоненты: что из библиотеки, что кастомное

| Компонент | Источник | Описание |
|-----------|----------|----------|
| `<LiveKitRoom>` | @livekit/components-react | Lifecycle подключения, реконнект, error handling |
| `<GridLayout>` | @livekit/components-react | Адаптивная видеосетка (1→fullscreen, 2→side-by-side, 4+→grid) |
| `<ParticipantTile>` | @livekit/components-react | Видео + имя + mute-индикатор для каждого участника |
| `<RoomAudioRenderer>` | @livekit/components-react | Автоматический attach аудио-треков всех участников |
| `RoomApp` | **Кастомный** | State machine, token fetch, mount/unmount |
| `GuestJoinForm` | **Кастомный** | Форма ввода имени гостя |
| `CustomControlBar` | **Кастомный** | Mic, camera, leave. В S02 добавляется "End for Everyone" для хоста, в S03 — AI Voice toggle |

### RoomApp — state machine

```
idle ──[submit name]──→ joining ──[token received]──→ connected
  ↑                        │                             │
  │                        ▼                             │
  └──────────────── error ←──────────── [disconnected] ──→ ended
                     │
                     └──[retry]──→ idle
```

**Состояния:**

| Состояние | Что происходит | Что видит пользователь |
|-----------|---------------|----------------------|
| `idle` | Ожидание ввода имени | Форма: поле имени + «Join Room» |
| `joining` | Fetch token от API | Спиннер «Connecting...» |
| `connected` | В комнате (LiveKitRoom обрабатывает connecting → connected внутренне) | Видео-сетка + контролы |
| `error` | Ошибка подключения | Сообщение + «Try Again» |
| `ended` | Комната завершена / disconnect | «This room has ended» |

> **Примечание:** Промежуточное состояние `connecting` (WebSocket handshake, ICE negotiation) обрабатывается внутри `<LiveKitRoom>` и не требует отдельного state в RoomApp.

### RoomApp — логика

```jsx
function RoomApp({ roomName, wsUrl, tokenUrl }) {
  const [state, setState] = useState("idle"); // idle | joining | connected | error | ended
  const [token, setToken] = useState(null);
  const [error, setError] = useState(null);

  async function handleJoin(name) {
    setState("joining");
    try {
      const res = await fetch(tokenUrl, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name }),
      });
      if (!res.ok) {
        const body = await res.json().catch(() => ({}));
        throw new Error(body.error || `Server error (${res.status})`);
      }
      const data = await res.json();
      setToken(data.token);
      setState("connected");
    } catch (err) {
      setError(err.message);
      setState("error");
    }
  }

  if (state === "idle") return <GuestJoinForm onJoin={handleJoin} />;
  if (state === "joining") return <div className="connecting">Connecting...</div>;
  if (state === "error") return <ErrorDisplay message={error} onRetry={() => setState("idle")} />;
  if (state === "ended") return <div className="room-ended">This room has ended</div>;

  return (
    <VideoRoom
      wsUrl={wsUrl}
      token={token}
      roomName={roomName}
      onDisconnected={() => setState("ended")}
      onError={(err) => { setError(err.message); setState("error"); }}
    />
  );
}
```

### VideoRoom — обёртка над LiveKitRoom

```jsx
import {
  LiveKitRoom,
  GridLayout,
  ParticipantTile,
  RoomAudioRenderer,
} from "@livekit/components-react";
import "@livekit/components-styles";

function VideoRoom({ wsUrl, token, roomName, onDisconnected, onError }) {
  return (
    <LiveKitRoom
      serverUrl={wsUrl}
      token={token}
      onDisconnected={onDisconnected}
      onError={onError}
      data-lk-theme="default"
    >
      <GridLayout>
        <ParticipantTile />
      </GridLayout>
      <RoomAudioRenderer />
      <CustomControlBar roomName={roomName} />
    </LiveKitRoom>
  );
}
```

### CustomControlBar

```jsx
import { useTrackToggle, useRoomContext } from "@livekit/components-react";
import { Track } from "livekit-client";

function CustomControlBar() {
  const room = useRoomContext();
  const mic = useTrackToggle({ source: Track.Source.Microphone });
  const cam = useTrackToggle({ source: Track.Source.Camera });

  async function handleLeave() {
    await room.disconnect();
    // Комната завершается по empty_timeout (300 сек) на LiveKit,
    // RoomCleanupJob синхронизирует DB. Не вызываем DELETE с клиента —
    // это устраняет race condition при одновременном выходе участников.
  }

  return (
    <div className="control-bar">
      <button onClick={mic.toggle}>{mic.enabled ? "Mute" : "Unmute"}</button>
      <button onClick={cam.toggle}>{cam.enabled ? "Cam Off" : "Cam On"}</button>
      <button className="leave-btn" onClick={handleLeave}>Leave Room</button>
    </div>
  );
}
```

> **"End for Everyone":** В S01 нет хоста — все участники равны. Кнопка «End for Everyone» появляется в CLB-S02 (только для хоста с roomAdmin). В S01 комнаты завершаются по empty_timeout + RoomCleanupJob.

> Стили: базовая тема из `@livekit/components-styles` (тёмная, адаптивная). Кастомные стили для control bar и join form — Tailwind CSS.

### Media Permissions

`@livekit/components-react` автоматически запрашивает разрешения на камеру/микрофон при подключении. Если пользователь отказывает:
- `<LiveKitRoom>` генерирует ошибку через `onError`
- `RoomApp` переходит в состояние `error` с сообщением «Camera/microphone access denied»
- Кнопка «Try Again» возвращает на форму ввода имени

### Reconnection

`<LiveKitRoom>` автоматически обрабатывает потерю соединения:
- ICE restart при кратковременном обрыве
- Full reconnect с exponential backoff
- Overlay «Reconnecting...» (встроен в компонент)

Кастомная обработка не требуется — всё в библиотеке.

### Адаптивная сетка

`<GridLayout>` автоматически перестраивается:

| Участников | Layout |
|-----------|--------|
| 1 | Fullscreen |
| 2 | Side-by-side |
| 3 | 2 + 1 |
| 4+ | Grid (2×2, 3×3...) |

На мобильных: `@livekit/components-styles` включает responsive CSS. Landscape mode обрабатывается автоматически.

---

## Авторизация и безопасность

| Контекст | Механизм |
|----------|----------|
| Browser → Landing | Публичный доступ (знание room_name = доступ) |
| Browser → React room (`?join=1`) | Публичный доступ (знание room_name = доступ) |
| Browser → Token API | Валидация: name обязательно, room должна быть active |
| Rails → LiveKit | LIVEKIT_API_KEY + LIVEKIT_API_SECRET (env) |

### Валидация имени гостя

- Минимум 1 символ, максимум 30
- Только буквы (латиница + кириллица), цифры, пробелы
- Валидация на клиенте (GuestJoinForm) и сервере (Api::RoomsController)

### Rate Limiting (rack-attack)

```ruby
# config/initializers/rack_attack.rb
Rack::Attack.throttle("rooms/create", limit: 5, period: 60) do |req|
  req.ip if req.path == "/rooms" && req.post?
end

Rack::Attack.throttle("api/token", limit: 10, period: 60) do |req|
  req.ip if req.path.match?(%r{/api/rooms/.+/token}) && req.post?
end

Rack::Attack.throttle("api/rooms/destroy", limit: 5, period: 60) do |req|
  req.ip if req.path.match?(%r{/api/rooms/.+}) && req.delete?
end
```

- Создание комнат: 5 req/min/IP
- Запрос токенов: 10 req/min/IP
- Завершение комнат: 5 req/min/IP (в S01 endpoint публичный — throttle как минимальная защита)

---

## Тест-план

### Unit-тесты

| Что тестируем | Описание |
|---------------|----------|
| `Room` model | Валидации (room_name presence/uniqueness, status inclusion) |
| `LivekitService` | Mock LiveKit SDK, проверить create_room/generate_token/delete_room |
| `RoomsController` | create → redirect, show → render, destroy → update status |
| `Api::RoomsController` | POST token: валидный name → 200, пустой name → 422, ended room → 404 |
| `RoomCleanupJob` | Room active в DB, нет на LiveKit → status ended. Room active и на LK → без изменений |

### Интеграционные тесты

| Сценарий | Шаги |
|----------|------|
| Happy path | Create room → open join page → enter name → get token → verify response |
| Room ended | Create room → end it → try join → see "ended" message |
| Invalid name | Try to get token with empty name → 422 |
| Rate limiting | 6 POST /rooms подряд → 429 на 6-м |
| Room cleanup | Создать room → удалить на LiveKit → запустить RoomCleanupJob → DB status = ended |

### Ручное тестирование

| Сценарий | Как проверить |
|----------|---------------|
| Видео работает | Открыть комнату в 2 вкладках, видеть/слышать друг друга |
| Контролы | Mute mic → другой не слышит. Cam off → другой не видит |
| Leave | Нажать Leave → вернуться на «Room ended» |
| Media permissions denied | Заблокировать камеру в браузере → увидеть ошибку |
| Мобильное устройство | Открыть на телефоне — адаптивная сетка, controls touch-friendly |
| Reconnection | Отключить Wi-Fi на 3 сек → overlay → восстановление |

---

## Background Jobs

### RoomCleanupJob

**Расписание:** Каждые 5 минут (sidekiq-cron или отдельный rake task через cron).

**Логика:**
1. Найти все Room со статусом `active` и `created_at < 10.minutes.ago`
2. **[Deferred to S02]** Исключить комнаты с будущими scheduled_calls (`LEFT JOIN scheduled_calls ...`). В S01 таблицы `scheduled_calls` нет — шаг пропускается. Добавляется в S02 при создании таблицы scheduled_calls
3. Для каждой оставшейся: проверить существование на LiveKit через `LivekitService.list_rooms`
4. Если комната не существует на LiveKit → обновить `status = "ended"`, `ended_at = Time.current`

> **Зачем:** LiveKit автоматически удаляет комнаты по `empty_timeout` (300 сек). DB-записи не знают об этом и остаются `active` навсегда. RoomCleanupJob синхронизирует состояния. Фильтр `10.minutes.ago` — чуть больше `empty_timeout` (300 сек), чтобы не проверять только что созданные комнаты.

> **Важно (cross-spec):** Scheduled rooms из S02 создают DB-запись сразу, но LiveKit room — лениво при первом join. Без фильтра по scheduled_calls cleanup job ложно завершит эти комнаты.

**Альтернатива (v2):** LiveKit поддерживает webhook `room_finished`. В будущем можно заменить polling на webhook для real-time синхронизации.

---

## Риски и ограничения

| Риск | Уровень | Митигация |
|------|---------|-----------|
| Нет аутентификации — DELETE endpoint публичный | Низкий | В S01 фронтенд не вызывает DELETE. Комнаты завершаются по empty_timeout. Throttle 5 req/min/IP — минимальная защита. DELETE защищается host_secret в S02 |
| Rate limiting обходится через разные IP | Низкий | Для MVP достаточно. Можно усилить позже (captcha, fingerprint) |
| Два фреймворка (Hotwire + React) | Низкий | React изолирован на одной странице. Не влияет на остальные views |
| LiveKit server недоступен | Средний | create_room/delete_room обрабатывают ошибки. Пользователь видит flash message |
| LiveKit ↔ DB рассинхрон (room deleted on LK, active in DB) | Средний | RoomCleanupJob каждые 5 мин. В v2 — LiveKit webhook `room_finished` |
| Нет observability / structured logging | Низкий | Для MVP — Rails.logger + browser console. Structured logging — отдельная задача |
| Сервер вернёт non-JSON ошибку → фронт сломается | Низкий | handleJoin обрабатывает JSON parse failure с fallback на HTTP status |
| Двойной клик на Create Room → 2 комнаты | Низкий | Disable кнопки после клика (JS). Для MVP допустимо |
| Обновление страницы во время звонка | Низкий | Пользователь видит GuestJoinForm заново, переподключается. Кратковременный "призрак" в списке участников (LiveKit timeout ~30 сек) |

---

## Acceptance Criteria / DoD

- [ ] `rails new` с PostgreSQL, esbuild, Tailwind
- [ ] Миграция rooms, модель с валидациями
- [ ] LivekitService: create_room, generate_token, delete_room
- [x] `GET /health` — проверка PostgreSQL + Redis + LiveKit connectivity (200/503) ✅ CLB-T005
- [ ] `GET /rooms/new` — форма создания комнаты
- [ ] `POST /rooms` создаёт комнату на LiveKit + в БД, redirect на `?join=1&hs=...`
- [ ] `GET /rooms/:room_name` — landing page (без room.js), `?join=1` → React room
- [ ] `POST /api/rooms/:room_name/token` — валидация имени, возврат JWT
- [ ] `DELETE /api/rooms/:room_name` — завершение комнаты (в Api:: namespace, null_session)
- [ ] React: GuestJoinForm → ввод имени → fetch token
- [ ] React: VideoRoom — видео-сетка через `<GridLayout>` + `<ParticipantTile>`
- [ ] React: RoomAudioRenderer — аудио всех участников воспроизводится
- [ ] React: CustomControlBar — mute mic, toggle camera, leave room (disconnect)
- [ ] При disconnect — показать «This room has ended»
- [ ] Media permissions: запрос прав, обработка отказа
- [ ] Reconnection: автоматическое переподключение (через LiveKitRoom)
- [ ] Rate limiting: rack-attack на POST /rooms, POST /api/token, DELETE /api/rooms/:room_name
- [ ] CSRF: Api::RoomsController — `protect_from_forgery with: :null_session`
- [ ] RoomCleanupJob: синхронизация LiveKit ↔ DB (active rooms без LiveKit → ended). Фильтр по scheduled_calls — deferred to S02
- [ ] Все ENV-переменные через dotenv
- [ ] Unit-тесты для моделей и контроллеров
- [ ] Комнаты завершаются по empty_timeout (300 сек) + RoomCleanupJob (фронтенд не вызывает DELETE)
- [ ] POST /rooms: compensation — если DB fails, удалить LiveKit room
- [ ] POST /api/token: lazy creation — создать LiveKit room если не существует (idempotent)

---

## Зависимости и порядок

- **Зависит от:** ничего (первый инкремент)
- **Блокирует:** CLB-S02 (Telegram-бот добавляет users, host_id), CLB-S03 (AI-агент добавляет кнопку AI в UI)

---

## Задачи

| ID | Задача | Статус |
|----|--------|--------|
| [CLB-T001](../3.%20tasks/Done/S01/CLB-T001_s01_rails_project_setup_done.md) | Rails-проект, БД, миграция rooms, зависимости | ✅ done |
| [CLB-T002](../3.%20tasks/Done/S01/CLB-T002_s01_livekit_service_done.md) | LivekitService — обёртка над LiveKit SDK | ✅ done |
| [CLB-T003](../3.%20tasks/Done/S01/CLB-T003_s01_rooms_controller_html_done.md) | RoomsController — new, create, show (HTML) | ✅ done |
| [CLB-T004](../3.%20tasks/Done/S01/CLB-T004_s01_api_rooms_controller_done.md) | Api::RoomsController — token, destroy (JSON) | ✅ done |
| [CLB-T005](../3.%20tasks/Done/S01/CLB-T005_s01_health_endpoint_done.md) | Health check endpoint (GET /health) | ✅ done |
| [CLB-T006](../3.%20tasks/Done/S01/CLB-T006_s01_frontend_infrastructure_done.md) | Frontend-инфраструктура (npm, esbuild, entrypoint) | ✅ done |
| [CLB-T007](../3.%20tasks/S01/CLB-T007_s01_react_island_video_room.md) | React-компоненты видеокомнаты (RoomApp, VideoRoom, Controls) | draft |
| [CLB-T008](../3.%20tasks/Done/S01/CLB-T008_s01_room_cleanup_job_done.md) | RoomCleanupJob — синхронизация LiveKit ↔ DB | ✅ done |
| [CLB-T009](../3.%20tasks/S01/CLB-T009_s01_rate_limiting.md) | Rate limiting (rack-attack) | draft |
| [CLB-T010](../3.%20tasks/S01/CLB-T010_s01_unit_integration_tests.md) | E2E и интеграционные тесты | draft |

---

## Связанные документы

- Архитектура: [CLB-architecture.md](../CLB-architecture.md)
- SDK Reference: [sdk_reference.md](../5.%20unsorted/sdk_reference.md)
- Ревью: [specs_review.md](../5.%20unsorted/specs_review.md) (P1-P5, K1-K3)
