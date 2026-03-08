# Спецификация: Telegram-бот

**ID:** CLB-S02
**Статус:** draft
**Версия:** 3.8
**Дата:** 2026-03-08

---

## Цель

Пользователь через Telegram-бот создаёт видеозвонок одной командой, получает ссылку и делится ей. Также может запланировать звонок в свободной форме — бот с помощью LLM разбирает текст, подтверждает и ставит напоминание. При подтверждении — предлагает пригласить участников по email (.ics). Это превращает «веб-приложение по ссылке» в полноценный продукт с естественной точкой входа через Telegram.

---

## Scope

### Входит:
- Telegram webhook handler (Rails controller)
- TelegramBotService — отправка сообщений, inline-кнопки
- Команды: /start, /help, /call, /schedule, /mycalls
- Создание пользователя (User) при первом /start
- NLP-парсинг /schedule через GPT-4o-mini (свободный формат ввода)
- Подтверждение расписания через inline-кнопки + текстовые правки
- Модель ScheduledCall + миграция
- SendReminderJob (Sidekiq + sidekiq-cron) — напоминания за 10 мин
- Host-токен: хост получает admin-привилегии в комнате
- Google Calendar deeplink (без OAuth — просто URL)
- Лимит активных комнат на пользователя
- Toggle AI для комнаты (inline callback-кнопка Disable/Enable AI)
- Единая кнопка Leave: для хоста блокирующий диалог с опцией `End for Everyone` (UX revision v3.8)

### Не входит:
- AI-агент в звонке (CLB-S03)
- Автоматические саммари после звонков (CLB-S03)
- Google Calendar OAuth интеграция (CLB-S04)
- Групповые чаты (бот в группах) — backlog
- Email .ics инвайты (v2 — убраны для MVP, достаточно Google Calendar deeplink)
- Изменение/отмена запланированных звонков (v2). /mycalls shows "Cancel — coming soon"

---

## Принятые решения

| # | Вопрос | Решение | Обоснование |
|---|--------|---------|-------------|
| R1 | Таблица users | Создаётся в S02 | В S01 нет аутентификации. Users появляется только при /start |
| R2 | Формат /schedule | Свободный текст + NLP (GPT-4o-mini) | Пользователь пишет как угодно: «на пятницу в 10 дизайн ревью» или «/schedule завтра 15:30 стендап». LLM парсит |
| R3 | Таймзоны | Московское время (Europe/Moscow) | Пока хардкод. Поле timezone в users зарезервировано на будущее |
| R4 | Host-токен | host_secret в URL query param | Хост открывает ссылку с ?hs=secret → получает roomAdmin token |
| R5 | callback_query | Используется | Для подтверждения /schedule (✅/✏️/❌ кнопки) |
| R6 | Лимит комнат | 3 активные комнаты на пользователя | Защита от абьюза |
| R7 | Scheduled rooms: lazy LiveKit creation | Room name генерируется сразу, LiveKit room создаётся при первом join | `room_name` и DB-запись создаются при подтверждении /schedule. LiveKit room создаётся лениво в `POST /api/rooms/:room_name/token` (idempotent `create_room`). Решает проблему empty_timeout: комната не умирает до звонка, потому что не существует на LiveKit до первого join |
| R10 | Redis API | `Redis.new` с connection pool | `Redis.current` deprecated в redis-rb 5.0. Используем `REDIS = ConnectionPool::Wrapper.new { Redis.new(url: ENV["REDIS_URL"]) }` |
| R11 | Idempotency webhooks | Проверка `update_id` в Redis | Telegram ретраит при timeout. Дедупликация по `update_id` с TTL 60 сек |
| R12 | TTL schedule flow | 30 минут | 10 мин слишком мало — пользователь может отвлечься. 30 мин достаточно |
| R13 | Google Calendar deeplink в TG | Inline URL-кнопка | `InlineKeyboardButton(text: "📅 Google Calendar", url: calendar_url)` рядом с Join Room |
| R14 | Leave UX для хоста | Одна кнопка `Leave Room` + host-диалог | Supersedes v3.7 two-button UX. Хост сначала выбирает действие (`Leave only me` или `End for everyone`), затем выполняется `disconnect` или `DELETE /api/rooms` с `host_secret` |
| R15 | host_secret в логах | Filter parameters | `host_secret` и `hs` добавлены в `Rails.application.config.filter_parameters` для предотвращения утечки в server logs |
| R16 | Отключение AI для комнаты | Inline callback-кнопка в TG | Хост может отключить/включить AI для конкретной комнаты из Telegram-сообщения. `rooms.ai_enabled` toggle → агент проверяет при подключении. Кнопка: 🤖 Disable AI ↔ 🤖 Enable AI |

---

## Архитектура и структура

### Новые файлы

```
app/
├── controllers/
│   └── telegram_webhooks_controller.rb
├── services/
│   ├── telegram_bot_service.rb
│   ├── telegram_command_handler.rb
│   ├── parse_schedule_service.rb       # NLP-парсинг через GPT-4o-mini
│   └── calendar_link_service.rb        # Google Calendar deeplink
├── jobs/
│   └── send_reminder_job.rb
└── models/
    ├── user.rb
    └── scheduled_call.rb
```

### Миграции

1. `create_users` — таблица users
2. `add_host_fields_to_rooms` — host_id + host_secret к rooms
3. `add_ai_enabled_to_rooms` — флаг AI для комнаты (default: true)
4. `create_scheduled_calls` — таблица scheduled_calls

### Зависимости (Gemfile)

```ruby
gem "telegram-bot-ruby", "~> 2.5"
gem "sidekiq", "~> 7.0"
gem "sidekiq-cron", "~> 2.0"
gem "redis", "~> 5.0"
gem "connection_pool", "~> 2.4"   # Для Redis connection pool
gem "ruby-openai", "~> 7.0"       # NLP-парсинг /schedule
```

### Redis инициализация

```ruby
# config/initializers/redis.rb
require "connection_pool"

REDIS = ConnectionPool::Wrapper.new(size: 5, timeout: 3) do
  Redis.new(url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"))
end
```

> `Redis.current` deprecated в redis-rb 5.0. Используем `ConnectionPool::Wrapper` — thread-safe, совместим с Sidekiq.

### Filter Parameters

```ruby
# config/initializers/filter_parameter_logging.rb
Rails.application.config.filter_parameters += [:host_secret, :hs]
```

> Предотвращает утечку `host_secret` в Rails server logs, Caddy access logs.

---

## Модели данных / БД

### Таблица users (новая)

| Поле | Тип | Ограничения |
|------|-----|-------------|
| id | bigint | PK |
| telegram_id | bigint | unique, not null |
| telegram_username | string | nullable |
| name | string | not null |
| role | string | default: "member" |
| language_code | string | default: "en", reserved for future i18n |
| created_at | datetime | |
| updated_at | datetime | |

**Валидации (User model):**
- `telegram_id`: presence, uniqueness
- `name`: presence

### Изменения в rooms (миграция)

| Поле | Тип | Ограничения |
|------|-----|-------------|
| host_id | bigint | FK → users, nullable |
| host_secret | string | nullable |
| ai_enabled | boolean | default: true |

> `host_id` nullable — комнаты из S01 (web-форма) не имеют хоста.
> `ai_enabled` — хост может отключить AI для комнаты через inline-кнопку в TG. Агент (S03) проверяет этот флаг и не подключается при `false`.

### Таблица scheduled_calls (новая)

| Поле | Тип | Ограничения |
|------|-----|-------------|
| id | bigint | PK |
| user_id | bigint | FK → users, not null |
| room_id | bigint | FK → rooms, not null |
| topic | string | not null |
| scheduled_at | datetime | not null |
| telegram_chat_id | bigint | not null |
| reminder_sent | boolean | default: false |
| created_at | datetime | |
| updated_at | datetime | |

**Валидации (ScheduledCall model):**
- `topic`: presence
- `scheduled_at`: presence, must be in future (on create), max 30 days ahead
- `user_id`: presence
- `room_id`: presence

> **Изменение в v3:** Поле `started` убрано. **v3.1:** Room DB-запись создаётся сразу при подтверждении /schedule, но LiveKit room создаётся лениво при первом join. `room_id` NOT NULL — DB-запись Room всегда существует.

---

## Telegram Webhook

### POST /telegram/webhook

**Аутентификация:** Header `X-Telegram-Bot-Api-Secret-Token` (Telegram отправляет `secret_token`, указанный при `setWebhook`).

**Логика:**
1. Проверить секрет в header → 401 если не совпадает
2. Распарсить `Update` из body
3. **Idempotency:** проверить `update_id` в Redis (`SETNX tg_update:{update_id} 1 EX 60`). Если уже обработан → 200 OK, skip
4. Если `message` → передать в `TelegramCommandHandler`
5. Если `callback_query` → передать в `TelegramCommandHandler#handle_callback`
6. Ответить 200 OK (всегда, даже при ошибках обработки — Telegram перестаёт слать при non-200)

---

## Команды бота

### /start

**Логика:**
1. Найти или создать User по `telegram_id`
2. Сохранить `telegram_username`, `name` (из `first_name`), `language_code`
3. Отправить приветственное сообщение

**Ответ:**
```
👋 Welcome to CallsBot!

I help you create instant video calls.

Commands:
/call — Create a video call now
/schedule — Schedule a future call
/mycalls — View your scheduled calls
/help — Show this help
```

---

### /call [topic]

**Логика:**
1. Найти или создать User
2. Проверить лимит активных комнат (≤ 3, иначе → «You have too many active rooms»)
3. Создать Room через `LivekitService.create_room`
4. Сгенерировать `host_secret = SecureRandom.alphanumeric(16)`
5. Сохранить Room в БД (`host_id = user.id`, `host_secret`, `topic`). При ошибке DB save → `LivekitService.delete_room(room_name)` (compensation, аналогично S01 POST /rooms)
6. Отправить сообщение со ссылкой

**Ответ:**
```
🎥 Room created: {topic || "Quick call"}

Share the link with participants.
```

Inline-кнопки:
```
[🔗 Join Room (Host)] → URL: https://callsbot.com/rooms/{room_name}?hs={host_secret}
[📅 Google Calendar] → URL: CalendarLinkService.google_calendar_url(topic: topic, start_time: Time.current, join_url: guest_join_url)
[🤖 Disable AI] → callback: toggle_ai_{room_name}
```

> **Toggle AI:** Кнопка переключает `rooms.ai_enabled`. При нажатии — `edit_message_reply_markup` обновляет текст кнопки: «🤖 Disable AI» ↔ «🤖 Enable AI». Агент (S03) проверяет `ai_enabled` при подключении.

> **Host-токен:** Ссылка для хоста включает `?hs={host_secret}`. При запросе токена через `POST /api/rooms/:room_name/token` с `host_secret` — возвращается токен с `roomAdmin: true`. Гости (без secret) получают обычный токен.

> **Google Calendar deeplink:** `join_url` в Calendar deeplink **НЕ содержит host_secret** (используется `guest_join_url = https://callsbot.com/rooms/{room_name}` без `?hs=`). Это предотвращает утечку host_secret в Google Calendar. Хост получает admin-привилегии только через ссылку в TG-сообщении.

### Изменения в POST /api/rooms/:room_name/token

```ruby
def create
  room = Room.find_by!(room_name: params[:room_name], status: "active")

  is_host = params[:host_secret].present? && room.host_secret == params[:host_secret]

  identity = "guest_#{SecureRandom.alphanumeric(8)}"
  token = LivekitService.new.generate_token(
    room.room_name, identity, params[:name],
    room_admin: is_host
  )

  render json: { token: token, server_url: ENV["LIVEKIT_WS_URL"], identity: identity }
end
```

### Изменения в DELETE /api/rooms/:room_name

В S02 добавляется проверка хоста:

```ruby
def destroy
  room = Room.find_by!(room_name: params[:room_name])

  if room.host_id.present?
    # Комната из TG — проверяем host_secret
    unless params[:host_secret] == room.host_secret
      render json: { error: "Forbidden" }, status: :forbidden and return
    end
  end

  LivekitService.new.delete_room(room.room_name)
  room.update!(status: "ended", ended_at: Time.current)
end
```

> Комнаты из S01 (без host_id) по-прежнему могут быть завершены кем угодно (MVP ограничение).

---

### /schedule \<свободный текст\>

**Формат:** Любой. Примеры:
- `/schedule Team standup завтра в 10:00`
- `/schedule на пятницу в 15:30 дизайн ревью`
- `/schedule 2026-02-25 10:00 обсуждение релиза`
- `/schedule через час созвон с командой`

**Main flow:**
1. If empty text → reply "Describe the call — topic and time. Example: `friday 10am design review`"
2. If text present:
   a. Send `sendChatAction(action: "typing")` — visual feedback while LLM thinks (1-3 sec)
   b. Call `ParseScheduleService.parse(text)` in `begin/rescue`
   c. On OpenAI error (timeout, 429, 503) → reply: "Sorry, couldn't process your request. Please try again in a minute."
3. If LLM couldn't parse (no date or topic is null/empty) → ask for missing info specifically: "I couldn't determine the [topic/time]. Please include both topic and time."
4. If parsed → **validate date** (future, max 30 days) → show confirmation with inline buttons
5. If date invalid → "Date must be in the future (max 30 days ahead). Try again."

**Confirmation message:**
```
📅 Got it:

Topic: Design review
When: Fri, Feb 28, 2026, 15:30 MSK

[✅ Confirm] [✏️ Edit] [❌ Cancel]
```

**Before confirmation — validate parsed date:**
- `scheduled_at` must be in the future (> Time.current)
- `scheduled_at` must be within 30 days
- If invalid → show error immediately, don't save: "Date must be in the future (max 30 days ahead)."

**After confirmation (✅):**
1. **Re-validate `scheduled_at > Time.current`** — время могло уйти в прошлое пока пользователь думал. Если прошло → "This time has already passed. Please try /schedule again." (state cleared)
2. Generate `room_name = "room_#{SecureRandom.alphanumeric(12)}"`
3. Generate `host_secret = SecureRandom.alphanumeric(16)`
4. **In `ActiveRecord::Base.transaction`:**
   - Create Room in DB (room_name, host_id, host_secret, topic, status: "active"). **Do NOT create LiveKit room** — created lazily on first join (see S01, `POST /api/rooms/:room_name/token`)
   - Create ScheduledCall (room_id bound immediately)
   - If either fails → rollback both (no orphan Room)
5. Reply with inline buttons:

```
✅ Call scheduled! I'll remind you 10 minutes before.
```

Inline buttons:
```
[🔗 Join Room (Host)] → URL: https://callsbot.com/rooms/{room_name}?hs={host_secret}
[📅 Google Calendar] → URL: CalendarLinkService.google_calendar_url(topic: topic, start_time: scheduled_at, join_url: guest_join_url)  # WITHOUT host_secret
[🤖 Disable AI] → callback: toggle_ai_{room_name}
```

> **Lazy creation:** Room name и DB-запись создаются сразу — URL реальный, Google Calendar deeplink содержит рабочую ссылку. Но LiveKit room **не** создаётся до первого join. Это решает проблему empty_timeout: комната не может умереть на LiveKit, потому что ещё не существует. При первом `POST /api/rooms/:room_name/token` — LiveKit room создаётся автоматически (idempotent `create_room` в S01).

**Edit (✏️):**
- Bot: "What should I change? Send the correction as text."
- User: "make it 16:00 instead"
- Bot calls LLM with context of previous parse + correction → new confirmation

**Cancel (❌):**
- Delete draft from Redis, reply: "Cancelled."

**Text reply instead of button:**
- "yes" / "ok" / "confirm" / "да" / "ок" → equivalent of ✅
- "no" / "cancel" / "нет" / "отмена" → equivalent of ❌
- Any other text → treated as correction → re-parse with context

---

### State Machine для /schedule

**Хранение:** Redis с TTL 30 минут.

**Ключ:** `schedule_flow:{user_id}`

**Значение (JSON):**
```json
{
  "state": "awaiting_confirm",
  "draft": {
    "topic": "Дизайн ревью",
    "scheduled_at": "2026-02-28T15:30:00+03:00"
  },
  "chat_id": 12345,
  "original_text": "на пятницу в 15:30 дизайн ревью"
}
```

**Состояния:**

| Состояние | Что ожидаем | Следующее |
|-----------|-------------|-----------|
| `awaiting_text` | Text with call description (if /schedule without args) | → parse → `awaiting_confirm` |
| `awaiting_confirm` | ✅ / ✏️ / ❌ or text reply | → create (→ clear state) / edit / cancel |
| `awaiting_edit` | Text with correction | → re-parse → `awaiting_confirm` |
| (nil) | Normal mode | — |

**Роутинг в TelegramCommandHandler:**

```ruby
def handle
  state = get_schedule_state(user_telegram_id)

  if state && !command_message?
    handle_schedule_flow(state)
    return
  end

  case extract_command
  when "/start"    then handle_start
  when "/help"     then handle_help
  when "/call"     then handle_call
  when "/schedule" then handle_schedule
  when "/mycalls"  then handle_mycalls
  else handle_unknown
  end
end
```

> Любая команда (/start, /call, etc.) прерывает активный flow — draft удаляется из Redis.

---

### ParseScheduleService

```ruby
class ParseScheduleService
  SYSTEM_PROMPT = <<~PROMPT
    Parse the user's schedule request. Extract:
    - topic: meeting subject (string)
    - scheduled_at: ISO 8601 datetime in Europe/Moscow timezone

    Current date and time: %{now}
    Timezone: Europe/Moscow (MSK, UTC+3)

    Rules:
    - "завтра" = tomorrow, "послезавтра" = day after tomorrow
    - "в пятницу" = next Friday (or this Friday if today is before Friday)
    - "через час" = current time + 1 hour
    - If no time specified, default to 10:00
    - If no topic specified, set topic to null

    Respond ONLY with JSON: {"topic": "...", "scheduled_at": "2026-02-25T10:00:00+03:00"}
    If you cannot parse, respond: {"error": "cannot_parse", "missing": "date|topic|both"}
  PROMPT

  # Returns parsed hash or raises ParseScheduleService::Error
  class Error < StandardError; end

  def parse(text, context: nil)
    messages = [
      { role: "system", content: format(SYSTEM_PROMPT, now: Time.current.in_time_zone("Europe/Moscow").iso8601) }
    ]
    messages << { role: "user", content: "Previous: #{context}" } if context
    messages << { role: "user", content: text }

    client = OpenAI::Client.new(request_timeout: 5)
    response = client.chat(parameters: {
      model: "gpt-4o-mini",
      messages: messages,
      response_format: { type: "json_object" },
      temperature: 0.1
    })

    JSON.parse(response.dig("choices", 0, "message", "content"))
  rescue Faraday::Error, JSON::ParserError => e
    Rails.logger.error("ParseScheduleService failed: #{e.class}: #{e.message}")
    raise Error, e.message
  end
end
```

**Стоимость:** GPT-4o-mini ~$0.15/1M input tokens. Один парс ≈ 200 токенов ≈ $0.00003. Пренебрежимо мало.

---

### /mycalls

**Логика:**
1. Найти User по telegram_id
2. Выбрать ScheduledCall где `scheduled_at > Time.current`
3. Отсортировать по дате

**Response (has calls):**
```
📋 Your upcoming calls:

1. Team standup — Feb 25, 10:00 MSK
2. Design review — Feb 26, 15:30 MSK

To cancel a call, use /cancel (coming soon)
```

**Ответ (нет звонков):**
```
No upcoming calls.

Use /schedule to plan one!
```

---

### /help

Тот же текст, что и в /start (список команд).

---

## Background Jobs

### SendReminderJob

**Расписание:** Каждую минуту (sidekiq-cron).

**Логика:**
1. Атомарно найти и заблокировать IDs (lock + includes несовместимы — includes использует отдельный запрос без SKIP LOCKED):
   ```ruby
   ids = ScheduledCall
     .joins(:room).where(rooms: { status: "active" })
     .where(reminder_sent: false)
     .where("scheduled_at BETWEEN ? AND ?", Time.current, 10.minutes.from_now)
     .lock("FOR UPDATE SKIP LOCKED")
     .pluck(:id)
   ```
2. Загрузить полные записи с ассоциациями по найденным IDs:
   ```ruby
   calls = ScheduledCall.where(id: ids).includes(:room, :user).to_a
   ```
3. Для каждой записи — отправить, потом пометить:
   ```ruby
   calls.each do |sc|
     TelegramBotService.new.send_message(
       chat_id: sc.telegram_chat_id,
       text: reminder_text(sc),
       reply_markup: join_button_markup(sc)
     )
     sc.update!(reminder_sent: true)  # Only after successful send
   rescue => e
     Rails.logger.error("Reminder failed for ScheduledCall##{sc.id}: #{e.message}")
     # reminder_sent stays false → will be retried on next cycle
   end
   ```

> **Room already created:** Room DB record is created on /schedule confirmation (not in SendReminderJob). Job only sends the reminder. LiveKit room is created lazily on first join.

> **Field `started` removed:** No longer needed — room is created immediately, not at reminder time. `reminder_sent` is sufficient.

**Race condition prevention:** `FOR UPDATE SKIP LOCKED` — PostgreSQL advisory lock на уровне строк. Если два воркера сработают одновременно, второй пропустит уже залоченные строки (вернёт пустой массив).

**Retry safety:** `reminder_sent = true` выставляется только после успешной отправки TG-сообщения. При ошибке Telegram API — запись остаётся `reminder_sent: false` и будет повторно обработана на следующем цикле (через 1 мин).

**Сообщение напоминания:**
```
⏰ Reminder: {topic} starts in 10 minutes!
```

Inline-кнопки:
```
[🔗 Join Room] → URL: https://callsbot.com/rooms/{room_name}?hs={host_secret}
[📅 Google Calendar] → URL: CalendarLinkService.google_calendar_url(...)
[🤖 Disable AI / Enable AI] → callback: toggle_ai_{room_name}  (отражает текущее состояние)
```

---

## Leave action для хоста (unified UX, v3.8)

В v3.8 двухкнопочный UX (`Leave Room` + `End for Everyone`) заменён на единый entrypoint: одна кнопка `Leave Room` для всех участников.

Для гостя клик выполняет обычный выход. Для хоста клик открывает блокирующий диалог с выбором:
- `Cancel`
- `Leave only me`
- `End for everyone`

Это изменение закрывает UX-gap из review CLB-T018: отсутствие явного подтверждения перед завершением комнаты для всех.

### Changes to CustomControlBar (from S01)

```jsx
// v3.8 unified leave flow:
function CustomControlBar({ roomName, isHost, hostSecret }) {
  // ... mic, cam from S01 ...
  const [leaveDialogOpen, setLeaveDialogOpen] = useState(false);

  async function handleLeaveOnlyMe() {
    await room.disconnect();
  }

  async function handleEndForEveryone() {
    await fetch(`/api/rooms/${roomName}`, {
      method: "DELETE",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ host_secret: hostSecret }),
    });
    await room.disconnect();
  }

  function handleLeaveClick() {
    if (!isHost) return handleLeaveOnlyMe();
    setLeaveDialogOpen(true);
  }

  return (
    <div className="control-bar">
      {/* mic, cam buttons from S01 */}
      <button className="leave-btn" onClick={handleLeaveClick}>Leave Room</button>

      {isHost && leaveDialogOpen && (
        <LeaveActionDialog
          onCancel={() => setLeaveDialogOpen(false)}
          onLeaveOnlyMe={handleLeaveOnlyMe}
          onEndForEveryone={handleEndForEveryone}
        />
      )}
    </div>
  );
}
```

### How `isHost` flows through React

1. User opens `/rooms/{room_name}?hs={host_secret}`
2. `room.js` entrypoint reads `hs` from `window.location.search`
3. `RoomApp` passes `hostSecret` to `handleJoin` → includes in POST /api/token body
4. Token API returns `{ token, server_url, identity, is_host: true/false }`
5. `RoomApp` stores `isHost` in state → passes to `VideoRoom` → `CustomControlBar`
6. Host sees one `Leave Room` button + host dialog on click. Guest sees one `Leave Room` button and exits immediately.

> **Security:** `host_secret` is passed as POST body (not URL) to token API. `End for everyone` sends `host_secret` in DELETE body. Server validates before acting.

---

## Google Calendar Deeplink

Без OAuth — просто URL с параметрами:

```ruby
class CalendarLinkService
  def self.google_calendar_url(topic:, start_time:, duration_minutes: 60, join_url: nil)
    start_str = start_time.utc.strftime("%Y%m%dT%H%M%SZ")
    end_str = (start_time + duration_minutes.minutes).utc.strftime("%Y%m%dT%H%M%SZ")
    details = join_url ? "Join: #{join_url}" : ""

    params = {
      action: "TEMPLATE",
      text: topic,
      dates: "#{start_str}/#{end_str}",
      details: details
    }
    "https://calendar.google.com/calendar/render?#{params.to_query}"
  end
end
```

> Полная Google Calendar интеграция (OAuth, создание events, синк) — отдельная спека CLB-S04.

---

## Сервисы

### TelegramBotService

```ruby
class TelegramBotService
  def initialize
    @bot = Telegram::Bot::Client.new(ENV["TELEGRAM_BOT_TOKEN"])
  end

  def send_message(chat_id:, text:, reply_markup: nil, parse_mode: "HTML")
    @bot.api.send_message(
      chat_id: chat_id,
      text: text,
      parse_mode: parse_mode,
      reply_markup: reply_markup
    )
  end

  def send_typing(chat_id:)
    @bot.api.send_chat_action(chat_id: chat_id, action: "typing")
  end

  def answer_callback_query(callback_query_id:, text: nil)
    @bot.api.answer_callback_query(
      callback_query_id: callback_query_id,
      text: text
    )
  end

  def edit_message_text(chat_id:, message_id:, text:, reply_markup: nil, parse_mode: "HTML")
    @bot.api.edit_message_text(
      chat_id: chat_id,
      message_id: message_id,
      text: text,
      parse_mode: parse_mode,
      reply_markup: reply_markup
    )
  end

  def edit_message_reply_markup(chat_id:, message_id:, reply_markup:)
    @bot.api.edit_message_reply_markup(
      chat_id: chat_id,
      message_id: message_id,
      reply_markup: reply_markup
    )
  end

  def join_button(room_name, host_secret: nil)
    url = "#{ENV['APP_BASE_URL']}/rooms/#{room_name}"
    url += "?hs=#{host_secret}" if host_secret
    Telegram::Bot::Types::InlineKeyboardMarkup.new(
      inline_keyboard: [[
        Telegram::Bot::Types::InlineKeyboardButton.new(
          text: "🔗 Join Room",
          url: url
        )
      ]]
    )
  end

  def ai_toggle_button(room_name, ai_enabled: true)
    text = ai_enabled ? "🤖 Disable AI" : "🤖 Enable AI"
    Telegram::Bot::Types::InlineKeyboardButton.new(
      text: text,
      callback_data: "toggle_ai_#{room_name}"
    )
  end

  def schedule_confirm_buttons
    Telegram::Bot::Types::InlineKeyboardMarkup.new(
      inline_keyboard: [[
        Telegram::Bot::Types::InlineKeyboardButton.new(text: "✅ Confirm", callback_data: "schedule_confirm"),
        Telegram::Bot::Types::InlineKeyboardButton.new(text: "✏️ Edit", callback_data: "schedule_edit"),
        Telegram::Bot::Types::InlineKeyboardButton.new(text: "❌ Cancel", callback_data: "schedule_cancel"),
      ]]
    )
  end

  def build_room_buttons(room, host_secret:)
    join_url = "#{ENV['APP_BASE_URL']}/rooms/#{room.room_name}"
    host_join_url = "#{join_url}?hs=#{host_secret}"
    calendar_url = CalendarLinkService.google_calendar_url(
      topic: room.topic, start_time: Time.current, join_url: join_url  # join_url WITHOUT host_secret
    )
    ai_btn = ai_toggle_button(room.room_name, ai_enabled: room.ai_enabled)

    Telegram::Bot::Types::InlineKeyboardMarkup.new(
      inline_keyboard: [
        [Telegram::Bot::Types::InlineKeyboardButton.new(text: "🔗 Join Room (Host)", url: host_join_url)],
        [Telegram::Bot::Types::InlineKeyboardButton.new(text: "📅 Google Calendar", url: calendar_url)],
        [ai_btn]
      ]
    )
  end
end
```

### TelegramCommandHandler

```ruby
class TelegramCommandHandler
  def initialize(message_or_callback, bot_service)
    @update = message_or_callback
    @bot = bot_service
  end

  def handle
    state = get_schedule_state(user_telegram_id)

    if state && !command_message?
      handle_schedule_flow(state)
      return
    end

    # Команда прерывает активный flow
    clear_schedule_state(user_telegram_id) if state

    case extract_command
    when "/start"    then handle_start
    when "/help"     then handle_help
    when "/call"     then handle_call
    when "/schedule" then handle_schedule
    when "/mycalls"  then handle_mycalls
    else handle_unknown
    end
  end

  def handle_callback(callback_query)
    case callback_query.data
    when "schedule_confirm" then confirm_schedule(callback_query)
    when "schedule_edit"    then edit_schedule(callback_query)
    when "schedule_cancel"  then cancel_schedule(callback_query)
    when /\Atoggle_ai_/    then toggle_ai(callback_query)
    end
  ensure
    # Always answer to remove loading spinner on the button (even on exception)
    @bot.answer_callback_query(callback_query_id: callback_query.id) rescue nil
  end

  private

  def get_schedule_state(telegram_id)
    json = REDIS.get("schedule_flow:#{telegram_id}")
    JSON.parse(json) if json
  end

  def set_schedule_state(telegram_id, state)
    REDIS.setex("schedule_flow:#{telegram_id}", 1800, state.to_json)  # TTL 30 мин
  end

  def clear_schedule_state(telegram_id)
    REDIS.del("schedule_flow:#{telegram_id}")
  end

  def toggle_ai(callback_query)
    room_name = callback_query.data.sub("toggle_ai_", "")
    room = Room.find_by(room_name: room_name)
    return unless room
    return unless room.host&.telegram_id == callback_query.from.id  # Only host can toggle

    # Telegram doesn't return message for messages older than 48 hours
    unless callback_query.message
      @bot.answer_callback_query(callback_query_id: callback_query.id, text: "Message expired, create a new call")
      return
    end

    room.update!(ai_enabled: !room.ai_enabled)

    # Rebuild full inline keyboard with updated AI button (reads room.ai_enabled internally)
    @bot.edit_message_reply_markup(
      chat_id: callback_query.message.chat.id,
      message_id: callback_query.message.message_id,
      reply_markup: @bot.build_room_buttons(room, host_secret: room.host_secret)
    )
  end
end
```

---

## Webhook Setup

```ruby
# lib/tasks/telegram.rake
namespace :telegram do
  task set_webhook: :environment do
    bot = Telegram::Bot::Client.new(ENV["TELEGRAM_BOT_TOKEN"])
    url = "#{ENV['APP_BASE_URL']}/telegram/webhook"
    bot.api.set_webhook(url: url, secret_token: ENV["TELEGRAM_WEBHOOK_SECRET"])
    puts "Webhook set: #{url}"
  end
end
```

---

## Авторизация и безопасность

| Контекст | Механизм |
|----------|----------|
| Telegram → Rails | `secret_token` в header при setWebhook |
| Rails → Telegram API | TELEGRAM_BOT_TOKEN |
| Идентификация пользователя | telegram_id из Update.message.from.id |
| Host-привилегии в комнате | host_secret в URL query param |
| toggle_ai callback | Проверка `callback_query.from.id == room.host.telegram_id` |

### Лимит активных комнат

```ruby
# В handle_call
active_count = Room.where(host_id: user.id, status: "active").count
if active_count >= 3
  send_message("You have too many active rooms. End one first.")
  return
end
```

---

## Тест-план

### Unit-тесты

| Что тестируем | Описание |
|---------------|----------|
| `User` model | Валидации (telegram_id uniqueness, name presence) |
| `ScheduledCall` model | Валидации, scope для upcoming calls |
| `ParseScheduleService` | Mock OpenAI, проверить парсинг разных форматов |
| `CalendarLinkService` | Корректный Google Calendar URL |
| `TelegramCommandHandler` | Каждая команда: /start, /call, /schedule, /mycalls, /help |
| `SendReminderJob` | Race condition: два воркера не отправят дубликат напоминания |
| Idempotency | Два одинаковых webhook с одним update_id → обработан только первый |
| `toggle_ai` callback | Room.ai_enabled toggled, проверка прав (только хост) |

### Интеграционные тесты

| Сценарий | Шаги |
|----------|------|
| /start → /call | Webhook → create user → create room → verify response with link |
| /schedule happy path | Webhook → parse → confirm → ScheduledCall created |
| /schedule с правкой | Parse → confirm view → ✏️ → re-parse → confirm |
| Host token | /call → open link with hs param → verify roomAdmin in token |
| Reminder | Create ScheduledCall (room already created) → run job → reminder message sent |
| Idempotency | Send same webhook twice → only one room created |
| Rate limit rooms | Create 3 rooms → 4th → error message |

### Ручное тестирование

| Сценарий | Как проверить |
|----------|---------------|
| NLP-парсинг | «завтра в 10 стендап» → корректная дата и тема |
| Текстовая правка | После парса ответить «лучше в 16:00» → время обновлено |
| Inline-кнопки | ✅ создаёт, ✏️ спрашивает, ❌ отменяет |
| Host в комнате | Хост имеет admin-привилегии (может удалить комнату) |
| End for Everyone | Host sees one Leave button → host dialog → End for everyone. Guest exits only self |
| Google Calendar | Deeplink opens Google Calendar with correct time and join URL |

---

## Риски и ограничения

| Риск | Уровень | Митигация |
|------|---------|-----------|
| GPT-4o-mini incorrectly parses date | Medium | User confirms via inline buttons. On error — ✏️ Edit. Server-side validation: scheduled_at in future, max 30 days. Validation runs BEFORE showing confirmation |
| OpenAI API unavailable | Medium | Timeout 5 sec, fallback: "Sorry, couldn't process. Please try again in a minute." No manual format fallback (avoids confusing loop) |
| MSK timezone hardcoded | Low | Sufficient for current audience. `timezone` field in users reserved for future |
| Redis unavailable (draft lost) | Low | Flow interrupted, user retries /schedule. Data not critical |
| host_secret in URL | Medium | Filtered from Rails logs (`filter_parameters`). roomAdmin token has TTL. For MVP acceptable. Consider POST-body-only approach in v2 |
| Telegram webhook retry → duplicates | Low | Idempotency check by `update_id` in Redis (TTL 60 sec) |
| Scheduled room on LiveKit resources | Low | Empty room on LiveKit consumes minimal resources. RoomCleanupJob (S01) cleans stale |
| No /cancel for scheduled calls | Low | /mycalls shows "coming soon". Full implementation — v2 |
| Sidekiq downtime → missed reminders | Low | SendReminderJob ищет `scheduled_at BETWEEN now AND 10.minutes.from_now`. При даунтайме >10 мин — напоминания для прошедших звонков пропускаются навсегда. Для MVP допустимо. В v2 — расширить окно или добавить catch-up |

---

## Acceptance Criteria / DoD

- [ ] Migrations: users, add host fields to rooms, scheduled_calls
- [ ] Models with validations and associations
- [ ] `POST /telegram/webhook` accepts updates, verifies secret
- [ ] /start creates User, replies with welcome
- [ ] /call creates Room with host_secret, sends link with inline button
- [ ] /call with topic — topic is saved
- [ ] /call checks limit (≤3 active)
- [ ] Host token: ?hs= in URL → roomAdmin: true in JWT
- [ ] DELETE /api/rooms verifies host_secret for TG rooms
- [ ] /schedule — NLP parsing via GPT-4o-mini
- [ ] /schedule — confirmation with inline buttons (✅ ✏️ ❌)
- [ ] /schedule — text correction via ✏️ button
- [ ] /schedule — text replies "yes"/"no"/"да"/"нет" work as buttons
- [ ] /schedule — **date validated after NLP parse, before showing confirmation** (future, max 30 days)
- [ ] /mycalls shows upcoming calls
- [ ] /help shows command list
- [ ] /schedule — Room + ScheduledCall created in `ActiveRecord::Base.transaction` (atomic, no orphan Room on failure)
- [ ] /schedule — Room DB record created immediately on confirm. LiveKit room NOT created (lazy creation via S01 token endpoint)
- [ ] SendReminderJob: sends reminder 10 min before, only for rooms with status "active" (skip ended rooms)
- [ ] SendReminderJob: race condition protected (FOR UPDATE SKIP LOCKED)
- [ ] sidekiq-cron configured for per-minute runs
- [ ] Google Calendar deeplink with real room URL (WITHOUT host_secret)
- [ ] Idempotency: Telegram webhook dedup by update_id in Redis
- [ ] Redis connection via ConnectionPool (not Redis.current)
- [ ] Schedule flow TTL = 30 minutes
- [ ] /mycalls shows "cancel — coming soon"
- [ ] Unknown commands → friendly reply with /help
- [ ] Rake task for webhook registration
- [ ] Redis-based state machine for /schedule flow
- [ ] Lazy room creation: /schedule confirmation creates DB record, NOT LiveKit room
- [ ] Google Calendar deeplink — inline URL button (not text)
- [ ] ParseScheduleService: request_timeout: 5 sec, rescue Faraday::Error with "try again in a minute"
- [ ] Typing action (sendChatAction) before calling ParseScheduleService
- [ ] **Одна кнопка `Leave Room` в CustomControlBar для всех ролей; для host — блокирующий диалог (`Cancel` / `Leave only me` / `End for everyone`)**
- [ ] **Host dialog: `Escape` закрывает диалог, поведение backdrop определено**
- [ ] **Host dialog: `End for everyone` использует `DELETE /api/rooms/:room_name` + `host_secret` + request timeout (AbortController)**
- [ ] **Host dialog: loading/disabled state на время `Leaving...`/`Ending...`**
- [ ] **isHost prop flows: URL ?hs= → POST token body → response is_host → React state → CustomControlBar**
- [ ] **host_secret added to Rails filter_parameters (prevents log leaks)**
- [ ] **answer_callback_query in ensure block (always clears loading spinner)**
- [ ] Migration `add_ai_enabled_to_rooms` (boolean, default: true)
- [ ] Inline callback button «🤖 Disable AI» / «🤖 Enable AI» в сообщениях /call и /schedule confirm
- [ ] `toggle_ai` callback handler: проверяет `room.host&.telegram_id == callback_query.from.id`, переключает `rooms.ai_enabled`, обновляет inline keyboard. Для комнат без host_id (S01) → silent ignore
- [ ] Reminder message включает AI toggle кнопку с актуальным состоянием
- [ ] /call: при ошибке LiveKit → сообщение "Sorry, couldn't create room. Try again later."
- [ ] /schedule confirm: при ошибке создания Room/ScheduledCall → сообщение "Sorry, something went wrong. Try again."
- [ ] SendReminderJob: `reminder_sent = true` только после успешной отправки TG-сообщения
- [ ] RoomCleanupJob обновлён: фильтр по scheduled_calls (не завершать комнаты с будущими звонками)
- [ ] DB indexes: `scheduled_calls(scheduled_at, reminder_sent)`, `scheduled_calls(user_id)`, `rooms(host_id)`
- [ ] All bot messages in English

---

## Зависимости и порядок

- **Зависит от:** CLB-S01 (Room model, LivekitService, token endpoint, React UI)
- **Блокирует:** CLB-S03 (саммари отправляются через TelegramBotService), CLB-S04 (Google Calendar OAuth)

---

## Связанные документы

- Архитектура: [CLB-architecture.md](../CLB-architecture.md)
- SDK Reference: [sdk_reference.md](../5.%20unsorted/sdk_reference.md) (секции 1, 3)
- Ревью: [specs_review.md](../5.%20unsorted/specs_review.md) (P6-P12, K1-K2)
- Google Calendar OAuth: CLB-S04 (planned)

---

## Задачи

| ID | Задача | Статус |
|----|--------|--------|
| [CLB-T011](../3.%20tasks/S02/CLB-T011_s02_migrations_models.md) | Миграции (users, host fields, ai_enabled, scheduled_calls) + модели | draft |
| [CLB-T012](../3.%20tasks/S02/CLB-T012_s02_telegram_webhook_controller.md) | TelegramWebhooksController — webhook, auth, idempotency | draft |
| [CLB-T013](../3.%20tasks/S02/CLB-T013_s02_telegram_bot_service.md) | TelegramBotService — отправка сообщений, inline-кнопки | draft |
| [CLB-T014](../3.%20tasks/S02/CLB-T014_s02_calendar_link_service.md) | CalendarLinkService + ParseScheduleService (NLP) | draft |
| [CLB-T015](../3.%20tasks/S02/CLB-T015_s02_telegram_command_handler.md) | TelegramCommandHandler — команды бота | draft |
| [CLB-T016](../3.%20tasks/S02/CLB-T016_s02_schedule_flow.md) | /schedule flow — state machine + NLP | draft |
| [CLB-T017](../3.%20tasks/Done/S02/CLB-T017_s02_send_reminder_job_done.md) | SendReminderJob — напоминания за 10 мин | ✅ done |
| [CLB-T018](../3.%20tasks/S02/CLB-T018_s02_host_token_end_for_everyone.md) | Host Token + End for Everyone | draft |
| [CLB-T019](../3.%20tasks/S02/CLB-T019_s02_integration_tests.md) | Интеграционные тесты S02 | draft |
| [CLB-T036](../3.%20tasks/Done/S02/CLB-T036_s02_unified_leave_button_host_dialog_done.md) | Unified Leave UX: host dialog вместо второй кнопки | ✅ done |
