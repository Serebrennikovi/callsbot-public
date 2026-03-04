# Задача: CalendarLinkService + ParseScheduleService

**ID:** CLB-T014
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011

---

## Описание

Реализовать два сервиса: `CalendarLinkService` — генерация Google Calendar deeplink URL, и `ParseScheduleService` — NLP-парсинг свободного текста /schedule через GPT-4o-mini.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/calendar_link_service.rb` | Создать |
| `app/services/parse_schedule_service.rb` | Создать |
| `Gemfile` | Изменить — добавить `ruby-openai ~> 7.0` |
| `test/services/calendar_link_service_test.rb` | Создать |
| `test/services/parse_schedule_service_test.rb` | Создать |

---

## Acceptance Criteria

### CalendarLinkService

- [ ] `CalendarLinkService.google_calendar_url(topic:, start_time:, duration_minutes: 60, join_url: nil)`
- [ ] URL format: `https://calendar.google.com/calendar/render?action=TEMPLATE&text=...&dates=.../...&details=...`
- [ ] Даты в UTC формате `YYYYMMDDTHHMMSSz`
- [ ] `join_url` включается в details если передан
- [ ] Тесты: корректный URL, правильные даты, с/без join_url

### ParseScheduleService

- [ ] `ParseScheduleService.new.parse(text, context: nil)` → Hash с `topic` и `scheduled_at` (ISO 8601)
- [ ] System prompt включает текущее время в Moscow timezone
- [ ] `context` — для повторного парса при редактировании (✏️ Edit)
- [ ] GPT-4o-mini, response_format: json_object, temperature: 0.1, request_timeout: 5
- [ ] При ошибке OpenAI (Faraday::Error, JSON::ParserError) → raises `ParseScheduleService::Error`
- [ ] Тесты (с mock OpenAI): парсинг "завтра в 10 стендап", error handling

---

## Заметки

- Google Calendar deeplink НЕ содержит host_secret в join_url (безопасность)
- ParseScheduleService стоимость ~$0.00003/запрос — пренебрежимо мало
- При OpenAI unavailable — бот говорит "try again in a minute" (обрабатывается в TelegramCommandHandler)

---

## Code Review

**Дата:** 2026-03-04
**Reviewer:** Claude Sonnet 4.6
**Проходов:** 1

### Итог

| Severity | Count |
|----------|-------|
| CRITICAL | 0 |
| HIGH     | 1 |
| MEDIUM   | 5 |
| LOW      | 3 |

HIGH #1 и два MEDIUM (#3, #5) — закрыты. MEDIUM #7 (новый): `NoMethodError` при нестандартном JSON от GPT. Два LOW (новых): inspect в логах + отсутствующий тест.

**Ревью #2 (2026-03-04, Claude Sonnet 4.6, ручное):** +1 MEDIUM, +2 LOW относительно autodev-ревью.

---

### 🔴 HIGH

#### T014-Issue #1: `TypeError` не перехватывается при ошибках OpenAI API

**Файл:** `app/services/parse_schedule_service.rb:49-53`

```ruby
content = response.dig("choices", 0, "message", "content")
JSON.parse(content)
rescue Faraday::Error, JSON::ParserError => e
  raise Error, e.message
end
```

**Проблема:** `ruby-openai` v7 **не поднимает** исключения для HTTP-ошибок (401 Unauthorized, 429 Rate Limit, 500 Server Error). Вместо этого возвращает hash с ключом `"error"`, без `"choices"`. Тогда:

```ruby
response.dig("choices", 0, "message", "content")  # → nil
JSON.parse(nil)  # → TypeError: no implicit conversion of nil into String
```

`TypeError` **не перехватывается** `rescue Faraday::Error, JSON::ParserError`. Вместо ожидаемого `ParseScheduleService::Error` до вызывающего кода долетает `TypeError`.

**Воспроизводится при:** квота OpenAI исчерпана, невалидный API key в runtime, OpenAI 500, контент-фильтр сработал.

**Последствия:** `TelegramCommandHandler` ожидает `ParseScheduleService::Error`, но получает `TypeError` → unhandled exception → запрос падает без ответа пользователю.

**Фикс:**
```ruby
content = response.dig("choices", 0, "message", "content")
raise Error, "OpenAI returned no content: #{response["error"]&.dig("message") || response.inspect}" unless content
JSON.parse(content)
rescue Faraday::Error, JSON::ParserError, TypeError => e
  raise Error, e.message
end
```

**Когда фиксить:** До T015 (TelegramCommandHandler будет использовать ParseScheduleService в production).

**✅ FIXED 2026-03-04:** Добавлена проверка `unless content` с raise Error. `TypeError` добавлен в rescue. Тесты: 25 runs, 0 failures.

---

### 🟡 MEDIUM

#### T014-Issue #2: Два подряд `role: "user"` сообщения при `context`

**Файл:** `app/services/parse_schedule_service.rb:31-33`

```ruby
messages = [ { role: "system", content: system_content } ]
messages << { role: "user", content: "Previous context: #{context}" } if context
messages << { role: "user", content: text }
```

При наличии `context` — два подряд сообщения `role: "user"`. OpenAI API это принимает, но модель обучена на чередующихся `user`/`assistant` парах. Два подряд `user` семантически неправильны: "Previous context" — не то, что пользователь говорил, а контекст.

**Рекомендация:** Инжектировать `context` прямо в system prompt или использовать правильную пару:
```ruby
messages << { role: "user",      content: context }
messages << { role: "assistant", content: "Understood." }
messages << { role: "user",      content: text }
```

**Когда фиксить:** S02 (при реализации T016 /schedule edit flow).

---

#### T014-Issue #3: Нет валидации структуры JSON-ответа от GPT

**Файл:** `app/services/parse_schedule_service.rb:50`

```ruby
JSON.parse(content)
```

Возвращается напрямую. Если GPT вернёт `{"error": "cannot parse", "message": "..."}` или `{"topic": "Call"}` без `scheduled_at`, вызывающий код получит hash с отсутствующими ключами. `TelegramCommandHandler` должен будет сам проверять — без документации о том, что такое возможно.

**Рекомендация:** Добавить минимальную проверку:
```ruby
result = JSON.parse(content)
unless result.key?("topic") && result.key?("scheduled_at")
  raise Error, "OpenAI response missing required fields: #{result.inspect}"
end
result
```

**Когда фиксить:** S02 (до T015, вместе с Issue #1).

**✅ FIXED 2026-03-04:** Добавлена валидация `result.key?("topic") && result.key?("scheduled_at")` с raise Error. Тесты: 25 runs, 0 failures.

---

#### T014-Issue #4: `OpenAI::Client.new` создаётся при каждом вызове `parse()`

**Файл:** `app/services/parse_schedule_service.rb:35-39`

```ruby
client = OpenAI::Client.new(
  access_token: ENV.fetch("OPENAI_API_KEY"),
  request_timeout: 5
)
```

Создаётся новый клиент (новый объект Faraday) при каждом вызове. При нескольких параллельных /schedule запросах — N отдельных TCP handshakes вместо connection reuse. Для текущей нагрузки (MVP) незначительно, но паттерн неправильный.

**Рекомендация:** Мемоизировать через thread-local или инжектировать клиент (удобнее для тестирования):
```ruby
def initialize(client: nil)
  @client = client || OpenAI::Client.new(access_token: ENV.fetch("OPENAI_API_KEY"), request_timeout: 5)
end
```

**Когда фиксить:** S02 / при росте нагрузки.

---

#### T014-Issue #5: `CGI.escape` кодирует пробелы как `+` вместо `%20`

**Файл:** `app/services/calendar_link_service.rb:25`

```ruby
query = params.map { |k, v| "#{CGI.escape(k)}=#{CGI.escape(v)}" }.join("&")
```

`CGI.escape("Design Review")` → `"Design+Review"`. Для `application/x-www-form-urlencoded` это правильно, но для URL query string (где Google Calendar ожидает percent-encoding) `+` — это литеральный знак плюс, а не пробел. Большинство браузеров и парсеров Google обрабатывают `+` как пробел в query string, но это технически некорректно и может давать `"Design+Review"` в заголовке события.

**Воспроизводится с:** `topic: "Design Review"` → название события в Google Calendar может отображаться как `"Design+Review"`.

**Рекомендация:**
```ruby
CGI.escape(v).gsub("+", "%20")
```

**Когда фиксить:** До релиза (пользователи увидят + в названиях событий).

**✅ FIXED 2026-03-04:** `.gsub('+', '%20')` добавлен к `CGI.escape` в `calendar_link_service.rb:25`. Тесты: 25 runs, 0 failures.

---

### 🟢 LOW

#### T014-Issue #6: Пустой `details=` параметр при отсутствии `join_url`

**Файл:** `app/services/calendar_link_service.rb:22-23`

```ruby
[ "details", join_url ? "Join the call: #{join_url}" : "" ]
```

Когда `join_url` не передан, в URL добавляется `&details=` с пустой строкой. Google Calendar игнорирует пустой `details`, функционально не влияет, но URL засоряется лишним параметром.

**Рекомендация:** Добавлять `details` только если непустой:
```ruby
params = [["action", "TEMPLATE"], ["text", topic], ["dates", "..."]]
params << ["details", "Join the call: #{join_url}"] if join_url
```

**Когда фиксить:** Никогда (не влияет на функциональность).

---

### 🟡 MEDIUM (Ревью #2)

#### T014-Issue #7: `NoMethodError` при нестандартном JSON-ответе от GPT

**Файл:** `app/services/parse_schedule_service.rb:51-53`

```ruby
result = JSON.parse(content)
unless result.key?("topic") && result.key?("scheduled_at")
  raise Error, "OpenAI response missing required fields: #{result.inspect}"
end
```

Фикс Issue #3 добавил проверку `result.key?`, но не учёл случай, когда `JSON.parse(content)` возвращает не Hash. Если GPT вернёт валидный JSON, но не объект (`null`, `[]`, `42`):

```ruby
result = JSON.parse("null")  # → nil
nil.key?("topic")            # → NoMethodError: undefined method 'key?' for nil
```

`NoMethodError` **не включён** в `rescue Faraday::Error, JSON::ParserError, TypeError` → вылетает наружу как сырой `NoMethodError` вместо обещанного `ParseScheduleService::Error`. Контракт сервиса нарушается.

**Снижает риск:** `response_format: { type: "json_object" }` вынуждает GPT возвращать JSON-объект. Но API не гарантирует это при отказе модели отвечать (content policy), а сервис не тестирует этот edge case.

**Фикс:**
```ruby
result = JSON.parse(content)
raise Error, "OpenAI response is not a JSON object: #{result.inspect}" unless result.is_a?(Hash)
unless result.key?("topic") && result.key?("scheduled_at")
  raise Error, "OpenAI response missing required fields: #{result.inspect}"
end
```

Или добавить `NoMethodError` в список rescue.

**Когда фиксить:** S02 (до T015).

---

### 🟢 LOW (Ревью #2)

#### T014-Issue #8: `response.inspect` в сообщении ошибки может раздуть логи

**Файл:** `app/services/parse_schedule_service.rb:50`

```ruby
raise Error, "OpenAI error: #{response.dig("error", "message") || response.inspect}"
```

Если `response.dig("error", "message")` возвращает nil (нестандартный формат ответа), весь response попадает в строку через `.inspect`. Объект Faraday-ответа может содержать заголовки, тело ответа, метаданные — потенциально сотни строк в одном log entry. Не security-дыра, но может замусорить логи при ошибках 429/500.

**Рекомендация:** Ограничить инспект: `response.inspect.truncate(300)` или логировать только нужные поля.

---

#### T014-Issue #9: Нет теста на edge case «JSON-ответ не является Hash»

**Файл:** `test/services/parse_schedule_service_test.rb`

Issue #7 описывает `NoMethodError` при `JSON.parse` → не-Hash. Тест на этот сценарий отсутствует. Существующий тест `"raises Error on invalid JSON response"` проверяет только невалидный JSON (`"not valid json {{"`) — т.е. `JSON::ParserError`. Он не покрывает `JSON.parse("null")` → nil.

**Рекомендация:** Добавить тест:
```ruby
test "raises Error when OpenAI returns valid JSON but not a Hash" do
  mock_response = { "choices" => [{ "message" => { "content" => "null" } }] }
  stub_openai_client(mock_response) do
    assert_raises(ParseScheduleService::Error) { @service.parse("test") }
  end
end
```
