# Задача: DeliverSummaryJob — отправка саммари в Telegram

**ID:** CLB-T024
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T023 (SummariesController), CLB-T013 (TelegramBotService)

---

## Описание

Background job для отправки саммари звонка хосту в Telegram. Находит хоста комнаты через `room.host` (User), отправляет сообщение через `TelegramBotService`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/jobs/deliver_summary_job.rb` | Создать |
| `test/jobs/deliver_summary_job_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `DeliverSummaryJob` наследуется от `ApplicationJob`
- [ ] Принимает `summary_id` как аргумент
- [ ] Находит `CallSummary` → `Room` → `User` (host через `room.host`)
- [ ] Если у хоста есть `telegram_id` → отправить через `TelegramBotService`
- [ ] Формат сообщения:
  ```
  📝 Meeting Summary: {room.topic || "Call"}

  {summary_text}
  ```
- [ ] Если нет хоста или нет `telegram_id` → логировать, пропустить (не raise)
- [ ] Тесты: summary с хостом → TG message mock, без хоста → skip, без telegram_id → skip

---

## Заметки

Зависит от `TelegramBotService` из CLB-T013 (S02). Если S02 ещё не реализован — можно создать stub/mock для тестирования.

---

## Code Review (2026-03-06, manual)

Предыдущих ревью CLB-T024 не было. AC выполнены полностью. Найдены баги за пределами AC.

### HIGH

**1. HTML parse_mode ломает сообщения с спецсимволами**
- `deliver_summary_job.rb:27` → `TelegramBotService.new.send_message(chat_id:, text:)`
- `TelegramBotService#send_message` имеет дефолт `parse_mode: "HTML"`
- Job НЕ передаёт `parse_mode:`, поэтому Telegram парсит текст как HTML
- Если `summary_text` содержит `<`, `>`, `&` (например `<action items>`, `Tom & Jerry`) → Telegram API вернёт ошибку "Can't parse entities" → job упадёт
- **Fix:** передать `parse_mode: nil` для plain text, либо HTML-экранировать контент

**2. Нет обработки ошибок Telegram API**
- `deliver_summary_job.rb:27` — `send_message` может выбросить исключение (сеть, бот заблокирован юзером, невалидный chat_id, 5xx Telegram)
- `ApplicationJob` не имеет `retry_on` / `discard_on` (обе строки закомментированы в `application_job.rb`)
- Перманентные ошибки (бот заблокирован, чат не существует) будут бесконечно ретраиться Sidekiq
- Нет логирования причины ошибки при крэше
- **Fix:** добавить `retry_on` с ограничением попыток и `discard_on` для перманентных ошибок, или `rescue` с логированием

### MEDIUM

**3. Нет идемпотентности в самом job**
- `deliver_summary_job.rb:27` — если job ретраится (transient error, worker crash после `send_message` но до ACK), сообщение отправится повторно
- Controller защищает от повторного enqueue (`previously_new_record?`), но не от повторного выполнения
- **Fix:** трекать статус доставки в `CallSummary` (флаг `delivered_at`) или проверять перед отправкой

**4. Нет теста на несуществующий summary**
- Job обрабатывает `summary = nil` (строки 8-11), но тест на `perform_now(999999)` отсутствует
- Непокрытый код в тестах
- **Fix:** добавить тест `test "skips when summary not found"`

### LOW

**5. Тест "no telegram_id" тестирует невозможный сценарий**
- `test/jobs/deliver_summary_job_test.rb:60-88` — создаёт Struct с `telegram_id: nil`
- Но `User` модель имеет `validates :telegram_id, presence: true` → валидный User всегда имеет telegram_id
- Тест обходит валидацию через Struct и тестирует путь, недостижимый в продакшене
- Защитный код в job не вреден, но тест вводит в заблуждение

**6. Нет теста на topic=nil fallback**
- `deliver_summary_job.rb:26` — `room.topic || "Call"`, но ни один тест не проверяет что при `topic = nil` отправляется "Call"
- **Fix:** добавить тест или кейс в happy path

**7. Хрупкая привязка теста к деталям реализации**
- `test/jobs/deliver_summary_job_test.rb:79` — `CallSummary.stub(:includes, fake_scope)` привязывает тест к факту использования `.includes`
- Если eager loading заменят на `.joins`/`.preload` — тест сломается по неправильной причине
- **Fix:** использовать реальные записи в БД (как в тестах 1-2) вместо stub

**Статус предыдущего ревью:** ✅ Все 7 багов исправлены в текущем коде.

---

## Code Review #2 (2026-03-06, manual, post-fix)

Ревью текущего кода после исправления всех 7 багов из предыдущего ревью.
Новых HIGH нет. Найдены 2 MEDIUM и 2 LOW.

### MEDIUM

**1. Blanket rescue глотает transient-ошибки — саммари теряется навсегда**
- `deliver_summary_job.rb:33-38` — `rescue => e` ловит ВСЕ ошибки (и transient, и permanent) и делает `return`
- Если Telegram вернул 5xx или произошёл сетевой таймаут — job залогирует ошибку и тихо умрёт
- Саммари не будет доставлено, повторной попытки не будет. Потеря данных на recoverable error
- Предыдущее ревью рекомендовало `retry_on` с ограничением + `discard_on` для permanent. Выбран более простой вариант (rescue + return), который жертвует надёжностью
- **Fix:** `retry_on Faraday::ConnectionFailed, Faraday::TimeoutError, wait: 30.seconds, attempts: 3` + оставить blanket rescue как fallback для неизвестных ошибок

**2. `update!` вне rescue — дубликат сообщения при DB failure**
- `deliver_summary_job.rb:40` — `summary.update!(delivered_at: Time.current)` расположен ПОСЛЕ `begin/rescue/end`
- Сценарий: `send_message` успешно → сообщение ушло в Telegram → `update!` падает (DB down) → exception не перехватывается → Sidekiq retry → `delivered_at` всё ещё `nil` → сообщение отправится повторно
- Idempotency guard (`delivered_at` check, строка 13) не защищает, т.к. `delivered_at` не был установлен
- **Fix:** переместить `update!` внутрь `begin` блока с отдельным `rescue ActiveRecord::ActiveRecordError` (лог + НЕ retry, т.к. сообщение уже ушло)

### LOW

**3. Мёртвый код в тесте — двойной define_singleton_method**
- `test/jobs/deliver_summary_job_test.rb:23` → `@mock_bot.define_singleton_method(:send_message) { |**kw| @sent_messages << kw }`
- `test/jobs/deliver_summary_job_test.rb:26` → переопределяет тот же метод с captured local var `sent`
- Первое определение (строка 23) — мёртвый код, немедленно перезаписывается
- **Fix:** удалить строки 22-23

**4. `parse_mode: nil` включается в params hash — inconsistency**
- `telegram_bot_service.rb:12` — `params = { ..., parse_mode: parse_mode }` включает `parse_mode: nil` в hash
- `reply_markup` добавляется условно (`if reply_markup`, строка 13), а `parse_mode` — безусловно
- Gem скорее всего стрипает nil, но поведение зависит от имплементации. Inconsistent стиль
- Не баг job'а, а issue в TelegramBotService
- **Fix:** `params[:parse_mode] = parse_mode if parse_mode` (аналогично `reply_markup`)

---

### Сравнение с ревью #1

| Метрика | Ревью #1 | Ревью #2 |
|---------|----------|----------|
| HIGH | 2 | 0 |
| MEDIUM | 2 | 2 |
| LOW | 3 | 2 |
| Всего | 7 | 4 |

**Вердикт: стало ЛУЧШЕ.** Все HIGH устранены. MEDIUM #1 — побочный эффект фикса бывшего HIGH #2 (вместо бесконечных ретраев теперь 0 ретраев, нужен баланс). MEDIUM #2 — edge case, проявится только при DB failure между send и update.
