# Справочник SDK: LiveKit, Telegram Bot, livekit-agents

**Дата:** 2026-02-24
**Назначение:** Подробный справочник по всем внешним SDK, используемым в проекте. Верифицировано по актуальной документации.

---

## 1. livekit-server-sdk (Ruby)

**Gem:** `livekit-server-sdk`
**Версия:** 0.9.0
**Ruby:** >= 2.6.0
**Лицензия:** Apache 2.0
**Источники:**
- GitHub: https://github.com/livekit/server-sdk-ruby
- RubyGems: https://rubygems.org/gems/livekit-server-sdk
- RubyDoc: https://www.rubydoc.info/gems/livekit-server-sdk
- LiveKit Docs (токены): https://docs.livekit.io/home/server/generating-tokens/
- LiveKit Docs (Room Service): https://docs.livekit.io/reference/server/server-apis/

### Установка

```ruby
# Gemfile
gem "livekit-server-sdk", "~> 0.9"
```

### Инициализация клиента

```ruby
require "livekit"

client = LiveKit::RoomServiceClient.new(
  "https://my.livekit.instance",
  api_key: "your-api-key",
  api_secret: "your-api-secret"
)

# Или через ENV:
# LIVEKIT_API_KEY
# LIVEKIT_API_SECRET
```

### Создание комнаты

```ruby
client.create_room(name, **options)
```

**Параметры:**

| Параметр | Тип | Обязательный | Описание |
|----------|-----|-------------|----------|
| `name` | String | Да | Имя/идентификатор комнаты |
| `empty_timeout` | Integer | Нет | Таймаут в секундах после опустошения комнаты |
| `max_participants` | Integer | Нет | Максимальное число участников |
| `egress` | Hash | Нет | Конфигурация записи |
| `metadata` | String | Нет | Произвольные метаданные |
| `min_playout_delay` | Integer | Нет | Мин. задержка воспроизведения (мс) |
| `max_playout_delay` | Integer | Нет | Макс. задержка воспроизведения (мс) |
| `sync_streams` | Boolean | Нет | Синхронизация потоков |
| `departure_timeout` | Integer | Нет | Таймаут при уходе участника (сек) |

**Пример:**
```ruby
client.create_room("room_abc123", empty_timeout: 300, max_participants: 10)
```

### Генерация Access Token

```ruby
token = LiveKit::AccessToken.new(
  api_key: "your-api-key",
  api_secret: "your-api-secret"
)
token.identity = "user-123"          # Уникальный ID участника
token.name = "John Doe"              # Отображаемое имя
token.video_grant = LiveKit::VideoGrant.new(
  roomJoin: true,
  room: "room_abc123",
  canPublish: true,
  canSubscribe: true,
  roomAdmin: false
)
jwt = token.to_jwt
```

**VideoGrant — все параметры:**

| Параметр | Тип | Default | Описание |
|----------|-----|---------|----------|
| `roomCreate` | Boolean | false | Создание/удаление комнат |
| `roomJoin` | Boolean | false | Вход в комнату |
| `roomList` | Boolean | false | Список комнат |
| `roomRecord` | Boolean | false | Запись |
| `roomAdmin` | Boolean | false | Администрирование комнаты |
| `room` | String | nil | Имя конкретной комнаты |
| `canPublish` | Boolean | false | Публикация аудио/видео |
| `canPublishSources` | Array | nil | Ограничение источников |
| `canPublishData` | Boolean | false | Отправка data messages |
| `canSubscribe` | Boolean | false | Подписка на треки других |
| `canUpdateOwnMetadata` | Boolean | false | Обновление своих метаданных |
| `hidden` | Boolean | false | Невидимый участник |
| `recorder` | Boolean | false | Пометка как recorder |
| `ingressAdmin` | Boolean | false | Управление ingress |

**TTL:** По умолчанию 600 секунд (10 минут). Можно переопределить через `ttl` (в секундах).

### Удаление комнаты

```ruby
client.delete_room(room: "room_abc123")
```

Удаляет комнату и отключает всех участников.

### Другие методы RoomServiceClient

```ruby
# Список активных комнат
client.list_rooms                          # все
client.list_rooms(names: ["room_abc123"])   # по имени

# Участники в комнате
client.list_participants(room: "room_abc123")

# Мьют трека
client.mute_published_track(
  room: "room_abc123",
  identity: "user-123",
  track_sid: "TR_xxx",
  muted: true
)

# Удалить участника
client.remove_participant(room: "room_abc123", identity: "user-123")
```

---

## 2. livekit-client (JavaScript)

**Пакет:** `livekit-client`
**Версия:** ^2.x
**Источники:**
- npm: https://www.npmjs.com/package/livekit-client
- GitHub: https://github.com/livekit/client-sdk-js
- LiveKit Docs (Frontend): https://docs.livekit.io/references/client-sdks/

### Установка

```bash
yarn add livekit-client
```

### Подключение к комнате

```javascript
import { Room, RoomEvent, Track } from "livekit-client";

const room = new Room();

// Подписка на события
room.on(RoomEvent.ParticipantConnected, (participant) => { ... });
room.on(RoomEvent.ParticipantDisconnected, (participant) => { ... });
room.on(RoomEvent.TrackSubscribed, (track, publication, participant) => { ... });
room.on(RoomEvent.TrackUnsubscribed, (track, publication, participant) => { ... });
room.on(RoomEvent.Disconnected, (reason) => { ... });
room.on(RoomEvent.ActiveSpeakersChanged, (speakers) => { ... });

// Подключение
await room.connect(serverUrl, token);

// Публикация локальных треков (камера + микрофон)
await room.localParticipant.enableCameraAndMicrophone();
```

### Управление медиа

```javascript
// Микрофон
await room.localParticipant.setMicrophoneEnabled(true/false);

// Камера
await room.localParticipant.setCameraEnabled(true/false);

// Screen share
await room.localParticipant.setScreenShareEnabled(true/false);
```

### Отключение

```javascript
await room.disconnect();
```

### Рендеринг видео

```javascript
// При подписке на трек
room.on(RoomEvent.TrackSubscribed, (track, publication, participant) => {
  if (track.kind === Track.Kind.Video) {
    const element = track.attach();  // Возвращает <video> элемент
    document.getElementById("video-grid").appendChild(element);
  }
  if (track.kind === Track.Kind.Audio) {
    const element = track.attach();  // Возвращает <audio> элемент
    document.body.appendChild(element);  // Аудио не нужно показывать
  }
});

// При отписке
room.on(RoomEvent.TrackUnsubscribed, (track) => {
  track.detach().forEach((el) => el.remove());
});
```

### Ключевые RoomEvent'ы

| Событие | Когда срабатывает |
|---------|------------------|
| `ParticipantConnected` | Новый участник подключился |
| `ParticipantDisconnected` | Участник ушёл |
| `TrackSubscribed` | Получен видео/аудио трек |
| `TrackUnsubscribed` | Трек отключён |
| `TrackMuted` | Трек замьючен |
| `TrackUnmuted` | Трек размьючен |
| `ActiveSpeakersChanged` | Изменился список говорящих |
| `Disconnected` | Отключение от комнаты |
| `Reconnecting` | Переподключение |
| `Reconnected` | Переподключение успешно |
| `ConnectionQualityChanged` | Изменилось качество соединения |

---

## 3. telegram-bot-ruby

**Gem:** `telegram-bot-ruby`
**Версия:** 2.5.0 (14 декабря 2025)
**Ruby:** >= 2.7
**Источники:**
- GitHub: https://github.com/atipugin/telegram-bot-ruby
- RubyGems: https://rubygems.org/gems/telegram-bot-ruby
- RubyDoc: https://www.rubydoc.info/gems/telegram-bot-ruby/2.5.0
- Telegram Bot API: https://core.telegram.org/bots/api
- Telegram Webhooks: https://core.telegram.org/bots/webhooks

### Установка

```ruby
# Gemfile
gem "telegram-bot-ruby", "~> 2.5"
```

**Зависимости gem'а:**
- `dry-struct (~> 1.6)` — type system
- `faraday (~> 2.0)` — HTTP client
- `faraday-multipart (~> 1.0)` — file uploads
- `zeitwerk (~> 2.6)` — auto-loading

### Инициализация

```ruby
require "telegram/bot"

bot = Telegram::Bot::Client.new(ENV["TELEGRAM_BOT_TOKEN"])
```

### Webhook Mode (Rails)

В отличие от polling, webhook требует свой web-сервер. Telegram отправляет POST с JSON-телом.

#### Установка webhook

```ruby
bot.api.set_webhook(
  url: "https://callsbot.com/telegram/webhook",
  secret_token: "your-secret-token"  # Telegram отправит в header X-Telegram-Bot-Api-Secret-Token
)

# Проверка
info = bot.api.get_webhook_info
puts info.url

# Удаление
bot.api.delete_webhook
```

**Требования:** HTTPS обязательно. Поддерживаемые порты: 443, 80, 88, 8443.

#### Обработка в Rails controller

```ruby
class TelegramWebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token

  def create
    # Проверка секрета
    unless request.headers["X-Telegram-Bot-Api-Secret-Token"] == ENV["TELEGRAM_WEBHOOK_SECRET"]
      head :unauthorized
      return
    end

    data = JSON.parse(request.body.read)
    update = Telegram::Bot::Types::Update.new(data)

    if update.message
      handle_message(update.message)
    elsif update.callback_query
      handle_callback(update.callback_query)
    end

    head :ok
  end
end
```

### Отправка сообщений

```ruby
# Простое текстовое сообщение
bot.api.send_message(
  chat_id: chat_id,
  text: "Hello!"
)

# С HTML-форматированием
bot.api.send_message(
  chat_id: chat_id,
  text: "<b>Bold</b> and <i>italic</i>",
  parse_mode: "HTML"
)

# С Markdown
bot.api.send_message(
  chat_id: chat_id,
  text: "*Bold* and _italic_",
  parse_mode: "Markdown"
)

# С опциями
bot.api.send_message(
  chat_id: chat_id,
  text: "Message",
  disable_notification: true,
  reply_to_message_id: message_id
)
```

### Inline Keyboard (inline-кнопки)

```ruby
# URL-кнопка
kb = [[
  Telegram::Bot::Types::InlineKeyboardButton.new(
    text: "🔗 Open",
    url: "https://example.com"
  )
]]

# Callback-кнопка
kb = [[
  Telegram::Bot::Types::InlineKeyboardButton.new(
    text: "Yes",
    callback_data: "confirm_yes"
  ),
  Telegram::Bot::Types::InlineKeyboardButton.new(
    text: "No",
    callback_data: "confirm_no"
  )
]]

markup = Telegram::Bot::Types::InlineKeyboardMarkup.new(inline_keyboard: kb)

bot.api.send_message(
  chat_id: chat_id,
  text: "Choose:",
  reply_markup: markup
)
```

### Обработка callback_query

```ruby
# В webhook handler
if update.callback_query
  query = update.callback_query

  case query.data
  when "confirm_yes"
    bot.api.send_message(chat_id: query.from.id, text: "Confirmed!")
  when "confirm_no"
    bot.api.send_message(chat_id: query.from.id, text: "Cancelled.")
  end

  # Обязательно ответить, чтобы убрать loading на кнопке
  bot.api.answer_callback_query(callback_query_id: query.id)
end
```

### Reply Keyboard (обычные кнопки)

```ruby
kb = [[{ text: "Option A" }, { text: "Option B" }]]

markup = Telegram::Bot::Types::ReplyKeyboardMarkup.new(
  keyboard: kb,
  one_time_keyboard: true,
  resize_keyboard: true
)

bot.api.send_message(
  chat_id: chat_id,
  text: "Select:",
  reply_markup: markup
)
```

### Все ключевые методы API

```ruby
# Сообщения
bot.api.send_message(chat_id:, text:, parse_mode:, reply_markup:)
bot.api.edit_message_text(chat_id:, message_id:, text:)
bot.api.delete_message(chat_id:, message_id:)
bot.api.forward_message(chat_id:, from_chat_id:, message_id:)
bot.api.send_photo(chat_id:, photo:)
bot.api.send_document(chat_id:, document:)

# Webhook
bot.api.set_webhook(url:, secret_token:)
bot.api.delete_webhook
bot.api.get_webhook_info

# Callback
bot.api.answer_callback_query(callback_query_id:, text:, show_alert:)

# Файлы
bot.api.get_file(file_id:)
```

**Все методы доступны в snake_case и camelCase:**
`send_message` = `sendMessage`, `set_webhook` = `setWebhook` и т.д.

---

## 4. livekit-agents (Python)

**Пакет:** `livekit-agents`
**Версия:** ~1.0+ (активно развивается)
**Python:** >= 3.10
**Источники:**
- PyPI: https://pypi.org/project/livekit-agents/
- GitHub: https://github.com/livekit/agents
- Docs: https://docs.livekit.io/agents/
- OpenAI Realtime plugin: https://docs.livekit.io/agents/models/realtime/plugins/openai/
- Sessions: https://docs.livekit.io/agents/logic/sessions/
- Starter: https://github.com/livekit-examples/agent-starter-python
- Examples: https://github.com/livekit-examples/python-agents-examples

### Установка

```bash
pip install "livekit-agents[openai,silero]~=1.0"

# Полный набор плагинов
pip install "livekit-agents[openai,silero,deepgram,cartesia,turn-detector]~=1.0"
```

### Базовая структура agent.py

```python
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli
from livekit.agents.voice import AgentSession
from livekit.plugins import openai, silero

async def entrypoint(ctx: JobContext):
    # Подключиться к комнате
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)

    # Создать сессию с OpenAI Realtime
    session = AgentSession(
        llm=openai.realtime.RealtimeModel(
            voice="alloy",
            temperature=0.8,
            instructions="You are a helpful assistant.",
        ),
        vad=silero.VAD.load(),
    )

    # Запустить агента в комнате
    session.start(ctx.room)

    # Ожидать завершения
    await session.wait()

if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
```

### CLI-команды

```bash
# Скачать модели (Silero VAD, turn detector)
python -m agent download-files

# Консольный режим (тест в терминале)
python -m agent console

# Dev-режим (подключается к LiveKit)
python -m agent dev

# Production
python -m agent start
```

### Auto-Subscribe Mode

```python
# Только аудио (для голосового агента)
await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)

# Все треки
await ctx.connect(auto_subscribe=AutoSubscribe.SUBSCRIBE_ALL)

# Ничего (ручное управление)
await ctx.connect(auto_subscribe=AutoSubscribe.SUBSCRIBE_NONE)
```

По умолчанию агент привязывается к первому подключившемуся участнику. Можно переопределить:

```python
room_io.set_participant(specific_participant)
```

### OpenAI Realtime Model

```python
from livekit.plugins import openai

model = openai.realtime.RealtimeModel(
    voice="alloy",           # Варианты: alloy, echo, fable, onyx, sage, shimmer, marin
    temperature=0.8,         # Диапазон: 0.6–1.2
    modalities=["text", "audio"],  # или ["text"] для text-only + отдельный TTS
    instructions="System prompt here.",
    turn_detection=TurnDetection(
        type="semantic_vad",   # или "server_vad"
        eagerness="medium",    # low, medium, high
        create_response=True,
    ),
)
```

**Turn Detection:**
- `semantic_vad` — анализирует содержание речи для определения конца фразы (умнее, но медленнее)
- `server_vad` — определяет по паузам тишины (быстрее, default 500ms)

### Жизненный цикл сессии

```
Initializing → Starting → Running → Closing
                            ↓
                    listening ↔ thinking ↔ speaking
```

### Обнаружение завершения звонка

```python
# Через событие shutdown
@ctx.on("shutdown")
async def on_shutdown():
    # Вызывается при завершении — отключение участника, удаление комнаты
    # Таймаут: 60 секунд на cleanup
    await generate_and_send_summary()
```

**Причины завершения:**
- `CLIENT_INITIATED` — участник отключился
- `ROOM_DELETED` — комната удалена через API
- `USER_REJECTED` — вызов отклонён

### Доступ к истории разговора

```python
# Через session report
@ctx.on_session_close()
async def on_session_end(report):
    session_id = report.session_id
    participant_id = report.participant_id
    duration = report.duration
    conversation = report.conversation_history   # Полная история turn-by-turn
    events = report.events                       # Все события сессии
```

### События сессии

| Событие | Описание |
|---------|----------|
| `agent_state_changed` | Переход между состояниями агента |
| `user_state_changed` | Изменение статуса пользователя |
| `user_input_transcribed` | Речь → текст |
| `conversation_item_added` | Новое сообщение в истории |
| `close` | Сессия завершена |

### ENV-переменные

```bash
# LiveKit
LIVEKIT_URL=wss://calls.callsbot.com
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...

# OpenAI
OPENAI_API_KEY=...
```

---

## 5. Паттерны из reference-кода

> Это паттерны из `reference/` (read-only, Bizdevim). Используются ТОЛЬКО как справочный материал. Код из reference копировать ЗАПРЕЩЕНО.

### Генерация room_name

```
"room_" + nanoid(12)
```

В нашем случае (Rails):
```ruby
"room_#{SecureRandom.alphanumeric(12)}"
```

### Генерация guest identity

```
"guest_" + nanoid(8)
```

В нашем случае:
```ruby
"guest_#{SecureRandom.alphanumeric(8)}"
```

### Параметры при создании комнаты

```
emptyTimeout: 300  (5 минут)
```

### Token grants — Host vs Guest

| Grant | Host | Guest |
|-------|------|-------|
| roomJoin | true | true |
| roomAdmin | **true** | false |
| canPublish | true | true |
| canSubscribe | true | true |

### Валидация имени гостя

- Максимум 30 символов
- Только буквы (латиница + кириллица), цифры, пробелы

### Rate limiting (reference)

В reference: 10 запросов/мин/IP на guest join. Наша реализация может использовать `rack-attack` gem.

---

_Документ создан 2026-02-24. Перед реализацией каждой спеки — верифицировать API по актуальным источникам (ссылки выше)._
