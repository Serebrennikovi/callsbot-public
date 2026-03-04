# Задача: SendReminderJob

**ID:** CLB-T017
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011, CLB-T013 (мягко: CLB-T016 — для end-to-end тестирования нужны scheduled calls, созданные через /schedule flow)

---

## Описание

Реализовать `SendReminderJob` — Sidekiq job для отправки напоминаний за 10 минут до запланированного звонка. Настроить sidekiq-cron для запуска каждую минуту. Защита от race condition через `FOR UPDATE SKIP LOCKED`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/jobs/send_reminder_job.rb` | Создать |
| `config/initializers/sidekiq_cron.rb` | Создать / Изменить — добавить cron schedule |
| `test/jobs/send_reminder_job_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] Job выполняется каждую минуту (sidekiq-cron)
- [ ] Находит ScheduledCall: `reminder_sent: false` и `scheduled_at` в интервале `[Time.current, 10.minutes.from_now]`, только для комнат с `rooms.status = "active"` (joins(:room).where(rooms: { status: "active" })). Не отправлять напоминание для уже завершённых комнат
- [ ] Атомарная блокировка: `FOR UPDATE SKIP LOCKED` → `pluck(:id)` (lock + includes несовместимы — отдельные шаги)
- [ ] Загрузка записей по IDs с `includes(:room, :user)` — отдельным запросом после pluck
- [ ] Для каждого ID: отправляет напоминание через TelegramBotService
- [ ] `reminder_sent = true` выставляется только после успешной отправки TG-сообщения (не до). При ошибке Telegram API — запись остаётся `reminder_sent: false`, будет повторно обработана на следующем цикле
- [ ] Сообщение: "⏰ Reminder: {topic} starts in 10 minutes!"
- [ ] Inline-кнопки: Join Room (Host, с ?hs=), Google Calendar, 🤖 Disable/Enable AI (актуальное состояние)
- [ ] Race condition: два воркера одновременно → второй не отправляет дубликат
- [ ] Тесты: напоминание отправлено, дубликат не отправлен, scheduled_at в прошлом — пропущен, комната со статусом "ended" — напоминание не отправлено

---

## Заметки

- Room DB record уже создан при /schedule confirmation — job только отправляет напоминание
- LiveKit room создаётся лениво при первом join, не в этом job
- `includes(:room, :user)` для N+1 prevention — вызывается **после** `pluck(:id)`, не вместе с `lock`
- Sidekiq server config (`config/initializers/sidekiq.rb`) должен быть настроен в S01/T001 или T008. Если нет — настроить здесь

---

## Code Review — 2026-03-04

Ревьюер: Claude (chat, отдельный контекст)
Файлы: `app/jobs/send_reminder_job.rb`, `test/jobs/send_reminder_job_test.rb`, `config/initializers/sidekiq.rb`

---

### 🔴 HIGH (2)

#### H1: FOR UPDATE SKIP LOCKED фактически не защищает от race condition
**Файл:** `app/jobs/send_reminder_job.rb:19-33`

Шаг 1 (lock + pluck) и шаг 2 (includes) + шаг 3 (update_column) выполняются в **разных транзакциях**. `FOR UPDATE` удерживает блокировку только до конца своей транзакции — то есть до конца вызова `pluck`. К моменту выполнения `update_column` строки уже разблокированы.

Сценарий дублирования:
1. Воркер A: pluck → получает IDs [1,2,3], блокировка снята
2. Воркер B: pluck → тоже получает IDs [1,2,3] (блокировки нет)
3. Оба отправляют напоминания для одних и тех же записей

Реально срабатывает при: Sidekiq с несколькими воркерами + предыдущая минутная задача ещё не завершилась (медленный Telegram API).

**Фикс:** обернуть perform в `ScheduledCall.transaction do ... end` — тогда FOR UPDATE держит блокировку через весь цикл до commit.

#### H2: Дублирование напоминания при ошибке update_column
**Файл:** `app/jobs/send_reminder_job.rb:47-53`

Если `send_message` выполнен успешно, но `sc.update_column(:reminder_sent, true)` бросает исключение (например, потеря DB-соединения) — rescue логирует ошибку, `reminder_sent` остаётся false. На следующем цикле (через минуту) напоминание отправляется повторно.

Вероятность невысокая, но DB-ошибка после успешного TG-запроса — реальный сценарий.

---

### 🟡 MEDIUM (3)

#### M1: HTML-инъекция в тексте напоминания
**Файл:** `app/jobs/send_reminder_job.rb:40`

```ruby
text = "⏰ Reminder: #{sc.topic} starts in 10 minutes!"
```

`send_message` использует `parse_mode: "HTML"` по умолчанию. Если topic содержит `<`, `>`, `&` (например, "Meeting <urgent> & planning") — Telegram API вернёт ошибку, напоминание не отправится, rescue залогирует как "Failed". rescue скроет проблему, пользователь никогда не получит напоминание.

**Эта же ошибка была явно исправлена в T016** (HANDOFF: "HTML escape" в /schedule flow). В T017 не исправлена.

**Фикс:** `CGI.escapeHTML(sc.topic)`

#### M2: Шаг 2 не перепроверяет reminder_sent: false
**Файл:** `app/jobs/send_reminder_job.rb:30`

```ruby
scheduled_calls = ScheduledCall.includes(:room, :user).where(id: ids)
```

Запрос по IDs не фильтрует по `reminder_sent: false`. Если другой воркер успел обработать запись между шагом 1 и шагом 2 (связано с H1), запись будет загружена и обработана ещё раз. Даже при фиксе H1 (обёртка в transaction) этот запрос стоит добавить как дополнительную защиту.

**Фикс:** добавить `.where(reminder_sent: false)` в шаг 2.

#### M3: update_column пропускает updated_at
**Файл:** `app/jobs/send_reminder_job.rb:50`

`update_column` bypass'ит ActiveRecord callbacks и **не обновляет `updated_at`**. Отладка: невозможно определить по DB, когда именно было отправлено напоминание. Спека использует `sc.update!(reminder_sent: true)` — здесь отклонение.

---

### 🟢 LOW (3)

#### L1: Комментарий в sidekiq.rb противоречит коду
**Файл:** `config/initializers/sidekiq.rb:5-8`

```ruby
# In production, REDIS_URL is required (no fallback to prevent silent failures)
redis_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")  # fallback ЕСТЬ
```

В проде при отсутствии REDIS_URL молча подключится к localhost:6379 — ошибки не будет, данные пойдут не туда. Комментарий вводит в заблуждение.

#### L2: Тест не верифицирует аргументы build_room_buttons
**Файл:** `test/jobs/send_reminder_job_test.rb:16`

```ruby
@mock_bot.define_singleton_method(:build_room_buttons) { |_room, **_opts| :stub_markup }
```

Тест не проверяет, что job передаёт корректные `scheduled_at`, `host_secret`. Баг в аргументах (например, пропущен `scheduled_at` → нет кнопки Calendar) пройдёт тесты незамеченным.

#### L3: Отсутствует тест на topic с HTML-символами
Нет теста для случая когда topic содержит `<`, `>`, `&`. Связан с M1 — именно в тестах это должно было быть поймано.

---

## Фиксы по результатам ревью — 2026-03-04

Исправлены все HIGH и ключевые MEDIUM баги из ревью выше.

### H1: FOR UPDATE SKIP LOCKED — обёртка в транзакцию ✅

**Файл:** `app/jobs/send_reminder_job.rb`

Весь `perform` обёрнут в `ScheduledCall.transaction do`. Теперь `FOR UPDATE SKIP LOCKED` удерживает блокировку строк до commit всей транзакции, а не только до конца `pluck`. Два воркера гарантированно получают непересекающиеся наборы строк.

### H2: Разделён rescue — DB-ошибки больше не проглатываются ✅

**Файл:** `app/jobs/send_reminder_job.rb`

`send_reminder` реструктурирован: `rescue` обёрнут только вокруг `bot.send_message`. Если `send_message` падает — ошибка логируется, метод завершается через `return` (reminder_sent остаётся false). Если `update!` падает — исключение поднимается вверх, откатывает транзакцию, Sidekiq retry запустит job заново. Тихого дублирования при DB-ошибке больше нет.

### M1: HTML escape в topic ✅

**Файл:** `app/jobs/send_reminder_job.rb:52`

```ruby
text = "⏰ Reminder: #{CGI.escapeHTML(sc.topic)} starts in 10 minutes!"
```

Добавлен `require "cgi"`. Topic с символами `<`, `>`, `&` теперь безопасно экранируется перед отправкой через Telegram HTML parse mode.

### M2: Step 2 перепроверяет reminder_sent: false ✅

**Файл:** `app/jobs/send_reminder_job.rb:34`

```ruby
ScheduledCall.includes(:room, :user).where(id: ids, reminder_sent: false)
```

Дополнительная защита на случай гонки между шагом 1 и шагом 2.

### M3: update_column → update! ✅

**Файл:** `app/jobs/send_reminder_job.rb:61`

`update_column` заменён на `update!`. Теперь `updated_at` обновляется (видно когда было отправлено напоминание), и DB-ошибки поднимаются наверх (требуется для H2).

### Тесты: +2 новых теста ✅

**Файл:** `test/jobs/send_reminder_job_test.rb`

- `escapes HTML characters in topic to prevent Telegram parse error` — покрывает M1/L3
- `passes correct host_secret and scheduled_at to build_room_buttons` — покрывает L2

**Итог:** 9 тестов, 32 assertions, 0 failures, 0 errors ✅

---

### Итог по AC

| AC | Статус |
|----|--------|
| Job каждую минуту (sidekiq-cron) | ✅ |
| Фильтр по reminder_sent, scheduled_at, rooms.status | ✅ |
| FOR UPDATE SKIP LOCKED | ✅ Исправлено (H1) — транзакция удерживает блокировку |
| includes отдельным запросом | ✅ |
| Отправка через TelegramBotService | ✅ |
| reminder_sent только после успешной отправки | ✅ Исправлено (H2) — DB-ошибки больше не проглатываются |
| Текст напоминания | ✅ Исправлено (M1) — CGI.escapeHTML |
| Inline-кнопки | ✅ |
| Race condition: нет дубликата | ✅ Исправлено (H1) |
| Тесты (9 штук) | ✅ Исправлено (L2, L3) — +2 теста |

---

## Code Review — 2026-03-04 (повторное, post-fix)

Ревьюер: Claude (chat, отдельный контекст)
Файлы: `app/jobs/send_reminder_job.rb`, `test/jobs/send_reminder_job_test.rb`, `config/initializers/sidekiq.rb`, `app/services/telegram_bot_service.rb`, `db/schema.rb`

> Предыдущие H1, H2, M1, M2, M3 закрыты. Новые находки в post-fix коде.

---

### 🔴 HIGH (1) — закрыто

#### H1: Batch rollback на DB-ошибке → дублирование всего пакета ✅ FIXED
**Файл:** `app/jobs/send_reminder_job.rb:20-41`

Транзакция, добавленная для защиты от race condition, оборачивает **весь батч**. Если `sc.update!` падает для sc3 (потеря DB-соединения, дедлок), транзакция откатывается — включая уже успешно выставленные `reminder_sent = true` для sc1 и sc2. При Sidekiq retry sc1, sc2 и sc3 все находятся в `reminder_sent = false` → все получают повторные напоминания.

Предыдущий H2-фикс описан как "DB-ошибки поднимаются наверх, откатывают транзакцию, Sidekiq retry" — это корректно для одиночной записи, но в батче rollback scope охватывает все N записей.

**Сценарий:** 5 звонков в окне → 4 напоминания успешно отправлены + `reminder_sent=true` → 5-й `update!` падает (таймаут) → rollback → все 5 `reminder_sent` = false → retry → 4 пользователя получают дубликат.

**Фикс:** пометить `reminder_sent = true` внутри отдельной транзакции на запись, а не на весь батч. Или: использовать `update_all` с условием вместо `update!`, вынести lock-транзакцию отдельно от update-шага.

---

### 🟡 MEDIUM (2)

#### M1: DB connection удерживается во время HTTP-вызовов к Telegram
**Файл:** `app/jobs/send_reminder_job.rb:21, 57`

`ScheduledCall.transaction` держит DB connection checkout'нутым на всё время блока — включая N последовательных вызовов `bot.send_message` (HTTP к Telegram API). При N=5 записях и Telegram latency 1-2с/запрос транзакция держит соединение 5-10 секунд. При Sidekiq concurrency > DB pool size это приводит к `ActiveRecord::ConnectionTimeoutError` на других воркерах (RoomCleanupJob, обработка webhook'ов).

**Фикс:** разделить lock-фазу и send-фазу: выполнить lock+pluck в одной короткой транзакции, сохранить IDs, закрыть соединение, затем отправить сообщения, затем открыть новые транзакции для обновления каждой записи.

#### M2: FOR UPDATE SKIP LOCKED с JOIN блокирует строки rooms
**Файл:** `app/jobs/send_reminder_job.rb:25-31`

`FOR UPDATE SKIP LOCKED` в PostgreSQL при JOIN блокирует строки **во всех** джойнтых таблицах. RoomCleanupJob выполняет `update_all` на таблице rooms (приобретая row lock). Если оба job'а запустятся одновременно и перекроются по одной комнате — SendReminderJob получит SKIP LOCKED на строке room → **тихо пропустит напоминание** (без retry, без лога уровня ERROR).

RoomCleanupJob запускается каждые 5 минут, SendReminderJob — каждую минуту. Пересечение возможно.

**Фикс:** убрать `joins(:room)` из lock-запроса. Вместо этого после pluck IDs загрузить записи с includes и отфильтровать по `sc.room.status == "active"` в Ruby.

---

### 🟢 LOW (3)

#### L1: Комментарий в sidekiq.rb всё ещё противоречит коду (перенесён из прошлого ревью)
**Файл:** `config/initializers/sidekiq.rb:5`

```ruby
# In production, REDIS_URL is required (no fallback to prevent silent failures)
redis_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")  # fallback ЕСТЬ
```

Комментарий обновлён частично, но первая строка ("no fallback to prevent silent failures") по-прежнему вводит в заблуждение: fallback существует и в продакшн-среде.

#### L2: Нет индекса на rooms.status
**Файл:** `db/schema.rb`

Запрос job'а делает JOIN с `WHERE rooms.status = 'active'`. Индекса на `rooms.status` нет. При росте таблицы rooms — full scan на каждом запуске job'а (раз в минуту). Сейчас не критично по масштабу, но стоит добавить индекс превентивно.

#### L3: build_room_buttons использует room.topic вместо sc.topic
**Файл:** `app/services/telegram_bot_service.rb:83`

```ruby
topic: room.topic.presence || "Video Call"
```

В Google Calendar deeplink используется `room.topic`, а не `sc.topic`. `Room.topic` nullable (нет `null: false` в схеме). Если room.topic nil — ссылка в календаре показывает "Video Call" вместо реального топика звонка. `build_room_buttons` не принимает параметр `topic` для override. Не баг T017, но T017 первый кто использует это в reminder-контексте.

---

### Сравнение с предыдущим ревью

| | Предыдущее ревью | Текущее ревью (post-fix) | Статус |
|---|---|---|---|
| HIGH | 2 (оба закрыты) | 1 новый | ✅ закрыт (SAVEPOINT фикс) |
| MEDIUM | 3 (все закрыты) | 2 новых | открыты |
| LOW | 3 (2 закрыты, L1 не исправлен) | 3 (L1 + 2 новых) | открыты |

**Вывод:** стало лучше по конкретным ошибкам (все H/M прошлого ревью закрыты), но H1-фикс (обёртка в транзакцию) ввёл новую HIGH-проблему batch-rollback. Это типичная ситуация: транзакция, добавленная для защиты от race condition, расширила scope rollback с одной записи на весь батч. HIGH закрыт SAVEPOINT-фиксом.

---

## Фикс H1 (повторное ревью) — 2026-03-04

### H1: SAVEPOINT per record — batch rollback устранён ✅

**Файл:** `app/jobs/send_reminder_job.rb`

Каждый вызов `send_reminder(bot, sc)` обёрнут в `ScheduledCall.transaction(requires_new: true)` — PostgreSQL SAVEPOINT. Если `update!` падает для sc_N, откатывается только этот SAVEPOINT; внешняя транзакция продолжается, sc1..sc_(N-1) сохраняют `reminder_sent = true`. DB-ошибка для одной записи логируется на уровне ERROR и не прерывает обработку остальных.

**Тест:** `DB error on one record does not roll back reminder_sent for already-processed records` — патчит `ScheduledCall#update!` на уровне класса (raise только для sc2.id), проверяет что sc1.reminder_sent остаётся true после прогона job'а. 10 тестов, 39 assertions, 0 failures ✅

---

## Code Review — 2026-03-04 (третье, придирчивое)

Ревьюер: Claude (chat, отдельный контекст)
Файлы: `app/jobs/send_reminder_job.rb`, `test/jobs/send_reminder_job_test.rb`, `config/initializers/sidekiq.rb`, `app/services/telegram_bot_service.rb`, `db/schema.rb`, `app/jobs/room_cleanup_job.rb`

> Все предыдущие HIGH закрыты. Проверяю текущее состояние кода на предмет оставшихся и новых проблем.

---

### 🔴 HIGH (0)

Нет новых HIGH. Все ранее найденные HIGH (H1×2 из ревью 1, H1 из ревью 2) закрыты.

---

### 🟡 MEDIUM (2) — перенесены из ревью 2, не исправлены

#### M1: Outer transaction держит DB connection во время Telegram HTTP-вызовов
**Файл:** `app/jobs/send_reminder_job.rb:21-51`

`ScheduledCall.transaction` держит DB connection checkout'нутым на всё время внешнего блока — включая N последовательных вызовов `bot.send_message` (HTTP к Telegram). Sidekiq concurrency по умолчанию 10, Rails DB pool — 5. Если несколько воркеров одновременно обрабатывают slow-path операции (напоминания + webhook'и), `ActiveRecord::ConnectionTimeoutError` на других job'ах.

Практически: SendReminderJob запускается раз в минуту, обычно один экземпляр активен — риск невысокий, но архитектурно неправильно.

**Фикс:** вынести lock-фазу в отдельную короткую транзакцию, сохранить IDs, закрыть соединение, затем отправить TG-сообщения вне транзакции, потом открыть новые per-record транзакции для update!.

#### M2: FOR UPDATE SKIP LOCKED с rooms JOIN тихо пропускает напоминания
**Файл:** `app/jobs/send_reminder_job.rb:25-31`

PostgreSQL `FOR UPDATE SKIP LOCKED` без `OF table` блокирует строки во **всех** join-таблицах. RoomCleanupJob вызывает `room.end!` (UPDATE на rooms) — в этот момент строка комнаты заблокирована. Если SendReminderJob запускается одновременно, `SKIP LOCKED` пропустит scheduled_call для этой комнаты — **напоминание не отправится, ошибки в логах нет**.

Из RoomCleanupJob видно, что `find_each` + `room.end!` не оборачивает всё в транзакцию — каждый `end!` это отдельный UPDATE с микро-окном блокировки (~1-5ms). Реальная вероятность невысокая, но последствие (потерянное напоминание) хуже дубликата.

**Фикс:** заменить `joins(:room).where(rooms: { status: "active" })` на `joins(:room)` с фильтрацией по `rooms.status` без `FOR UPDATE OF rooms` — т.е. добавить `lock("FOR UPDATE OF scheduled_calls SKIP LOCKED")`, чтобы блокировать только строки scheduled_calls.

---

### 🟢 LOW (5) — 3 перенесены из ревью 2, 2 новые

#### L1: Комментарий в sidekiq.rb противоречит коду (из ревью 2)
**Файл:** `config/initializers/sidekiq.rb:5`

```ruby
# In production, REDIS_URL is required (no fallback to prevent silent failures)
redis_url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0")  # fallback ЕСТЬ
```

Комментарий не исправлен. В проде при отсутствии REDIS_URL молча подключится к localhost.

#### L2: Нет индекса на rooms.status (из ревью 2)
**Файл:** `db/schema.rb`

JOIN-запрос с `WHERE rooms.status = 'active'` выполняется раз в минуту без индекса — full scan на rooms при каждом запуске. Пока таблица мала, но стоит добавить превентивно: `add_index :rooms, :status`.

#### L3: build_room_buttons использует room.topic вместо sc.topic для Calendar (из ревью 2)
**Файл:** `app/services/telegram_bot_service.rb:83`

```ruby
topic: room.topic.presence || "Video Call"
```

`rooms.topic` — nullable (схема: `t.string "topic"` без `null: false`). `scheduled_calls.topic` — `null: false`. Пользователь видит "Video Call" в Google Calendar вместо реального топика звонка, если room.topic nil. `build_room_buttons` не принимает параметр `topic` для override.

#### L4: reminder_sent не имеет null: false в схеме (НОВОЕ)
**Файл:** `db/schema.rb:38`

```ruby
t.boolean "reminder_sent", default: false
```

Нет `null: false`. Прямая SQL-вставка без reminder_sent создаст NULL-запись. `WHERE reminder_sent = false` в PostgreSQL не матчит NULL → такая запись никогда не будет обработана и не получит напоминание. Низкая вероятность, но схема неполная.

**Фикс:** добавить `null: false` в миграцию: `change_column_null :scheduled_calls, :reminder_sent, false`.

#### L5: Тест патчит ScheduledCall#update! на уровне класса — хрупко (НОВОЕ)
**Файл:** `test/jobs/send_reminder_job_test.rb:201-213`

```ruby
ScheduledCall.define_method(:update!) do |**attrs| ... end
# ...
ensure
  ScheduledCall.define_method(:update!, original_update)
end
```

Патч на уровне класса через `define_method` виден всем потокам. Если тест прерван до `ensure` (SIGKILL, VM crash), патч не снимается и портит другие тесты в той же сессии. В параллельных тестах риск выше. Более безопасная альтернатива: `sc2.stub(:update!, ...)` через Minitest mock или `any_instance.stubs` (если Mocha).

---

### Сравнение с предыдущими ревью

| | Ревью 1 | Ревью 2 (post-fix) | Ревью 3 (текущее) |
|---|---|---|---|
| HIGH | 2 → **0 после фиксов** | 1 новый → **0 после фикса** | **0** ✅ |
| MEDIUM | 3 → **0 после фиксов** | 2 новых | **2 (те же, не исправлены)** |
| LOW | 3 (1 не исправлен) | 3 (1 старый + 2 новых) | **5 (2 старых + 2 новых перенесённых + 2 новых)** |

**Итог:** относительно предыдущего ревью **лучше** — H1 (batch rollback) закрыт. HIGH нет. Новых HIGH и MEDIUM в текущем коде не обнаружено. Два MEDIUM открыты с ревью 2 и по-прежнему не исправлены. Два новых LOW (schema + test fragility).

Код работоспособен и безопасен. M1/M2 стоит исправить до возможных нагрузок.
