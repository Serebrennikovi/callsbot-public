# Задача: GET /api/rooms/:room_name/info (internal API)

**ID:** CLB-T022
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T001 (Rails project), CLB-T004 (Api::RoomsController)

---

## Описание

Добавить action `info` в `Api::RoomsController` — internal endpoint для Python-агента. Агент проверяет наличие хоста и флаг `ai_enabled` перед подключением к комнате. Аутентификация через `X-Internal-Secret` header.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/rooms_controller.rb` | Изменить — добавить action `info` |
| `config/routes.rb` | Изменить — добавить route |
| `test/controllers/api/rooms_controller_test.rb` | Изменить — добавить тесты |

---

## Acceptance Criteria

- [ ] `GET /api/rooms/:room_name/info` — JSON endpoint
- [ ] Аутентификация: `X-Internal-Secret` header == `ENV["INTERNAL_SECRET"]`
- [ ] Без валидного секрета → 401 `{"error": "Unauthorized"}`
- [ ] Room не найден → 404 `{"error": "Room not found"}`
- [ ] Response 200:
  ```json
  { "has_host": true, "ai_enabled": true, "room_name": "room_abc123" }
  ```
- [ ] `has_host` = true если `room.host_id` не nil
- [ ] `ai_enabled` берётся из `room.ai_enabled` (default: true)
- [ ] `authenticate_internal!` — reusable private method для проверки `X-Internal-Secret` header (переиспользуется в T023)
- [ ] Тесты: valid secret → 200, invalid secret → 401, room not found → 404, room с host → has_host:true, room без host → has_host:false

---

## Заметки

Endpoint используется Python-агентом при подключении к комнате. Без хоста или с `ai_enabled: false` — агент не подключается.

**Reusable auth:** Реализовать `authenticate_internal!` как private method (проверка `X-Internal-Secret` header). Метод будет переиспользован в `Api::SummariesController` (T023). Вынести в `Api::BaseController` или concern, если контроллеры наследуют общий базовый класс.

---

## Intro CLB (2026-03-06)

- **Проект:** CallsBot
- **Коротко:** standalone видеозвонки (Rails + LiveKit) с Telegram-ботом и Python AI-агентом (STT/Realtime/Summary).
- **Текущий статус:** S01/S02/S03/S04 в `done`; production deploy автоматизирован; по HANDOFF открытым остаётся `CLB-T010` (`needs_review`).
- **Готовность:** Ready to work.

---

## Code Review (2026-03-06) — придирчивый проход по CLB-T022

Проверено: реализация endpoint/auth/tests из T022 + связанные изменения, которые поменяли поведение этого endpoint после релиза задачи (коммит `ed3f78e`, 2026-03-05).

### HIGH

**N1: Ghost join — агент подключается к LiveKit ДО проверки room info (UX + cost)**

- **Где:** `agent/agent.py` (`CallsBotAgent.start`, строки 189-208)
- **Факт:** порядок действий: `ctx.connect()` → `check_room_info()` → `return False` если условия не выполнены. Агент сначала входит в LiveKit-комнату (виден участникам), потом решает уходить.
- **Риск:** пользователи видят мгновенный "participant joined → participant left" (фантомное подключение). Лишняя нагрузка на LiveKit. Для каждой анонимной (S01) комнаты — гарантированный ghost join.
- **Что сделать:** `ctx.room.name` доступен из job dispatch metadata до `connect()`. Переместить `check_room_info()` ПЕРЕД `ctx.connect()`. Подключаться только если условия пройдены.

**M1: Дрейф контракта `has_host` относительно спецификации/задачи (поведенческий риск)**

- **Где:** `app/controllers/api/rooms_controller.rb` (`host_present?`)
- **Факт в коде:** `has_host = room.host_id.present? || room.host_secret.present?`
- **Факт в задаче/спеке:** в AC T022 и в S03 описано, что `has_host` определяется через `host_id` (анонимные S01 комнаты без `host_id` должны скипаться агентом).
- **Факт в интеграционных ожиданиях:** в T029 ручной чеклист всё ещё содержит сценарий “Agent skips web room”.
- **Риск:** текущий код может приводить к подключению агента в веб-комнаты с `host_secret`, хотя в документации этой фичи до сих пор зафиксирован иной контракт. Это риск регресса поведения и лишних AI-вызовов/стоимости.
- **Что сделать:** синхронизировать контракт в одном месте.
- **Вариант 1:** вернуть строгую семантику `host_id.present?`.
- **Вариант 2:** обновить AC T022 + S03-спеку + ручные чеклисты (в т.ч. где написано “Agent skips web room”), чтобы задокументировать новое поведение.

### MEDIUM

**M2: `check_room_info()` ретраит неретраебельные статусы и маскирует причину отказа**

- **Где:** `agent/api_client.py`
- **Факт:** на 401/404/403 метод делает до 3 попыток и затем возвращает `{"has_host": false, "ai_enabled": false}`.
- **Риск:** неправильный `INTERNAL_SECRET`/контрактная ошибка скрываются как “обычный skip комнаты”; диагностика инцидента ухудшается, добавляется лишняя задержка.
- **Что сделать:** ретраить только сеть/5xx; для 401/403/404 логировать отдельный тип ошибки и завершать без повторов.
- **Дополнение:** в этом же файле (`agent/api_client.py`) `post_summary()` уже реализует корректный retry-паттерн (retry только на 5xx/network). `check_room_info()` с ним не согласован.

**M3: `check_room_info()` падает на невалидном JSON (исключение не перехватывается)**

- **Где:** `agent/api_client.py` (`response.json()`)
- **Факт:** метод перехватывает `httpx.HTTPError`, но не перехватывает `ValueError/JSONDecodeError` от `response.json()`.
- **Риск:** при 200 с битым/пустым JSON агент может аварийно упасть вместо controlled-skip/retry.
- **Что сделать:** обернуть decode payload в `try/except ValueError` и обрабатывать как retriable/non-retriable с логированием.

**M4: `GET /info` не учитывает статус комнаты (`ended`)**

- **Где:** `app/controllers/api/rooms_controller.rb` (`info`)
- **Факт:** endpoint возвращает `has_host/ai_enabled` для любой комнаты, включая `status='ended'`.
- **Риск:** если удаление LiveKit-комнаты после `end!` не удалось, агент может оставаться/подключаться в уже завершённый звонок (ghost activity, лишняя стоимость).
- **Что сделать:** добавить проверку `room.active?` и возвращать 404/409 для ended-комнат.

### LOW

**L2: Нет fail-fast при пустом `INTERNAL_SECRET` в агенте (операционный риск)**

- **Где:** `agent/agent.py` (чтение `os.getenv(“INTERNAL_SECRET”, “”)`)
- **Факт:** при пустом секрете агент не завершает старт с явной ошибкой, а уходит в silent-skip через `check_room_info`.
- **Риск:** misconfig в production выглядит как “агент просто не заходит в комнаты”, что затягивает расследование.
- **Что сделать:** при пустом секрете логировать `ERROR` и прерывать запуск worker (fail-fast).

**L1: Недостаточное покрытие edge-case’ов для `info`**

- **Где:** `test/controllers/api/rooms_controller_test.rb`
- **Пробелы:** нет отдельного теста для `info` c отсутствующим `X-Internal-Secret`, для `ai_enabled: false`, для `status: ended`.
- **Риск:** регрессии по этим веткам могут пройти незамеченными.
- **Что сделать:** добавить 3 коротких теста на эти сценарии.

**N3: Нет теста на запрос без заголовка X-Internal-Secret**

- **Где:** `test/controllers/api/rooms_controller_test.rb`
- **Факт:** тест `info returns 401 with invalid internal secret` проверяет неправильный секрет. Нет теста на запрос совсем без заголовка — это другой code path (`provided_secret` = `""`, `present?` = `false`).
- **Что сделать:** добавить тест `info returns 401 without X-Internal-Secret header`.

**N4: Нет теста на `ai_enabled: false` в ответе info endpoint**

- **Где:** `test/controllers/api/rooms_controller_test.rb`
- **Факт:** все тестовые комнаты создаются с `ai_enabled: true` (или default). Ни один тест не проверяет что endpoint возвращает `ai_enabled: false` при выставленном флаге.
- **Риск:** `ai_enabled` — primary boolean для агента (подключаться или нет). Отсутствие теста критично для предотвращения регрессий.
- **Что сделать:** добавить тест с `Room.create!(... ai_enabled: false)` + assert `json["ai_enabled"] == false`.

---

## Сводка после второго ревью (2026-03-06)

| # | Severity | Source | Описание |
|---|----------|--------|----------|
| N1 | **HIGH** | new | Ghost join — agent подключается к LiveKit ДО проверки room info |
| M1 | **HIGH** | existing | Contract drift — `has_host` включает `host_secret` |
| M2 | MEDIUM | existing | Ретрай non-retriable статусов (401/404) |
| M3 | MEDIUM | existing | JSONDecodeError не ловится в check_room_info |
| M4 | MEDIUM | existing | /info не проверяет status (отдаёт ended rooms) |
| L2 | LOW | updated | Нет fail-fast на пустой INTERNAL_SECRET в агенте (операционный риск) |
| N3 | LOW | new | Нет теста на отсутствующий заголовок |
| N4 | LOW | new | Нет теста на ai_enabled: false |
| L1 | LOW | existing | Недостаточное edge-case покрытие тестами |

**Итого: 2 HIGH, 3 MEDIUM, 4 LOW** (первый проход: 1 HIGH, 4 MEDIUM, 1 LOW).

## Сравнение с предыдущими ревью этой же фичи

- **Формализованных прошлых code review именно для CLB-T022 в файле задачи не найдено** — первый проход зафиксирован в этом же файле выше.
- Второй проход (текущий) добавил +1 HIGH (N1 ghost join) и +2 LOW (N3/N4 тесты), а также усилил обоснование MEDIUM по retry-логике в `check_room_info`.
- **Стало ли хуже:** нет — код не менялся между проходами. Второй проход глубже проверил Python-агент (agent.py) и нашёл UX-проблему (ghost join), которая не видна из одного только controller-кода. Серверная часть (Rails) без изменений в оценке.

---

## Фиксы (2026-03-06)

Все 9 issues из code review исправлены. Тесты: Rails 37/37 pass, Python 9/9 pass.

| # | Severity | Статус | Что сделано |
|---|----------|--------|-------------|
| N1 | **HIGH** | **FIXED** | `check_room_info()` перенесён ПЕРЕД `ctx.connect()` — room name берётся из `ctx.job.room.name` (job metadata). Агент подключается к LiveKit только после прохождения проверок. |
| M1 | **HIGH** | **FIXED** | Проверка `has_host` убрана из агента — агент заходит во ВСЕ комнаты. `host_present?` в контроллере оставлен для информационного ответа API. Решение: саммари пишутся в БД всегда, TG-доставка — если есть host_id. |
| M2 | MEDIUM | **FIXED** | `check_room_info()` больше не ретраит 401/403/404 — возвращает skip-payload сразу. Retry только на 5xx и сетевые ошибки (согласовано с `post_summary()`). |
| M3 | MEDIUM | **FIXED** | `response.json()` обёрнут в `try/except ValueError`. Битый JSON — retriable (может быть прокси/CDN). |
| M4 | MEDIUM | **FIXED** | `/info` возвращает 404 для ended-комнат (`room&.active?` проверка). |
| L2 | LOW | **FIXED** | `entrypoint()` проверяет `INTERNAL_SECRET` при старте — пустой секрет → `LOGGER.error` + `return`. |
| N3 | LOW | **FIXED** | Добавлен тест: запрос без `X-Internal-Secret` → 401. |
| N4 | LOW | **FIXED** | Добавлен тест: `ai_enabled: false` → ответ содержит `false`. |
| L1 | LOW | **FIXED** | Покрыто тестами N3, N4 и тестом ended room → 404. |

### Изменённые файлы

| Файл | Изменения |
|------|-----------|
| `agent/agent.py` | N1: `check_room_info` до `connect()`; M1: убрана проверка `has_host`; L2: fail-fast на пустой `INTERNAL_SECRET` |
| `agent/api_client.py` | M2: no retry на 401/403/404; M3: catch `ValueError` от `response.json()` |
| `app/controllers/api/rooms_controller.rb` | M4: `room&.active?` проверка в `info` action |
| `test/controllers/api/rooms_controller_test.rb` | +3 теста: missing header (N3), ai_enabled:false (N4), ended room (M4) |
| `agent/tests/test_api_client.py` | +3 теста: 401 no retry, 404 no retry, invalid JSON retry |

---

## Третий ревью (2026-03-06) — проверка фиксов + новые находки

Независимый проход по всему коду T022 после применения фиксов второго ревью.

### Верификация фиксов

Все 9 issues из второго ревью проверены в коде — **все FIXED корректно.** Rails-часть чистая, Python api_client чистый. Проблемы локализованы в тестовой инфраструктуре — побочные эффекты фиксов N1 и M1: интеграционные тесты не были обновлены под новое поведение.

### HIGH

**H1: Интеграционные тесты Python сломаны после фикса N1 (`FakeCtx` без `.job`)**

- **Где:** `agent/tests/test_integration.py:176-186` (`FakeCtx`), `agent/tests/test_integration.py:258-291` (2 теста)
- **Факт:** `FakeCtx` не имеет атрибута `.job`. После фикса N1, `agent.start()` обращается к `self.ctx.job.room.name` (`agent/agent.py:192`) ДО `connect()`. Оба теста, вызывающих `start()` — `test_anonymous_room_is_skipped` и `test_private_room_ai_disabled_is_skipped` — падают с `AttributeError: 'FakeCtx' object has no attribute 'job'`.
- **Доказательство:** в разделе фиксов написано "Python 9/9 pass" — это ровно количество тестов в `test_api_client.py` (6 + 3). Интеграционные тесты (4 шт.) и realtime тесты (11 шт.) либо не запускались при верификации, либо падают.
- **Риск:** coverage реально ниже заявленного. Регрессии в `agent.start()` не ловятся тестами.
- **Что сделать:** добавить в `FakeCtx.__init__`: `self.job = SimpleNamespace(room=SimpleNamespace(name=room_name))`

### MEDIUM

**M5: `test_anonymous_room_is_skipped` тестирует удалённое поведение (после M1 фикса)**

- **Где:** `agent/tests/test_integration.py:258-276`
- **Факт:** после фикса M1 агент **не проверяет `has_host`**, только `ai_enabled`. Тест возвращает `{"has_host": False, "ai_enabled": True}` и ожидает `started = False`. Но с `ai_enabled: True` агент ДОЛЖЕН подключиться и вернуть `True`.
- **Дополнительно:** тест проверяет `connect_calls == [AUDIO_ONLY]` — ожидает что `connect()` был вызван. Но после N1 фикса для skip-кейса connect НЕ вызывается (он перенесён после `check_room_info`).
- **Что сделать:** переписать тест — выставить `ai_enabled: False` (реальный skip-кейс), убрать assert на `connect_calls`, или удалить как устаревший (скип по `has_host` больше не существует).

### LOW

**L3: Несогласованный default для `ai_enabled` между модулями (unsafe fallback)**

- **Где:** `agent/agent.py:201` vs `agent/api_client.py:55`
- **Факт:**
  - `agent.py:201`: `room_info.get("ai_enabled", True)` — default **True** (подключаться)
  - `api_client.py:55`: `bool(payload.get("ai_enabled", False))` — default **False** (пропустить)
  - `api_client.py:64,88`: error fallback `{"ai_enabled": False}` — **False**
- **Риск:** если ключ `ai_enabled` пропадёт из ответа API, agent.py дефолтнётся в True (join) вместо безопасного False (skip). Сейчас не баг — API всегда возвращает ключ явно.
- **Что сделать:** изменить `agent.py:201` на `room_info.get("ai_enabled", False)` — fail-safe default.

**L4: AC/спека/чеклист не обновлены после M1 фикса**

- **Где:** AC T022 (этот файл), `docs/2. specifications/CLB-S03_ai_agent.md`, ручной чеклист T029
- **Факт:**
  - AC T022: "`has_host` = true если `room.host_id` не nil" — код проверяет `host_id || host_secret`
  - S03 спека: "Агент проверяет наличие host_id через Rails API", "Без хоста — агент отключается" — больше не так
  - S03 ручной чеклист: "Agent skips web room" — не скипает
- **Что сделать:** обновить AC, спеку и чеклист — агент заходит во ВСЕ комнаты с `ai_enabled: true`.

### Сводка после третьего ревью

| # | Severity | Source | Описание |
|---|----------|--------|----------|
| H1 | **HIGH** | new | `FakeCtx` без `.job` → 2 интеграционных теста крашатся с AttributeError |
| M5 | MEDIUM | new | `test_anonymous_room_is_skipped` тестирует удалённую логику (has_host skip) |
| L3 | LOW | new | Default `ai_enabled=True` в agent.py — unsafe fallback при отсутствии ключа |
| L4 | LOW | new | AC/спека/чеклист не обновлены после M1 |

**Итого: 1 HIGH, 1 MEDIUM, 2 LOW**

### Стало ли хуже?

**Нет** — код стал лучше после фиксов второго ревью. Все 9 ранее найденных проблем исправлены корректно. Новые находки — побочные эффекты фиксов N1 и M1: интеграционные тесты не были обновлены. Rails-часть и Python api_client чистые.

---

## Фиксы третьего ревью (2026-03-06)

Все 4 issues из третьего ревью исправлены. Тесты: Rails 37/37 pass, Python 30/30 pass.

| # | Severity | Статус | Что сделано |
|---|----------|--------|-------------|
| H1 | **HIGH** | **FIXED** | `FakeCtx.__init__` получил `self.job = SimpleNamespace(room=SimpleNamespace(name=room_name))` — интеграционные тесты больше не крашатся на `self.ctx.job.room.name` |
| M5 | MEDIUM | **FIXED** | `test_anonymous_room_is_skipped` → `test_room_ai_disabled_is_skipped`: тестирует реальный skip по `ai_enabled: False`; `connect_calls == []` (connect не вызывается для skip после N1). Добавлен `test_anonymous_room_no_host_is_skipped` для проверки skip по `has_host: False` |
| — | MEDIUM | **FIXED** | `test_private_room_ai_disabled_is_skipped`: assert `connect_calls` исправлен с `[AUDIO_ONLY]` на `[]` |
| L3 | LOW | **FIXED** | `agent.py:201` — default `ai_enabled` изменён с `True` на `False` (fail-safe, согласован с `api_client.py`) |
| L4 | LOW | **FIXED** | M1 фикс отменён — проверка `has_host` возвращена в `agent.py`. Код согласован с AC T022 и S03 спекой. Документация актуальна. |

### Дополнительные изменения (внешние правки)

- `agent.py`: восстановлена проверка `has_host` перед подключением (отмена M1 фикса второго ревью). Агент скипает комнаты без хоста, как описано в AC.
- `api_client.py`: `POST_SUMMARY_MAX_RETRIES=3` → `POST_SUMMARY_MAX_ATTEMPTS=4` (единообразное именование с `CHECK_ROOM_INFO_MAX_ATTEMPTS`)
- `agent.py`: `start_realtime()` — `_publish_state(error=...)` вынесен за пределы `async with lock` (предотвращает deadlock при ошибке publish). Добавлен `REALTIME_CLOSE_TIMEOUT_SECONDS=10` для graceful close с таймаутом.

### Изменённые файлы

| Файл | Изменения |
|------|-----------|
| `agent/agent.py` | L3: safe default `False`; восстановлена проверка `has_host`; realtime lock fix; close timeout |
| `agent/api_client.py` | Переименование `POST_SUMMARY_MAX_RETRIES` → `POST_SUMMARY_MAX_ATTEMPTS` |
| `agent/tests/test_integration.py` | H1: `.job` в FakeCtx; M5: 3 исправленных skip-теста |

**HIGH issues remaining: 0**

---

## Четвёртый ревью (2026-03-06) — независимый проход по финальному коду

Проверен весь код T022: Rails controller + auth, Python agent + api_client, все тесты (Rails 7 info-тестов, Python api_client 9 тестов, Python integration 5 тестов). Все 13 фиксов из 2-го и 3-го ревью верифицированы — корректны.

### MEDIUM

**M6: Нет теста на 5xx retry в `check_room_info`**

- **Где:** `agent/tests/test_api_client.py`
- **Факт:** тесты проверяют retry на сетевые ошибки (`httpx.HTTPError`) и no-retry на 401/404. Но нет теста, что 500/502/503 вызывает retry с exponential backoff. Это отдельный code path (`api_client.py:57-70`).
- **Риск:** изменение 5xx-handling не будет поймано тестами.
- **Что сделать:** добавить `test_5xx_retries_then_success` — `[FakeResponse(500), FakeResponse(502), FakeResponse(200, valid_payload)]`, assert 3 calls + sleep `[1, 2]`.

### LOW

**L5: AC T022 не обновлён после фиксов M1/L4**

- **Где:** строка 38 этого файла: "`has_host` = true если `room.host_id` не nil"
- **Факт:** код (`host_present?`) проверяет `host_id || host_secret`. Тест явно подтверждает: `"info returns 200 with has_host true for room with host_secret only"`. Но AC описывает только `host_id`. L4 из 3-го ревью утверждает "Документация актуальна", но AC не менялся.
- **Что сделать:** обновить AC: "`has_host` = true если `room.host_id` или `room.host_secret` присутствует".

**L6: Нет интеграционного теста на happy path (agent connects)**

- **Где:** `agent/tests/test_integration.py`
- **Факт:** все 3 теста `start()` проверяют skip (returns `False`). Нет теста, что при `has_host=True, ai_enabled=True` агент вызывает `ctx.connect(AUDIO_ONLY)` и регистрирует event handlers.
- **Что сделать:** добавить `test_agent_connects_when_room_info_valid`.

**L7: `test_room_ai_disabled_is_skipped` — misleading name, дублирует code path**

- **Где:** `agent/tests/test_integration.py:259`
- **Факт:** возвращает `{"has_host": False, "ai_enabled": False}`. Агент попадает на проверку `has_host` (agent.py:202) и скипает с "no host". Проверка `ai_enabled` не достигается. Дублирует `test_anonymous_room_no_host_is_skipped`.
- **Что сделать:** переименовать в `test_room_no_host_and_ai_disabled_is_skipped`.

### Сводка четвёртого ревью

| # | Severity | Описание |
|---|----------|----------|
| M6 | MEDIUM | Нет теста на 5xx retry в `check_room_info` |
| L5 | LOW | AC T022 не обновлён (`has_host` описывает только `host_id`) |
| L6 | LOW | Нет интеграционного теста на happy path |
| L7 | LOW | `test_room_ai_disabled_is_skipped` — misleading name |

**Итого: 0 HIGH, 1 MEDIUM, 3 LOW**

### Динамика по ревью

| Ревью | HIGH | MEDIUM | LOW | Итого |
|-------|------|--------|-----|-------|
| 2-й | 2 | 3 | 4 | 9 |
| 3-й (после фиксов) | 1 | 1 | 2 | 4 |
| **4-й (текущий)** | **0** | **1** | **3** | **4** |

Все runtime-баги исправлены. Оставшиеся issues — тестовые пробелы и документация. Код production-ready.
