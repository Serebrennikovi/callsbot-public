# Задача: Python Agent — генерация саммари + api_client (POST)

**ID:** CLB-T027
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T025 (STT pipeline), CLB-T023 (SummariesController)

---

## Описание

Реализовать генерацию саммари при завершении звонка (shutdown callback): собрать полный транскрипт из SttBuffer, сгенерировать summary через GPT-4o (Chat Completions), отправить в Rails API через POST /api/summaries с retry.

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/summary.py` | Создать — `generate_summary()` через OpenAI Chat API |
| `agent/api_client.py` | Изменить — добавить `post_summary()` с retry |
| `agent/agent.py` | Изменить — добавить shutdown callback |

---

## Acceptance Criteria

- [ ] `generate_summary(transcript)` — вызов GPT-4o Chat Completions
- [ ] System prompt для саммари из спеки (язык auto-detect, ключевые темы, решения, action items)
- [ ] Пустой транскрипт → return None (не вызывать GPT)
- [ ] `max_tokens=1500`, `temperature=0.3` (1500 для покрытия кириллицы/CJK где больше токенов на слово)
- [ ] Использует `openai >= 1.0` API (`client.chat.completions.create`)
- [ ] `post_summary()` — POST /api/summaries с `X-Internal-Secret` header
- [ ] Отправляет `room_name`, `summary_text`, `transcript_text`
- [ ] Application-level retry: 3 попытки, exponential backoff (1s, 2s, 4s)
- [ ] Retry на connection errors И 5xx responses
- [ ] Shutdown callback в agent.py:
  - Если Realtime session ещё активна — вызывает `stop_realtime()` (извлекает conversation_history в SttBuffer)
  - Собирает полный транскрипт из SttBuffer (без усечения), включая Realtime history (ответы агента)
  - Если транскрипт не пустой → generate_summary → post_summary
  - Укладывается в 60-секундный shutdown timeout
- [ ] Unit-тесты: `generate_summary` (mock OpenAI: normal → text, empty → None)
- [ ] Unit-тесты: `post_summary` (mock httpx: success, retry при 500, 401)

---

## Заметки

Для саммари используется полный транскрипт (без усечения) — GPT-4o поддерживает 128k контекст. Усечение до 20k chars — только для Realtime injection (T026).

---

## Code Review #1 (2026-03-06)

**Scope:** `summary.py`, `api_client.py` (post_summary), `agent.py` (shutdown callback), тесты `test_summary.py`, `test_api_client.py` (PostSummaryTest), `test_agent_realtime.py` (shutdown тесты), `test_integration.py`.

**Контекст:** T025 уже прошла 2 ревью (10+9 issues). Текущее ревью — первое для кода, специфичного для T027 (summary pipeline).

### HIGH

**H1. `generate_summary()`: нет retry и нет exception handling — summary + transcript безвозвратно теряются при transient ошибке OpenAI** (`summary.py:41-48`)
`generate_summary()` делает один вызов `client.chat.completions.create()` без try/except и без retry. Если OpenAI вернёт transient ошибку (429 rate limit, 500, timeout), exception пробрасывается в `_on_shutdown`, который ловит через generic `except Exception` и логирует. Но `post_summary` не вызывается — теряется И саммари, И транскрипт (который только в памяти SttBuffer).
Контраст: `post_summary()` — 4 retry с backoff, `check_room_info()` — 3 retry. `generate_summary()` — 0 retry.
Для многочасового митинга потеря транскрипта + саммари из-за одной transient ошибки — серьёзная потеря данных.
**Severity по таблице: HIGH.** Потеря данных пользователя (transcript + summary) при transient failures. Ранее отмечено в T025 Review #2 как M2, повышаю severity т.к. T027 — реализующая задача, и полная картина показывает что теряется не только summary но и transcript.
**Fix:** Добавить try/except с 2-3 retry и коротким backoff (1s, 2s). Укладывается в SHUTDOWN_TIMEOUT_SECONDS=60 (total retry time ~3s). Если все retry fail — логировать и переходить к попытке хотя бы сохранить transcript отдельно.

### MEDIUM

**M1. Transcript теряется когда `generate_summary()` fail или вернёт None** (`agent.py:269-276`)
```python
summary_text = await generate_summary(full_transcript)
if not summary_text:
    LOGGER.info("Skipping summary delivery...")
    return  # ← transcript тоже пропускается!
```
Если `generate_summary()` вернёт None (пустой ответ от OpenAI) или exception прервёт pipeline — `post_summary` не вызовется, raw transcript не сохранится в Rails (он только в in-memory SttBuffer, который уничтожается при выходе процесса). Транскрипт имеет самостоятельную ценность даже без саммари.
**Severity по таблице: MEDIUM.** Потеря данных в edge case (OpenAI down), но не data corruption и не security.
**Fix:** При неудаче генерации саммари — всё равно попытаться отправить transcript. Потребует изменения на Rails-стороне (снять NOT NULL с summary_text или добавить отдельный endpoint для transcript).

**M2. `max_chars=100_000` противоречит AC "без усечения" для summary** (`agent.py:261`)
AC: *"Собирает полный транскрипт из SttBuffer (без усечения)"*. Заметки: *"Для саммари используется полный транскрипт (без усечения) — GPT-4o поддерживает 128k контекст"*. Код: `stt_buffer.get_transcript(max_chars=100_000)`.
100K chars ≈ 25K tokens — далеко от 128K лимита GPT-4o. При очень длинных встречах (4+ часа, несколько участников) транскрипт может превысить 100K chars и будет молча усечён. Это лимит был добавлен как fix для T025 M2 "Unbounded transcript", но применён не там: SttBuffer и так хранит все сегменты в памяти, поэтому limit на `get_transcript()` не экономит память — он только ограничивает что отправляется в OpenAI.
**Severity по таблице: MEDIUM.** Прямое нарушение AC. Практический impact низкий (100K chars достаточно для большинства встреч), но AC-mismatch налицо.
**Fix:** Использовать `max_chars=0` (без лимита) для summary pipeline. Если нужен limit для защиты от OOM — ограничивать на уровне записи в SttBuffer, а не на уровне чтения.

**M3. Нет тестов для failure path `generate_summary()`** (`test_summary.py`)
`test_summary.py` содержит только 2 теста: happy path (returns text) и empty transcript (returns None). Нет тестов для:
- OpenAI API exception (rate limit, timeout, server error)
- Пустой `response.choices` (edge case, покрыт кодом на line 51 но не тестом)
- OpenAI вернул `content=None` (edge case)
Это критический gap, т.к. H1 (отсутствие retry) не обнаружен тестами.
**Severity по таблице: MEDIUM.** Отсутствие тестов для failure paths ключевой функции.
**Fix:** Добавить тесты: (1) mock OpenAI raising exception → verify behavior, (2) empty choices → None, (3) content=None → None.

### LOW

**L1. `POST_SUMMARY_MAX_ATTEMPTS = 4` — несоответствие с AC "3 попытки"** (`api_client.py:14`)
AC: *"Application-level retry: 3 попытки, exponential backoff (1s, 2s, 4s)"*. "3 попытки" буквально = 3 attempts, но backoff list (1s, 2s, 4s) подразумевает 3 sleep intervals = 4 total attempts. Противоречие в самом AC. Код реализует 4 attempts — более robust вариант. Практического impact нет.
**Fix:** Обновить AC: "4 попытки" или "3 retry" для consistency.

**L2. Env vars читаются повторно в shutdown pipeline** (`agent.py:278-283`)
`RAILS_API_URL` и `INTERNAL_SECRET` читаются из `os.getenv()` и в `start()` (lines 195-196) и в `_run_shutdown_summary_pipeline()` (lines 278-283). Дублирование: если env vars изменятся runtime (маловероятно), значения не совпадут с теми что были при start. Лучше хранить как instance variables.
**Fix:** Сохранять `self._api_url` и `self._secret` в `start()`, использовать в shutdown.

**L3. `requirements.txt`: redundant dependencies** (`agent/requirements.txt:2-3`)
`livekit-plugins-openai~=1.0` и `livekit-plugins-silero~=1.0` уже включены через extras `livekit-agents[openai,silero]~=1.0`. Явное указание избыточно и может привести к конфликтам версий при обновлении. (Ранее отмечено в T025 Review #2 как L1, не исправлено.)
**Fix:** Убрать строки 2-3 из requirements.txt.

### Итого по severity

| Severity | Count |
|----------|-------|
| HIGH     | 1     |
| MEDIUM   | 3     |
| LOW      | 3     |
| **Total**| **7** |

### Сравнение с предыдущими ревью этой фичи

T025 (Python Agent STT pipeline, общий код с T027) прошла два ревью:

| Метрика | T025 Review #1 | T025 Review #2 | **T027 Review #1** |
|---------|----------------|----------------|---------------------|
| HIGH    | 3              | 2              | **1**               |
| MEDIUM  | 5              | 3              | **3**               |
| LOW     | 2              | 4              | **3**               |
| Total   | 10             | 9              | **7**               |

**Стало ли хуже?** Нет, стало лучше количественно (7 vs 9/10). Качественно тоже: базовые проблемы (threading locks, polling, утечки ресурсов) все исправлены в T025. Issues в T027 — это уровень production hardening:
- H1 (retry для OpenAI) — единственный HIGH, ранее уже замечен как M2 в T025 R#2, но не исправлен
- M1-M3 — edge cases и тестовое покрытие
- L1-L3 — inconsistencies и cleanup

**Два issue перешли из T025 Review #2 без исправления:** H1 (=T025 M2, retry для generate_summary) и L3 (=T025 L1, redundant requirements). Остальные 5 issues — новые, не встречались ранее.

---

## Code Review #2 (2026-03-06)

**Scope:** Тот же что в Review #1 — `summary.py`, `api_client.py` (post_summary), `agent.py` (shutdown callback), тесты `test_summary.py`, `test_api_client.py` (PostSummaryTest), `test_agent_realtime.py` (shutdown тесты), `test_integration.py`.

**Контекст:** Ревью после фиксов Review #1. Статус: H1→исправлен (retry добавлен), M1→исправлен (transcript-only post + миграция nullable), M2→исправлен (max_chars=0), M3→исправлен (6 тестов вместо 2), L1→AC не обновлён, L2→исправлен (instance vars), L3→исправлен (лишние deps убраны).

### HIGH

**H1. Нет timeout budget для шагов pipeline внутри 60s shutdown окна — OpenAI call может сожрать весь бюджет, `post_summary` не выполнится** (`summary.py:37,51`, `agent.py:226-228`)

`generate_summary()` создаёт `AsyncOpenAI()` (line 37) без явного timeout. Дефолтный timeout SDK — 10 минут (600s). Каждая попытка API call не ограничена по времени. С учётом `SHUTDOWN_TIMEOUT_SECONDS=60` и `stop_realtime` (до 10s), на `generate_summary` + `post_summary` остаётся ~50s.

Реалистичный сценарий: GPT-4o на длинном транскрипте отвечает за 10-30s в норме, при нагрузке на OpenAI — 60s+. Одна медленная попытка может съесть весь бюджет. `asyncio.wait_for` (line 226) отменяет pipeline → `post_summary` никогда не выполняется → и summary, и transcript потеряны.

Добавление retry (фикс R#1 H1) усугубило проблему: теперь 3 попытки × неограниченное время API call + 3s sleeps.

Worst case budget:
- `stop_realtime`: 10s
- `generate_summary` attempt 1: OpenAI отвечает 45s → timeout fired at 60s → pipeline cancelled
- `post_summary`: **never runs** → transcript lost

**Severity по таблице: HIGH.** Потеря данных пользователя (transcript + summary) при реалистичном сценарии (OpenAI latency spike). GPT-4o на длинных транскриптах регулярно отвечает за 15-30s, это не edge case.

**Fix:** Установить per-step timeout budgets:
1. Передать `timeout=httpx.Timeout(20.0)` в `AsyncOpenAI()` конструктор (ограничить одну попытку)
2. Обернуть `generate_summary()` в свой `asyncio.wait_for(generate_summary(...), timeout=35)`, оставив 15s+ для `post_summary`
3. Оба варианта одновременно (belt & suspenders)

### MEDIUM

**M1. `post_summary` failure логирует summary, но не transcript — потеря observability** (`agent.py:278-283`)

```python
except Exception as error:
    LOGGER.error(
        "Failed to post summary for room=%s: %s\nSummary text:\n%s",
        self.ctx.room.name, error, summary_text,
    )
```

Логирует `summary_text`, но не `transcript_text` (или хотя бы его длину). Transcript существует только в SttBuffer (in-memory), уничтожается при выходе процесса. Это ПОСЛЕДНИЙ шанс сохранить данные. Для многочасового митинга transcript — самый ценный артефакт.

**Severity по таблице: MEDIUM.** Потеря observability при data loss. Без лога transcript невозможно диагностировать что потеряно и восстановить данные.

**Fix:** Добавить transcript info в error log:
```python
LOGGER.error(
    "Failed to post summary for room=%s: %s\nTranscript length: %d chars\nFirst 500 chars:\n%s",
    self.ctx.room.name, error, len(full_transcript), full_transcript[:500],
)
```

### LOW

**L1. Malformed OpenAI responses (empty choices, None content) не retry'ятся и не логируются** (`summary.py:61-62, 65-69`)

Внутри retry loop, "успешные" ответы с пустым content сразу `return None` без retry и без предупреждения. Паттерн inconsistent: exceptions retry'ятся, а malformed responses — нет. Для GPT-4o Chat Completions эти случаи крайне редки, но как минимум стоит логировать warning.

**Fix:** Добавить `LOGGER.warning(...)` перед `return None` для edge cases.

**L2. Dead code `return None` на line 88** (`summary.py:88`)

После `for` loop, `return None` недостижим. Цикл либо: (a) возвращает значение из `try`, либо (b) возвращает None из `else` clause на последней попытке. Безвреден, но шум для static analysis.

**L3. `_get_openai_client()` вызывается ВНЕ retry loop** (`summary.py:47`)

Если функция бросит exception (import error), exception обходит retry loop и propagates в `_on_shutdown`. Нарушает неявный контракт что `generate_summary` всегда возвращает None при ошибке. Срабатывает только на deployment ошибках (missing openai package), не transient.

**L4. Нет unit-теста для `post_summary(summary_text=None)`** (`test_api_client.py`)

Path `summary_text=None` → payload без ключа `summary_text` покрыт только в integration test (`test_integration.py:146`). В `PostSummaryTest` нет прямого unit-теста для этого сценария.

**Fix:** Добавить тест в `PostSummaryTest`: вызвать `post_summary(summary_text=None, ...)`, проверить что `"summary_text" not in posted_json`.

**L5. Retry delay values не проверяются в тесте summary** (`test_summary.py:56-78, 126-127`)

`_fake_sleep` (line 126) просто `pass` — не сохраняет значения delay. Нельзя проверить что exponential backoff (1s, 2s) корректен. Сравни с `test_api_client.py` где `sleep_calls` list capture'ит и assert'ит delays.

**Fix:** Заменить `_fake_sleep` на паттерн с capture: `sleep_calls.append(delay)`, assert `sleep_calls == [1, 2]`.

**L6. `POST_SUMMARY_MAX_ATTEMPTS = 4` vs AC "3 попытки"** (`api_client.py:15`)

Не исправлено из Review #1 L1. AC text inconsistency осталась. Код реализует 4 attempts (матчит backoff list "1s, 2s, 4s" = 3 sleeps = 4 attempts).

### Итого по severity

| Severity | Count |
|----------|-------|
| HIGH     | 1     |
| MEDIUM   | 1     |
| LOW      | 6     |
| **Total**| **8** |

### Сравнение с предыдущими ревью

| Метрика | T025 R#1 | T025 R#2 | T025 R#3 | T026 R#1 | T026 R#2 | T027 R#1 | **T027 R#2** |
|---------|----------|----------|----------|----------|----------|----------|--------------|
| HIGH    | 3        | 2        | 1        | 2        | 0        | 1        | **1**        |
| MEDIUM  | 5        | 3        | 5        | 4        | 3        | 3        | **1**        |
| LOW     | 2        | 4        | 2        | 3        | 3        | 3        | **6**        |
| Total   | 10       | 9        | 8        | 9        | 6        | 7        | **8**        |

**Стало ли хуже после фиксов Review #1?** Нет, качественно стало значительно лучше:

- Все 4 серьёзных бага из R#1 (H1, M1, M2, M3) исправлены корректно
- Оставшийся HIGH (H1 в R#2) — это архитектурная проблема timeout budget, которая существовала и ДО retry-фикса, но retry сделал её более выраженной
- MEDIUM упал с 3 до 1 (осталась только observability issue)
- 6 LOW — мелочи: dead code, missing unit test coverage, minor inconsistencies
- Профиль сместился от "потеря данных при типичных сценариях" к "потеря данных при нетипичных сценариях (OpenAI latency spike) + мелкие code quality issues"

**Единственный переходящий issue из R#1:** L6 (=R#1 L1) — AC text inconsistency с 3/4 attempts.

---

## Code Review #3 (2026-03-06)

**Scope:** `summary.py`, `api_client.py` (post_summary), `agent.py` (shutdown pipeline), `stt_buffer.py`, тесты `test_summary.py`, `test_api_client.py` (PostSummaryTest), `test_agent_realtime.py` (shutdown тесты), `test_integration.py`. Также Rails: миграции, `CallSummary` model, `SummariesController`, `DeliverSummaryJob` + тесты.

**Контекст:** Третье ревью после двух раундов фиксов. R#1 issues (H1 retry, M1 transcript loss, M2 max_chars, M3 failure tests) исправлены. R#2 H1 (timeout budget) частично исправлен — OpenAI timeout добавлен, но post_summary timeout не скорректирован.

### HIGH

Нет.

### MEDIUM

**M1. `POST_SUMMARY_TIMEOUT_SECONDS = 30` делает retry механизм неработоспособным внутри 60s shutdown budget — частичный фикс R#2 H1** (`api_client.py:16`, `agent.py:27-29`)

R#2 H1 зафиксировал timeout для `generate_summary` (15s per request, 35s overall). Но `POST_SUMMARY_TIMEOUT_SECONDS` остался 30s. Расчёт бюджета:
- `stop_realtime`: до 10s
- `generate_summary`: до 35s (wait_for timeout)
- **Остаток: 15-50s** для `post_summary`

Worst-case `post_summary`: 4 attempts × 30s + 7s sleep = **127s**. Даже один медленный ответ Rails (>15s) при сжатом бюджете исчерпает outer `asyncio.wait_for` → pipeline отменяется → transcript потерян.

Практический impact: ниже чем R#2 H1, т.к. требует одновременно slow stop_realtime + slow generate_summary + slow Rails. Но retry mechanism по сути декоративный: при сжатом бюджете (15s) даже одна 30s-попытка не завершится.

**Severity по таблице: MEDIUM.** Потеря данных при комбинации нескольких неблагоприятных условий, не при единичном сбое.

**Fix:** Уменьшить `POST_SUMMARY_TIMEOUT_SECONDS` до 8-10s. Rails insert обычно <1s; 10s — достаточный запас. Бюджет при worst-case: 10s × 4 + 7s = 47s — реально помещается в остаток 15-50s.

**M2. Нет тестов для retry path `post_summary` при connection errors (`httpx.RequestError`)** (`test_api_client.py`)

AC: *"Retry на connection errors И 5xx responses"*. `test_retry_on_5xx_then_success` покрывает 5xx retry. Но `httpx.RequestError` path (api_client.py:148-167) — нулевое покрытие. Этот path имеет отдельную ветку except от 5xx (catches `RequestError`, не `HTTPStatusError`), поэтому при рефакторинге может сломаться незаметно.

**Severity по таблице: MEDIUM.** Отсутствие тестов для ключевого AC requirement.

**Fix:** Добавить тест: mock httpx raises `httpx.ConnectError` дважды, затем FakeResponse(201) → verify 3 calls, sleep_calls == [1, 2].

**M3. Спецификация `summary_text: not null` противоречит реализации (nullable)** (`CLB-S03_ai_agent.md:135` vs `20260306100001_allow_null_summary_text.rb`)

Таблица в спеке S03 декларирует `summary_text | text | not null`. Реализация корректно допускает null (для transcript-only fallback, фикс R#1 M1). Спецификация не обновлена после миграции. Модель `CallSummary` не имеет `validates :summary_text, presence: true`. Controller, Job и тесты корректно обрабатывают nil. Но кто-то, читающий спеку, будет ожидать NOT NULL.

**Severity по таблице: MEDIUM.** Spec-code mismatch, потенциальный источник ошибок при будущих доработках.

**Fix:** Обновить таблицу в S03: `summary_text | text | nullable`. Добавить примечание: "nullable для поддержки transcript-only записей (когда generate_summary failed/timed out)".

**M4. Двойной warning log при timeout/failure `generate_summary`** (`agent.py:267-278`)

```python
except asyncio.TimeoutError:
    LOGGER.warning("Summary generation timed out after %ss...", ...)  # Warning 1
    summary_text = None
if not summary_text:
    LOGGER.warning("Summary generation failed for room=%s; posting transcript only", ...)  # Warning 2
```

При timeout оба warning fires. Первый специфичен ("timed out after 35s"), второй дженерик ("failed"). В log aggregation (Datadog, Grafana) два warning на один event → double-counting алертов.

**Severity по таблице: MEDIUM.** Observability noise, усложняет incident response.

**Fix:**
```python
try:
    summary_text = await asyncio.wait_for(...)
    if not summary_text:
        LOGGER.warning("Summary generation returned empty for room=%s; posting transcript only", ...)
except asyncio.TimeoutError:
    LOGGER.warning("Summary generation timed out after %ss for room=%s; posting transcript only", ...)
    summary_text = None
```

### LOW

**L1. Нет теста для `post_summary` all-retries-exhausted** (`test_api_client.py`)

Нет теста, что после `POST_SUMMARY_MAX_ATTEMPTS` (4) последовательных 500 ответов `post_summary` выбрасывает `httpx.HTTPStatusError`. Это error path, который trigger'ит error log в agent.py:289-298.

**Fix:** Добавить тест: 4 × FakeResponse(500) → assertRaises(httpx.HTTPStatusError), verify sleep_calls == [1, 2, 4].

**L2. `DeliverSummaryJob` enqueue для transcript-only записей — wasted Sidekiq round-trip** (`summaries_controller.rb:21-22`, `deliver_summary_job.rb:31-34`)

Controller всегда ставит job в очередь для новых записей, даже с `summary_text=nil`. Job проверяет `summary_text.blank?` и сразу выходит. Один впустую потраченный Sidekiq enqueue + dequeue + execute на каждую transcript-only запись.

**Fix:** Guard в контроллере: `DeliverSummaryJob.perform_later(summary.id) if summary.summary_text.present?`

**L3. `POST_SUMMARY_MAX_ATTEMPTS = 4` vs AC "3 попытки"** (`api_client.py:15`)

Переходящий issue: R#1 L1 → R#2 L6 → R#3 L3. AC text "3 попытки" vs backoff list "1s, 2s, 4s" (3 sleeps = 4 attempts). Код реализует 4 attempts — robust вариант. Inconsistency в документации.

**Fix:** Обновить AC: "4 попытки (initial + 3 retry), exponential backoff (1s, 2s, 4s)".

**L4. `SUMMARY_MAX_TOKENS` читается из env при import — крашит с криптичной ошибкой при невалидном значении** (`summary.py:14`)

```python
SUMMARY_MAX_TOKENS = int(os.getenv("SUMMARY_MAX_TOKENS", "1500"))
```

`SUMMARY_MAX_TOKENS=auto` → `ValueError: invalid literal for int()` при import модуля. Все остальные env vars читаются в runtime с обработкой ошибок (`os.getenv("...", default)` в `start()`, `float(os.getenv(...))` с дефолтом). Этот — единственный исключение.

**Fix:** `try: int(os.getenv("SUMMARY_MAX_TOKENS", "1500")) except (ValueError, TypeError): 1500` + LOGGER.warning.

**L5. Shutdown timeout log не содержит диагностики о стадии и потерянных данных** (`agent.py:232-236`)

```python
except asyncio.TimeoutError:
    LOGGER.error("Shutdown callback timed out after %ss for room=%s",
        SHUTDOWN_TIMEOUT_SECONDS, self.ctx.room.name)
```

Не указывает, на какой стадии pipeline timeout: `stop_realtime`, `generate_summary`, или `post_summary`. Не логирует accumulated transcript length. При post-mortem невозможно определить масштаб потери данных.

**Fix:** Добавить `LOGGER.info("shutdown stage: %s", stage)` перед каждым шагом pipeline, или использовать instance variable `self._shutdown_stage` и логировать в timeout handler.

### Итого по severity

| Severity | Count |
|----------|-------|
| HIGH     | 0     |
| MEDIUM   | 4     |
| LOW      | 5     |
| **Total**| **9** |

### Новые vs переходящие issues

| Issue | Статус |
|-------|--------|
| M1 | Продолжение частично-исправленного R#2 H1 (OpenAI timeout fixed, post_summary timeout — нет) |
| M2 | **Новый** — gap в test coverage для connection error retry |
| M3 | **Новый** — spec не обновлён после nullable migration |
| M4 | **Новый** — observability noise |
| L1 | **Новый** — missing test |
| L2 | **Новый** — wasted Sidekiq work |
| L3 | Переходящий: R#1 L1 → R#2 L6 → R#3 L3 |
| L4 | **Новый** — env var validation |
| L5 | **Новый** — observability gap |

### Сравнение с предыдущими ревью

| Метрика | T025 R#1 | T025 R#2 | T025 R#3 | T026 R#1 | T026 R#2 | T027 R#1 | T027 R#2 | **T027 R#3** |
|---------|----------|----------|----------|----------|----------|----------|----------|--------------|
| HIGH    | 3        | 2        | 1        | 2        | 0        | 1        | 1        | **0**        |
| MEDIUM  | 5        | 3        | 5        | 4        | 3        | 3        | 1        | **4**        |
| LOW     | 2        | 4        | 2        | 3        | 3        | 3        | 6        | **5**        |
| Total   | 10       | 9        | 8        | 9        | 6        | 7        | 8        | **9**        |

**Стало ли хуже после фиксов Review #2?** Нет, стало **качественно значительно лучше**:

- **Первый раз 0 HIGH** за всю историю ревью S03 Python agent (8 ревью суммарно). Все критические data-loss сценарии (transient OpenAI failures, timeout budget, transcript-only fallback) были поэтапно закрыты через R#1→R#2→R#3.
- M1 (post_summary timeout) — остаточный артефакт R#2 H1, а не новый баг. Severity снизилась с HIGH до MEDIUM т.к. требует комбинации нескольких сбоев.
- M2-M4 и L1-L5 — это test coverage gaps, spec consistency, observability, minor code hygiene. Профиль сместился от "потеря данных при реалистичных сценариях" к "missing tests + observability + spec hygiene".
- Единственный трёхкратный переходящий issue: L3 (AC text inconsistency "3 vs 4 attempts") — cosmetic, не влияет на поведение.
