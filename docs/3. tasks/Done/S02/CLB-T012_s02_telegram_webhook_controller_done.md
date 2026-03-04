# Задача: Telegram Webhook Controller

**ID:** CLB-T012
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011

---

## Описание

Реализовать `TelegramWebhooksController` — приём Telegram webhook, аутентификация по `X-Telegram-Bot-Api-Secret-Token`, idempotency по `update_id` в Redis, роутинг в `TelegramCommandHandler`. Добавить маршрут и rake-задачу для регистрации webhook.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/telegram_webhooks_controller.rb` | Создать |
| `config/routes.rb` | Изменить — добавить `post "/telegram/webhook"` |
| `lib/tasks/telegram.rake` | Создать — rake task `telegram:set_webhook` |
| `Gemfile` | Изменить — добавить `telegram-bot-ruby ~> 2.5` |
| `.env.example` | Изменить — добавить TELEGRAM_BOT_TOKEN, TELEGRAM_WEBHOOK_SECRET, APP_BASE_URL |
| `test/controllers/telegram_webhooks_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `POST /telegram/webhook` принимает Telegram Update
- [ ] Проверка `X-Telegram-Bot-Api-Secret-Token` → 401 при несовпадении
- [ ] Idempotency: `SETNX tg_update:{update_id} 1 EX 60` в Redis. Повторный update → 200 OK, skip
- [ ] message → передаётся в `TelegramCommandHandler#handle`
- [ ] callback_query → передаётся в `TelegramCommandHandler#handle_callback`
- [ ] Всегда возвращает 200 OK (даже при ошибках обработки)
- [ ] `protect_from_forgery with: :null_session` (нет CSRF для webhook)
- [ ] Rake task `telegram:set_webhook` регистрирует webhook URL с secret_token
- [ ] Создать stub `TelegramCommandHandler` с no-op `handle` и `handle_callback` (реализация — в T015), чтобы контроллер компилировался и тесты роутинга проходили
- [ ] Тесты: валидный/невалидный secret, повторный update_id

---

## Заметки

- Контроллер тонкий — вся бизнес-логика в `TelegramCommandHandler`
- Telegram ретраит при non-200, поэтому всегда отвечаем 200
- TelegramCommandHandler полностью реализуется в T015 — здесь только stub

---

## Code Review

**Дата:** 2026-03-04
**Reviewer:** Claude Sonnet 4.6 (chat review)
**Scope:** все файлы задачи (controller, handler stub, rake task, tests, routes, Gemfile, .env.example)
**Предыдущие ревью этой фичи:** нет (CLB-T012 — первая S02-задача с кодом)

### Общая оценка

Контроллер **написан правильно**: аутентификация корректна (secure_compare, timing-safe), idempotency-логика верна (SET NX EX — атомарна), error handling соответствует AC (всегда 200). `allow_browser versions: :all` — необходим (ApplicationController имеет `:modern`, Telegram-серверы не прошли бы проверку). `return` после первого `head :unauthorized` нужен (чтобы не дойти до `secure_compare(nil, ...)`), во втором `unless`-блоке `return` не нужен (конец метода, Rails сам прерывает chain).

Проблемы находятся в **rake task** и **тестах**.

---

### 🟠 MEDIUM

#### T012-Issue #1: `REDIS` использует DB 0 — нарушение задокументированного DB separation

**Файл:** `config/initializers/redis.rb:26`, `app/controllers/telegram_webhooks_controller.rb:18`

`redis.rb` документирует: DB 0 = Sidekiq queues, DB 1 = Rack::Attack, DB 2 = Rails.cache. Константа `REDIS` (Wrapper) при этом подключается к DB 0 через тот же `REDIS_URL` без изменения номера БД. Idempotency-ключи `tg_update:*` оседают в DB 0 вместе с очередями Sidekiq.

Ключи Sidekiq (`queue:*`, `stat:*`) и `tg_update:*` не пересекаются по именам, поэтому прямого конфликта нет. Проблема архитектурная: при `FLUSHDB` (Sidekiq flush в тестах/staging), idempotency-ключи тоже сотрутся. При мониторинге DB 0 будет видна "грязь" от Telegram, не относящаяся к Sidekiq.

**Рекомендация:** завести `REDIS_APP = ConnectionPool::Wrapper.new(...) { Redis.new(url: url.sub(%r{(/\d+)?$}, "/3")) }` для общего app-use (Telegram idempotency, future keys), обновить комментарий в redis.rb.

---

#### T012-Issue #2: `telegram.rake` — нет таймаута на `Net::HTTP`

**Файл:** `lib/tasks/telegram.rake:16-17`

```ruby
http = Net::HTTP.new(uri.host, uri.port)
http.use_ssl = true
# ⚠️ open_timeout и read_timeout не заданы
```

По умолчанию `Net::HTTP` использует системный TCP timeout (60–120 сек). Если api.telegram.org недоступен (плановые работы, network issue), rake task **висит молча несколько минут**. В CI-пайплайне или деплой-скриптах это блокирует выполнение.

**Рекомендация:**
```ruby
http.open_timeout = 10
http.read_timeout = 15
```

---

#### T012-Issue #3: Тесты используют `params: hash.to_json` вместо `as: :json`

**Файл:** `test/controllers/telegram_webhooks_controller_test.rb` — все 6 тестов

```ruby
post "/telegram/webhook",
  params: { update_id: 1, message: ... }.to_json,   # ← JSON-строка как тело
  headers: { "Content-Type" => "application/json" }
```

Нестандартный паттерн. Rails-way:
```ruby
post "/telegram/webhook",
  params: { update_id: 1, message: ... },
  as: :json                                          # Rails сам сериализует + ставит Content-Type
```

Текущий вариант работает (Rails парсит body по Content-Type), но при обновлении Rails или рефакторинге тест-хелпера поведение может измениться. Все новые S02-тесты будут копировать этот паттерн.

---

### 🟡 LOW

#### T012-Issue #4: `telegram.rake` — нет проверки формата `TELEGRAM_WEBHOOK_SECRET`

**Файл:** `lib/tasks/telegram.rake:10`

Telegram требует: `secret_token` — 1–256 символов, только `[A-Za-z0-9_-]`. Если `TELEGRAM_WEBHOOK_SECRET` содержит пробелы или unicode, Telegram вернёт `{"ok":false,"description":"Bad Request: secret token is invalid"}`. Rake task правильно вызовет `abort`, но ошибка будет восприниматься как "что-то с Telegram API", а не как "проблема в конфиге".

**Рекомендация:** добавить перед отправкой:
```ruby
abort "TELEGRAM_WEBHOOK_SECRET must match [A-Za-z0-9_-]{1,256}" unless secret.match?(/\A[A-Za-z0-9_\-]{1,256}\z/)
```

---

#### T012-Issue #5: `telegram.rake` — `JSON.parse` без rescue

**Файл:** `lib/tasks/telegram.rake:23`

```ruby
result = JSON.parse(response.body)
```

Если Telegram API вернёт HTML-страницу ошибки (временный сбой, CDN 5xx), `JSON.parse` бросит `JSON::ParserError`. Оператор увидит stacktrace вместо понятного сообщения.

**Рекомендация:**
```ruby
result = JSON.parse(response.body)
rescue JSON::ParserError
  abort "Failed to parse Telegram API response (HTTP #{response.code}): #{response.body[0..200]}"
```

---

#### T012-Issue #6: Нет backtrace в error logging контроллера

**Файл:** `app/controllers/telegram_webhooks_controller.rb:33`

```ruby
Rails.logger.error "TelegramWebhooksController error: #{e.class} - #{e.message}"
```

При неожиданном exception в handler (до T015 — только stub, но после — реальный код) backtrace не логируется. В production диагностика будет существенно затруднена.

**Рекомендация:**
```ruby
Rails.logger.error "TelegramWebhooksController error: #{e.class} - #{e.message}\n#{e.backtrace.first(5).join("\n")}"
```

---

#### T012-Issue #7: Нет теста для отсутствующего `update_id`

**Файл:** `test/controllers/telegram_webhooks_controller_test.rb`

Ветка `if update_id.present?` при `update_id = nil` (payload без update_id) не покрыта тестом. Контроллер в этом случае пропускает idempotency-проверку и сразу вызывает handler — поведение корректно, но не верифицировано.

---

### ✅ Что сделано правильно

1. **Аутентификация:** `secure_compare` — timing-safe, `token.to_s` обрабатывает nil-хедер без падения
2. **Idempotency:** `REDIS.set(..., nx: true, ex: 60)` — атомарна, race condition невозможен
3. **Fail-secure при отсутствии env:** пустой `TELEGRAM_WEBHOOK_SECRET` → 401 (не 200)
4. **Error resilience:** `rescue => e` + всегда `head :ok` — Telegram не будет делать бесконечные retry
5. **allow_browser override:** правильно предотвращает блокировку Telegram-серверов ApplicationController'ом
6. **Stub-handler:** минималистичный, с понятным комментарием о scope
7. **Rake task:** корректно обрабатывает ошибку API (result["ok"] check + abort)

---

### 📊 Summary

| Severity | Кол-во | Блокирует S02? | Action |
|----------|--------|----------------|--------|
| CRITICAL | 0 | — | — |
| HIGH | 0 | — | — |
| MEDIUM | 3 | ❌ Нет | Исправить в текущей или следующей задаче |
| LOW | 4 | ❌ Нет | Исправить до production deploy |

**Сравнение с предыдущими ревью:**

Прямых предыдущих ревью этой фичи нет (T012 — первая S02-задача с реализацией). По сравнению с S01-ревью — код заметно чище, чем T009 (0 CRITICAL vs 6 CRITICAL). Уровень сопоставим с T007/T008 (оба вышли на 0 CRITICAL/HIGH после fix-циклов). Ключевое отличие: здесь нет security-bugs, только операционные (таймауты, лог, тесты). **Хуже относительно прошлых ревью той же фичи сказать невозможно** — их не было. По сравнению с другими S01-компонентами — _не хуже_, стандартный уровень.
