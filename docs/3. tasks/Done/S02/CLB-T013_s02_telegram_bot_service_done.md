# Задача: TelegramBotService

**ID:** CLB-T013
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T011, CLB-T014

---

## Описание

Реализовать `TelegramBotService` — обёртка над `telegram-bot-ruby` для отправки сообщений, inline-кнопок, typing action, edit_message. Включает хелперы для построения inline-клавиатур: join_button, ai_toggle_button, schedule_confirm_buttons, полная room keyboard.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/telegram_bot_service.rb` | Создать |
| `test/services/telegram_bot_service_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `send_message(chat_id:, text:, reply_markup:, parse_mode: "HTML")`
- [ ] `send_typing(chat_id:)` — sendChatAction с action: "typing"
- [ ] `answer_callback_query(callback_query_id:, text:)`
- [ ] `edit_message_text(chat_id:, message_id:, text:, reply_markup:, parse_mode:)`
- [ ] `edit_message_reply_markup(chat_id:, message_id:, reply_markup:)`
- [ ] `join_button(room_name, host_secret: nil)` — URL-кнопка, с ?hs= если host_secret
- [ ] `ai_toggle_button(room_name, ai_enabled:)` — callback-кнопка "🤖 Disable AI" / "🤖 Enable AI"
- [ ] `schedule_confirm_buttons` — inline keyboard ✅/✏️/❌
- [ ] `build_room_buttons(room, host_secret:)` — полная клавиатура: Join + Calendar + AI toggle
- [ ] Тесты: проверка формирования кнопок, URL с host_secret

---

## Заметки

- `Telegram::Bot::Client.new(ENV["TELEGRAM_BOT_TOKEN"])` — инициализация в конструкторе
- Кнопки бывают URL (Join Room, Google Calendar) и callback (schedule confirm, AI toggle)
- `build_room_buttons` используется в /call, /schedule confirm и SendReminderJob
- Зависимость от T014 обусловлена тем, что `build_room_buttons` вызывает `CalendarLinkService.google_calendar_url`. Цепочка: T011 → T014 → T013 → T015

---

## Code Review

**Дата:** 2026-03-04
**Reviewer:** Claude Sonnet 4.6
**Проходов:** 1

### Итог

| Severity | Count |
|----------|-------|
| CRITICAL | 0 |
| HIGH     | 0 |
| MEDIUM   | 2 |
| LOW      | 3 |

Код функционально корректен. MEDIUM #1 (JOIN_BASE_URL) — закрыт. MEDIUM #4 (новый) — нет тестов на API wrappers. Три LOW: два архитектурных (unfixed), один — дефектный mock в тестах (новый).

**Ревью #2 (2026-03-04, Claude Sonnet 4.6, ручное):** +1 MEDIUM, +1 LOW относительно autodev-ревью.

---

### 🟡 MEDIUM

#### T013-Issue #1: `JOIN_BASE_URL` — константа вычисляется при загрузке класса

**Файл:** `app/services/telegram_bot_service.rb:5`

```ruby
JOIN_BASE_URL = ENV.fetch("APP_BASE_URL", "http://localhost:3000")
```

**Проблема:** Константа вычисляется один раз — когда класс загружается. Если `APP_BASE_URL` не установлен в ENV на момент первой загрузки класса, значение замораживается как `"http://localhost:3000"` **навсегда** для процесса. Любой последующий `ENV["APP_BASE_URL"] = "..."` (например, в тестах или при hotreload) не меняет `JOIN_BASE_URL`.

В тестах это работает случайно: `setup` устанавливает `ENV["APP_BASE_URL"]` до первой ссылки на класс (lazy autoload в test env). Если порядок запуска тестов изменится или класс окажется загружен раньше, тесты сломаются.

**Рекомендация:** Заменить на метод или читать ENV в месте использования:
```ruby
def base_url
  ENV.fetch("APP_BASE_URL", "http://localhost:3000")
end
```

**Когда фиксить:** Желательно до T015 (когда TelegramCommandHandler начнёт использовать этот сервис в production-like окружении).

**✅ FIXED 2026-03-04:** Константа `JOIN_BASE_URL` удалена. Добавлен приватный метод `base_url` (строка 103). Все обращения к `JOIN_BASE_URL` заменены на `base_url`. Тесты: 25 runs, 0 failures.

---

### 🟢 LOW

#### T013-Issue #2: `host_secret` не URL-encoded в `join_button`

**Файл:** `app/services/telegram_bot_service.rb:49`

```ruby
url += "?hs=#{host_secret}" if host_secret.present?
```

`host_secret` не прогоняется через `CGI.escape`. Для `SecureRandom.alphanumeric` (только `[a-zA-Z0-9]`) безопасно, но это fragile assumption. Если формат `host_secret` когда-либо изменится (hexdigest, UUID с дефисом, etc.), URL сломается.

**Рекомендация:** `url += "?hs=#{CGI.escape(host_secret.to_s)}"` (потребует `require "cgi"` вверху файла).

---

#### T013-Issue #3: `room_name` в `callback_data` без санитизации

**Файл:** `app/services/telegram_bot_service.rb:63`

```ruby
callback_data: "toggle_ai:#{room_name}"
```

Если `room_name` когда-либо будет содержать `:`, парсер в TelegramCommandHandler, использующий `split(":")`, получит лишний элемент. Сейчас room_name — alphanumeric (SecureRandom), поэтому не воспроизводится. Но соглашение fragile.

**Рекомендация:** В TelegramCommandHandler парсить `split(":", 2)` для защиты, или документировать ограничение на формат room_name.

---

### 🟡 MEDIUM (Ревью #2)

#### T013-Issue #4: Нет тестов на Telegram API wrapper-методы

**Файл:** `test/services/telegram_bot_service_test.rb`

Тестовый файл проверяет только keyboard builders (`join_button`, `ai_toggle_button`, `schedule_confirm_buttons`, `build_room_buttons`). Ни один из пяти API-методов (`send_message`, `send_typing`, `answer_callback_query`, `edit_message_text`, `edit_message_reply_markup`) не покрыт тестом.

Если в этих методах сломается что-то (неверные параметры, устаревший API, опечатка в ключе), тесты не поймают — ошибка обнаружится только в runtime.

**Пример что не тестируется:** `send_message` добавляет `reply_markup` только если он передан — это условие `if reply_markup` не проверяется. `answer_callback_query` не проверяет что опциональный `text` работает.

**Рекомендация:** Добавить хотя бы smoke-тесты на каждый метод с проверкой что `@mock_api` получает правильный вызов с ожидаемыми параметрами.

**Когда фиксить:** До T015 (когда TelegramCommandHandler начнёт вызывать эти методы).

---

### 🟢 LOW (Ревью #2)

#### T013-Issue #5: Сломанный mock в setup — `mock_client.api` возвращает nil

**Файл:** `test/services/telegram_bot_service_test.rb:14-18`

```ruby
@mock_api = Minitest::Mock.new
mock_client = Object.new
mock_client.define_singleton_method(:api) { @mock_api }   # ← багажная строка

Telegram::Bot::Client.stub(:new, mock_client) do
  @service = TelegramBotService.new
end
```

Внутри `define_singleton_method`, `self` — это `mock_client`, а не тестовый объект. Поэтому `@mock_api` — это instance variable самого `mock_client` (nil, никогда не устанавливался). Итого `mock_client.api` возвращает `nil`, а не тестовый mock.

Тесты работают только благодаря второму (корректному) mock-setup через `instance_variable_set` на строках 22-25:

```ruby
@service.instance_variable_set(:@bot, Object.new.tap { |b|
  api = @mock_api  # захватывает через локальную переменную — правильно
  b.define_singleton_method(:api) { api }
})
```

Первый `define_singleton_method` — мёртвый код, который вводит в заблуждение при чтении. Если разработчик уберёт `instance_variable_set`, думая что первый stub достаточен — тесты упадут с неочевидной ошибкой.

**Рекомендация:** Убрать первый `mock_client.define_singleton_method(:api)` или заменить на `mock_client.instance_variable_set(:@mock_api, @mock_api)` до вызова `define_singleton_method`.
