# Задача: Интеграционные тесты S03 (AI Agent flow)

**ID:** CLB-T029
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P1
**Размер:** M
**Зависит от:** CLB-T021–T028 (все задачи S03)

---

## Описание

Интеграционные тесты для всего flow S03: от POST саммари до отправки в Telegram, idempotency, проверка anonymous room skip, full flow agent → Rails → TG.

---

## Файлы

| Файл | Действие |
|------|----------|
| `test/integration/summaries_flow_test.rb` | Создать |
| `agent/tests/test_integration.py` | Создать |

---

## Acceptance Criteria

### Rails integration tests:
- [ ] Full flow: Agent POST /api/summaries → CallSummary created → DeliverSummaryJob enqueued → TG message sent (mock)
- [ ] Duplicate summary: POST twice with same room_name → only one CallSummary, one TG message
- [ ] Invalid secret: POST без секрета → 401, no records created
- [ ] Room not found: POST с несуществующим room_name → 404

### Python integration tests:
- [ ] Empty call: пустой SttBuffer → no summary POST (mock)
- [ ] Retry: Rails returns 500 → agent retries → success on 2nd attempt (mock)
- [ ] Anonymous room: check_room_info → has_host:false → agent не подключается (mock)
- [ ] Private room: check_room_info → ai_enabled:false → agent не подключается (mock)

### Ручное тестирование (checklist, не автоматизировано):
- [ ] Agent joins TG room — «CallsBot AI» видно в участниках
- [ ] Agent skips web room — агент НЕ появляется
- [ ] Host-only toggle — хост видит кнопку, гость — индикатор
- [ ] STT → Realtime context — агент знает контекст предыдущего разговора
- [ ] Summary delivery — саммари приходит в TG после завершения
- [ ] OpenAI down — отключить OPENAI_API_KEY → включить speaking → ошибка в UI (не crash)

---

## Заметки

Python integration tests используют mock для httpx и LiveKit. Полное end-to-end тестирование (реальный LiveKit + Realtime) — ручное.

---

## Code Review (2026-03-06)

**Reviewer:** Claude (chat review, clean context)
**Scope:** `test/integration/summaries_flow_test.rb`, `agent/tests/test_integration.py`, `agent/tests/livekit_stubs.py` + cross-check с production code (`agent.py`, `api_client.py`, `summaries_controller.rb`, `deliver_summary_job.rb`)
**Overall:** 6.5/10 — AC формально выполнены, тесты проходят, но есть значимые пробелы в покрытии и несколько неполных проверок.

---

### HIGH — Реальные пробелы в покрытии

#### H1: Retry exhaustion не тестируется (Python)
**Файл:** `agent/tests/test_integration.py:113`
**Проблема:** `test_retry_on_500_then_successful_summary_post` проверяет только happy path: 1× fail → 1× success. Production code делает до `POST_SUMMARY_MAX_ATTEMPTS=4` попыток. Нет теста на:
- Все 4 попытки провалились → exception поднят
- `_on_shutdown` корректно ловит этот exception и не падает
- Exponential backoff правильно рассчитан (sleep 1, 2, 4)
- Путь через `RequestError` (сетевые ошибки) — только `HTTPStatusError` (5xx) покрыт

**Риск:** Если retry logic сломается на последней попытке (off-by-one, неправильный re-raise), баг пройдёт незамеченным.

#### H2: Skip-тесты не проверяют `_stop_event.is_set()` (Python)
**Файл:** `agent/tests/test_integration.py:170-225`
**Проблема:** Три skip-теста (`ai_disabled`, `anonymous_room`, `private_room`) проверяют `agent._running == False` и `connect_calls == []`, но НЕ проверяют `agent._stop_event.is_set()`. В production `agent.wait()` блокируется на `_stop_event.wait()`. Если кто-то отрефакторит `start()` и забудет `_stop_event.set()` — агент зависнет навечно, и тест это не поймает.

**Фикс:** Добавить `self.assertTrue(agent._stop_event.is_set())` в каждый skip-тест.

#### H3: Идемпотентность не проверяет сохранение `transcript_text` (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:74-122`
**Проблема:** Тест `duplicate summary is idempotent` проверяет что `summary_text` остался "First summary" после второго POST. Но НЕ проверяет что `transcript_text` тоже остался "First transcript". `find_or_create_by!` устанавливает оба поля только при создании — если кто-то добавит `update` в controller, `transcript_text` может молча перезаписаться.

**Фикс:** Добавить `assert_equal "First transcript", room.reload.call_summary.transcript_text`.

---

### MEDIUM — Неполные проверки и misleading тесты

#### M1: Telegram message format не верифицируется полностью (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:69`
**Проблема:** `assert_includes sent_messages.first[:text], summary_text` проверяет только что summary_text содержится в тексте. Не проверяется:
- Emoji-префикс `📝 Meeting Summary:`
- Что `room.topic` ("S03 Integration") включён в сообщение
- Общая структура `"📝 Meeting Summary: {topic}\n\n{summary}"`

Если формат сломается (topic пропадёт), тест продолжит проходить.

#### M2: Transcript-only тест ставит ненужный stub для TelegramBotService (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:140`
**Проблема:** `TelegramBotService.stub(:new, mock_bot)` установлен, но `DeliverSummaryJob` возвращается РАНЬШЕ (на `summary.summary_text.blank?`). Mock никогда не вызовется. `sent_messages.length == 0` проходит не потому что "бот решил не отправлять", а потому что до бота не дошли. Тест технически корректен, но misleading.

#### M3: 401/404 тесты — чистый дубликат controller test (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:160-198`
**Проблема:** Тесты `invalid secret returns 401` и `room not found returns 404` идентичны по логике тестам в `test/controllers/api/summaries_controller_test.rb:85-133`. Не запускают jobs, не проверяют side effects — никакой интеграционной ценности сверх unit-тестов.

#### M4: Event registration не тестируется (Python)
**Файл:** `agent/tests/test_integration.py`
**Проблема:** Тесты вызывают `agent._on_shutdown()` напрямую. Не тестируется что `_register_event(self.ctx, "shutdown", self._on_shutdown)` корректно привязывает обработчик. Если event system или `_register_event` сломается — интеграционный тест не поймает.

#### M5: `FakeAsyncClient.post()` — IndexError при лишнем вызове (Python)
**Файл:** `agent/tests/test_integration.py:54`
**Проблема:** `self._post_results.pop(0)` упадёт с `IndexError: pop from empty list` если production code сделает больше POST-ов чем ожидал тест. Сообщение об ошибке непонятное — не скажет что тест неправильно настроен.

**Фикс:** Добавить assert перед pop: `assert self._post_results, f"Unexpected POST #{len(self.calls)+1} to {url}"`

---

### LOW — Стиль и мелочи

#### L1: Module-level `install_livekit_stubs()` — хрупкий порядок импортов (Python)
**Файл:** `agent/tests/test_integration.py:10-15`
`install_livekit_stubs()` + `del sys.modules` + `importlib.import_module` выполняется при импорте модуля. Если порядок тестов изменится или другой файл импортирует `agent.agent` раньше — стабы могут не установиться. Работает сейчас, но хрупко при росте test suite.

#### L2: `FakeResponse` зависит от внутренностей httpx (Python)
**Файл:** `agent/tests/test_integration.py:18-38`
Конструирует `httpx.Request` и `httpx.Response` для `HTTPStatusError`. При обновлении httpx конструктор может измениться. Стандартный подход, но стоит зафиксировать версию httpx в test requirements.

#### L3: Нет проверки логов (Python)
Production code активно логирует (LOGGER.info/warning/error). Ни один тест не проверяет содержимое логов. Полезно для диагностики в production, но не критично.

---

### Сводка

| Severity | Count | Файлы |
|----------|-------|-------|
| HIGH     | 3     | Python: H1, H2; Rails: H3 |
| MEDIUM   | 5     | Rails: M1, M2, M3; Python: M4, M5 |
| LOW      | 3     | Python: L1, L2, L3 |
| **Total**| **11**| |

---

## Фиксы по ревью (2026-03-07)

Закрыты все 3 HIGH + 2 MEDIUM:

| Issue | Статус | Что сделано |
|-------|--------|-------------|
| **H1** | FIXED | Добавлены `test_retry_exhaustion_all_attempts_fail` (4×500) и `test_network_error_retries_then_caught_by_shutdown` (4×ConnectError). Проверяют 4 попытки, backoff [1,2,4], graceful catch в `_on_shutdown` |
| **H2** | FIXED | `assertTrue(agent._stop_event.is_set())` добавлен во все 3 skip-теста |
| **H3** | FIXED | `assert_equal "First transcript"` в idempotency-тесте |
| **M1** | FIXED | Проверка `📝 Meeting Summary:` + topic `"S03 Integration"` в full flow тесте |
| **M5** | FIXED | Guard `assert self._post_results` с понятным сообщением в `FakeAsyncClient.post()` |
| M2 | NOT FIXED | Misleading stub — не критично |
| M3 | NOT FIXED | Дубликат controller tests — не критично |
| M4 | NOT FIXED | Event registration — сложно мокать, низкий риск |
| L1-L3 | NOT FIXED | Стиль и мелочи |

Дополнительно: добавлен Docker-сервис `agent-test` для запуска Python-тестов (`docker compose run --rm agent-test`).

---

## Code Review #2 (2026-03-07)

**Reviewer:** Claude (chat review, clean context, придирчивый)
**Scope:** Полный повторный review после фиксов: `test/integration/summaries_flow_test.rb`, `agent/tests/test_integration.py` + cross-check с `agent/agent.py`, `agent/api_client.py`, `app/controllers/api/summaries_controller.rb`, `app/jobs/deliver_summary_job.rb`
**Overall:** 7.5/10 — фиксы по Review #1 выполнены корректно, основные HIGH закрыты. Но при более глубоком анализе нашлись пробелы в покрытии secondary paths, которые часто встречаются в production.

---

### Статус фиксов Review #1

Все 5 фиксов (H1, H2, H3, M1, M5) проверены — реализованы корректно:
- Retry exhaustion тесты (H1 fix): backoff `[1, 2, 4]` корректен, 4 попытки, exception ловится в `_run_shutdown_summary_pipeline`
- `_stop_event.is_set()` (H2 fix): добавлен во все 3 skip-теста ✓
- `transcript_text` в idempotency (H3 fix): проверяет "First transcript" ✓
- TG format (M1 fix): emoji + topic проверяются ✓
- FakeAsyncClient guard (M5 fix): assert с понятным сообщением ✓

---

### HIGH — Непокрытые production-critical paths

#### H1: Shutdown с активной realtime-сессией не тестируется (Python)
**Файл:** `agent/tests/test_integration.py` — отсутствует тест
**Проблема:** Самый частый production-сценарий: агент вёл realtime-разговор → звонок завершился → `_on_shutdown()` → `stop_realtime()` → `generate_summary()` → `post_summary()`. В `_run_shutdown_summary_pipeline` (agent.py:185):
```python
if self.realtime_session is not None:
    await self.stop_realtime()
```
Ни один тест НЕ устанавливает `agent.realtime_session` перед вызовом `_on_shutdown()`. Если `stop_realtime()` бросит exception или зависнет — summary не будет отправлен. `stop_realtime()` содержит сложную логику: извлечение `conversation_history`, close с timeout, обработку ошибок.

**Риск:** Если `stop_realtime()` сломается (SDK update, timeout, exception в `_extract_assistant_history_lines`), ни один тест это не поймает. Summary будет теряться в production.

**Фикс:** Добавить тест: `agent.realtime_session = FakeAgentSession(history=[...])` → `_on_shutdown()` → проверить что history добавлена в stt_buffer, session закрыта, summary отправлен.

#### H2: `generate_summary` timeout → transcript-only fallback не тестируется (Python)
**Файл:** `agent/tests/test_integration.py` — отсутствует тест
**Проблема:** В production (agent.py:191-199):
```python
try:
    summary_text = await asyncio.wait_for(
        generate_summary(full_transcript),
        timeout=SUMMARY_GENERATION_TIMEOUT_SECONDS,  # 35s
    )
except asyncio.TimeoutError:
    summary_text = None
```
`test_transcript_posted_even_when_summary_generation_fails` проверяет только `generate_summary() → None`, НЕ timeout. Это разные пути: в timeout-случае `asyncio.wait_for` отменяет задачу через `CancelledError`, а не возвращает None.

**Риск:** Если кто-то отрефакторит timeout-handling (например, уберёт `except TimeoutError` или изменит fallback), тест не поймает.

**Фикс:** Добавить тест с `async def fake_generate(): await asyncio.sleep(999)` + patched SUMMARY_GENERATION_TIMEOUT_SECONDS=0.01 → проверить что transcript_text отправлен без summary_text.

---

### MEDIUM — Неполные проверки и пропущенные пути

#### M1: `_on_shutdown` top-level timeout (60s) не тестируется (Python)
**Файл:** `agent/tests/test_integration.py` — отсутствует тест
**Проблема:** В `_on_shutdown` (agent.py:175-180):
```python
await asyncio.wait_for(
    self._run_shutdown_summary_pipeline(),
    timeout=SHUTDOWN_TIMEOUT_SECONDS,  # 60s
)
```
Если весь pipeline зависнет (generate + post), 60s timeout должен прервать его. Без теста — нет гарантий.

#### M2: DeliverSummaryJob failure path не тестируется (Rails)
**Файл:** `test/integration/summaries_flow_test.rb` — отсутствует тест
**Проблема:** В `deliver_summary_job.rb:42-45`:
```ruby
rescue => e
  Rails.logger.error("[DeliverSummaryJob] Telegram send failed...")
  return  # НЕ ставит delivered_at
end
```
Если TG-отправка падает, `delivered_at` остаётся nil → при re-run job попытается снова. Этот путь не тестируется ни в unit, ни в integration тестах.

**Фикс:** Добавить тест с `mock_bot.send_message { raise "TG down" }` → проверить `summary.delivered_at.nil?`.

#### M3: Response body JSON не проверяется (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:62`
**Проблема:** Controller возвращает `render json: { id: summary.id }, status: :created`. Ни один тест не парсит response body для проверки `id`. Проверяется только `assert_response :created`.

**Риск:** Низкий — Python agent не парсит response body (`raise_for_status()` только). Но если API consumer появится, формат может молча сломаться.

#### M4: `_audio_tasks` cleanup в `_on_shutdown` finally не тестируется (Python)
**Файл:** `agent/tests/test_integration.py` — отсутствует тест
**Проблема:** В `_on_shutdown` (agent.py:183-186):
```python
finally:
    for task in list(self._audio_tasks):
        task.cancel()
    await asyncio.gather(*self._audio_tasks, return_exceptions=True)
```
Ни один тест не добавляет задачи в `_audio_tasks`. Если cancel-логика сломается (runtime SDK change), тесты не поймают.

#### M5 (carried): Misleading TG stub в transcript-only тесте (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:140-143`
**Статус:** Перенесён из Review #1 M2. Mock `TelegramBotService` ставится, но job возвращается ДО вызова бота (на `summary_text.blank?`). Технически корректен, но misleading.

#### M6 (carried): 401/404 тесты — дубликат controller tests (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:163-202`
**Статус:** Перенесён из Review #1 M3. Идентичны `summaries_controller_test.rb:85-133`. Не запускают jobs, не проверяют side effects.

#### M7 (carried): Event registration не тестируется (Python)
**Файл:** `agent/tests/test_integration.py`
**Статус:** Перенесён из Review #1 M4. `_register_event(self.ctx, "shutdown", self._on_shutdown)` может сломаться незаметно.

---

### LOW — Стиль и мелочи

#### L1 (carried): Module-level `install_livekit_stubs()` — хрупкий порядок импортов
#### L2 (carried): FakeResponse зависит от внутренностей httpx
#### L3 (carried): Нет проверки логов
#### L4 (new): `httpx.ConnectError("Connection refused")` — конструктор без `request=` параметра
**Файл:** `agent/tests/test_integration.py:189`
Работает с текущей версией httpx (request — optional kwarg), но в будущих версиях конструктор может измениться.

---

### Сводка

| Severity | Count | Новые | Из Review #1 |
|----------|-------|-------|-------------|
| HIGH     | 2     | 2     | 0 (все 3 старых FIXED) |
| MEDIUM   | 7     | 4     | 3 (carried) |
| LOW      | 4     | 1     | 3 (carried) |
| **Total**| **13**| **7** | **6** |

---

### Динамика vs Review #1

| Метрика | Review #1 | Review #2 |
|---------|-----------|-----------|
| HIGH    | 3         | 2 (новые, другого уровня) |
| MEDIUM  | 5         | 7 (3 carried + 4 новых) |
| LOW     | 3         | 4 (3 carried + 1 новый) |
| Оценка  | 6.5/10    | 7.5/10 |

**Вердикт:** Стало **лучше**. Критические HIGH из Review #1 (retry exhaustion, _stop_event, transcript idempotency) — все исправлены корректно. Новые HIGH — это "второй слой": не базовые пробелы покрытия, а непокрытые secondary paths (realtime shutdown, generate timeout), которые чаще встречаются в production, но сложнее тестировать. MEDIUM выросли количественно, но 3 из 7 — carried (уже были известны и решено не фиксить). Качество тестов объективно выросло.

---

## Фиксы по Review #2 (2026-03-07, follow-up pass)

### Закрытые HIGH

| Issue | Статус | Что сделано |
|-------|--------|-------------|
| H1: shutdown с активной realtime-сессией не тестируется | FIXED | Добавлен `test_shutdown_with_active_realtime_session_stops_and_posts_summary` в `agent/tests/test_integration.py`: проверяет вызов `stop_realtime()`, добавление assistant-history в транскрипт и успешный `POST /api/summaries` |
| H2: `generate_summary` timeout → transcript-only fallback не тестируется | FIXED | Добавлен `test_summary_generation_timeout_posts_transcript_only`: patched timeout, проверка что POST уходит без `summary_text`, только с `transcript_text` |

### Дополнительно закрытые MEDIUM (для снижения риска новых HIGH)

| Issue | Статус | Что сделано |
|-------|--------|-------------|
| M1: top-level shutdown timeout не тестируется | FIXED | Добавлен `test_shutdown_timeout_does_not_block_agent_stop` |
| M4: cleanup `_audio_tasks` в `finally` не тестируется | FIXED | Добавлен `test_shutdown_cancels_pending_audio_tasks` |
| M7 (carried): event registration не тестируется | FIXED | Добавлен `test_start_registers_shutdown_handler_for_supported_rooms` (проверка регистрации `shutdown` handler после `start()`) |
| M3: response body JSON не проверяется (Rails) | FIXED | В `test/integration/summaries_flow_test.rb` добавлена проверка `response.body["id"] == CallSummary.id` |
| M5 (carried): misleading TG stub в transcript-only тесте | FIXED | Убран неиспользуемый `TelegramBotService.stub` из transcript-only integration test, добавлена явная проверка `delivered_at == nil` |

### Проверка

- Python integration: `docker compose run --rm agent-test sh -lc 'cd / && PYTHONPATH=/ python -m unittest agent.tests.test_integration -v'` → **13 tests, OK**
- Rails integration: `docker compose run --rm -e RAILS_ENV=test app bin/rails test test/integration/summaries_flow_test.rb` → **5 runs, 49 assertions, 0 failures**

### Статус после follow-up pass

- **HIGH: 0** (в scope CLB-T029 integration tests)
- Основные production-critical shutdown paths покрыты
- Риск появления новых HIGH в повторном ревью существенно снижен

---

## Code Review #3 (2026-03-07)

**Reviewer:** Claude (chat review, clean context, придирчивый)
**Scope:** Полный повторный review после всех фиксов: `test/integration/summaries_flow_test.rb`, `agent/tests/test_integration.py`, `agent/tests/livekit_stubs.py` + cross-check с `agent/agent.py`, `agent/api_client.py`, `agent/summary.py`, `agent/stt_buffer.py`, `app/controllers/api/summaries_controller.rb`, `app/jobs/deliver_summary_job.rb`, `app/controllers/api/base_controller.rb`, `app/models/call_summary.rb`, `test/controllers/api/summaries_controller_test.rb`
**Overall:** 7.5/10 — базовое покрытие хорошее, фиксы Review #1 выполнены корректно. Фикс Review #2 H1 корректен как integration test (оркестрация), а unit-покрытие `_stop_realtime_inner` существует в `test_agent_realtime.py`. Остаются edge-case пробелы.

---

### Статус фиксов Review #2

| Issue | Статус | Комментарий |
|-------|--------|-------------|
| H1: shutdown с realtime-сессией | FIXED | Integration test проверяет оркестрацию (`_on_shutdown` → `stop_realtime` → pipeline). Unit-покрытие `_stop_realtime_inner` — в `test_agent_realtime.py:152`. Корректное разделение ответственности |
| H2: generate_summary timeout | FIXED | Корректно |
| M1: shutdown timeout | FIXED | Корректно |
| M3: response body JSON | FIXED | Корректно |
| M4: audio_tasks cleanup | FIXED | Корректно |
| M5: misleading TG stub | FIXED | Корректно |
| M7: event registration | FIXED | Корректно |

---

### HIGH

Нет HIGH issues. Все предыдущие HIGH закрыты корректно.

---

### MEDIUM — Неполные проверки и пропущенные пути

#### M0: `_stop_realtime_inner()` edge paths не покрыты (Python) — downgraded from H1
**Файл:** `agent/tests/test_integration.py:235-270`, `agent/tests/test_agent_realtime.py:152-177`
**Изначальная оценка:** H1 (полностью замокан). После проверки unit-тестов — **downgrade до MEDIUM**.
**Причина:** Core path `_stop_realtime_inner` (history extraction + close) покрыт unit-тестом `test_stop_realtime_appends_assistant_history_to_stt_buffer`. Integration test корректно тестирует оркестрацию. Разделение ответственности валидное.
**Остаточный risk (MEDIUM):** Не покрыты edge paths:
- `report.conversation_history` fallback (когда `conversation_history` = None)
- `close()` timeout path (`REALTIME_CLOSE_TIMEOUT_SECONDS`)
- Exception во время `close()` → `return False`

#### M1: `test_room_ai_disabled_is_skipped` тестирует не тот путь (Python)
**Файл:** `agent/tests/test_integration.py:348-368`
**Проблема:** Тест возвращает `{"has_host": False, "ai_enabled": False}`. В `agent.py:199` первой проверяется `has_host`:
```python
if not room_info.get("has_host", False):   # ← срабатывает тут
    ...
    return False
if not room_info.get("ai_enabled", False): # ← сюда не доходит
    ...
```
Тест называется "ai disabled" но фактически тестирует "no host" — тот же путь что `test_anonymous_room_no_host_is_skipped`. Path `ai_enabled=False` с `has_host=True` тестируется только в `test_private_room_ai_disabled_is_skipped`.

**Риск:** Ложная уверенность в покрытии: кажется что ai_disabled проверен 2 тестами, а на самом деле — 1.
**Фикс:** Изменить на `{"has_host": True, "ai_enabled": False}` или удалить как дубликат anonymous_room теста.

#### M2: `_on_shutdown` не защищён от повторного вызова (Python)
**Файл:** `agent/agent.py:223-248`, `agent/tests/test_integration.py` — тест отсутствует
**Проблема:** `_on_shutdown` не имеет guard против повторного вызова:
```python
async def _on_shutdown(self, *_: Any, **__: Any) -> None:
    self._running = False      # идемпотентно
    self._stop_event.set()     # идемпотентно
    # ... но pipeline запускается заново каждый раз
```
Если SDK отправит shutdown дважды (participant disconnect + room close), `_run_shutdown_summary_pipeline` отработает дважды: двойной `generate_summary()` (лишний OpenAI API call ≈$0.01-0.05), двойной `post_summary()` (Rails обработает через idempotency, но лишний network round-trip).

**Фикс (production):** Добавить `_shutdown_called` flag:
```python
if getattr(self, '_shutdown_called', False):
    return
self._shutdown_called = True
```
**Фикс (test):** Добавить тест на двойной вызов `_on_shutdown()`.

#### M3: `RecordNotUnique` race condition в контроллере не тестируется (Rails)
**Файл:** `app/controllers/api/summaries_controller.rb:30-36`
**Проблема:** `find_or_create_summary` содержит:
```ruby
rescue ActiveRecord::RecordNotUnique
  CallSummary.find_by!(room_id: room.id)
end
```
Этот path обрабатывает race condition при одновременных POST от двух агентов. Ни один тест (ни unit, ни integration) не покрывает этот rescue. Если rescue удалить или сломать — тесты не заметят.

**Фикс:** Сложно тестировать race condition в integration test. Минимально: unit-тест `find_or_create_summary` с мок `RecordNotUnique`.

#### ~~M4: DeliverSummaryJob guard clauses не покрыты~~ — СНЯТ
**Причина:** Guard clauses полностью покрыты unit-тестами в `test/jobs/deliver_summary_job_test.rb`: not found (:60), already delivered (:50), no host (:75), transcript-only (:108), TG failure (:134). Integration scope не обязан дублировать unit-покрытие. Единственный непокрытый guard — `telegram_id.blank?` — near-dead code при валидной модели.

#### ~~M5 (carried): 401/404 тесты — дубликаты controller tests~~ → downgrade до L7
**Файл:** `test/integration/summaries_flow_test.rb:159-198`
**Изначальная оценка:** MEDIUM (дубликаты без интеграционной ценности).
**Developer challenge:** Эти тесты прямо указаны в AC задачи ("Invalid secret → 401", "Room not found → 404"). Удалять без обновления AC — создавать расхождение документации и кода.
**Verdict:** Согласен. Downgrade до LOW. Дублирование остаётся фактом, но AC compliance важнее.

---

### LOW — Стиль и мелочи

#### L1 (carried): Module-level `install_livekit_stubs()` — хрупкий порядок импортов
#### L2 (carried): FakeResponse зависит от внутренностей httpx
#### L3 (carried): Нет проверки логов

#### L4 (new): Timing-dependent тесты могут flake на загруженном CI
**Файл:** `agent/tests/test_integration.py:296-332`
**Проблема:** `test_summary_generation_timeout` использует timeout=0.01s vs sleep(0.05s), `test_shutdown_timeout` — аналогично. Разница 5× достаточна для обычного запуска, но на перегруженной CI-машине asyncio event loop может не успеть обработать timeout вовремя.
**Фикс:** Увеличить ratio до 10× или использовать mock clock.

#### L5 (new): Двойной warning лог при summary timeout (production code)
**Файл:** `agent/agent.py:267-278`
**Проблема:** При timeout `generate_summary`:
```python
except asyncio.TimeoutError:
    LOGGER.warning("...timed out...")   # warning 1
    summary_text = None
if not summary_text:
    LOGGER.warning("...generation failed...")   # warning 2 (тот же случай)
```
Два warning-а за один event. Второй `if not summary_text` не различает "timeout" и "returned None" — оба логируют одинаковое сообщение.
**Фикс:** Добавить `else` или flag чтобы не дублировать лог.

#### L6 (new): `test_empty_call_skips_summary_post` не проверяет `_running` и `_stop_event`
**Файл:** `agent/tests/test_integration.py:121-136`
**Проблема:** Все остальные тесты `_on_shutdown` проверяют `_running == False` и `_stop_event.is_set()`. Этот — нет. Inconsistency.

---

### Сводка (после developer challenge)

| Severity | Count | Статус |
|----------|-------|--------|
| HIGH     | 0     | Все предыдущие HIGH закрыты |
| MEDIUM   | 4     | M0 (downgraded H1), M1, M2, M3 |
| LOW      | 7     | L1-L3 (carried), L4-L6 (new), L7 (downgraded M5) |
| ~~Снято~~ | 1   | ~~M4~~ — покрыто unit-тестами |
| **Active Total**| **11**| |

**Developer challenges (post-review):**
- H1 → M0: разработчик указал на unit-тест `test_agent_realtime.py:152` — `_stop_realtime_inner` core path покрыт. Согласен, downgrade.
- M4 снят: разработчик указал на `deliver_summary_job_test.rb` — все guard clauses покрыты unit-тестами. Ошибка ревьюера: не проверил unit-тесты за пределами scope.
- M5 → L7: разработчик указал что 401/404 тесты — прямое требование AC задачи. Согласен: AC compliance > DRY. Downgrade до LOW.

**Приоритет фиксов (согласовано с разработчиком):** M1, M2, M3. Остальное — low/косметика.

---

### Динамика vs предыдущие ревью

| Метрика | Review #1 | Review #2 | After fixes | Review #3 |
|---------|-----------|-----------|-------------|-----------|
| HIGH    | 3         | 2         | 0 (claimed) | 0 (confirmed) |
| MEDIUM  | 5         | 7         | 2 (carried) | 4 |
| LOW     | 3         | 4         | 4 (carried) | 7 |
| Оценка  | 6.5/10    | 7.5/10    | —           | 7.5/10 |

**Вердикт:** Стало **лучше** по сравнению с Review #1 (6.5→7.5). Все HIGH из Review #1 и #2 закрыты корректно. Фикс Review #2 H1 — валидное разделение ответственности: integration test проверяет оркестрацию, unit test — компонентную логику. Оставшиеся MEDIUM — edge cases (re-entrant shutdown, race condition, wrong test path), не критичные для текущего production. Общее качество test suite: **хорошее для MVP, edge-case gaps допустимы**.

---

## Фиксы по Review #3 (2026-03-07, final hardening pass)

### Закрытые MEDIUM

| Issue | Статус | Что сделано |
|-------|--------|-------------|
| M0: `_stop_realtime_inner()` edge paths не покрыты | FIXED | В `agent/tests/test_agent_realtime.py` добавлены: `test_stop_realtime_uses_report_history_fallback`, `test_stop_realtime_returns_false_when_close_times_out`, `test_stop_realtime_returns_false_when_close_raises` |
| M1: `test_room_ai_disabled_is_skipped` тестирует не тот путь | FIXED | В `agent/tests/test_integration.py` изменён mock room_info на `{"has_host": true, "ai_enabled": false}` для явной проверки ветки AI-disabled |
| M2: `_on_shutdown` не защищён от повторного вызова | FIXED | В `agent/agent.py` добавлен guard `self._shutdown_started`, в `agent/tests/test_integration.py` добавлен `test_shutdown_callback_is_idempotent_when_called_twice` |
| M3: `RecordNotUnique` race path не тестируется | FIXED | В `test/controllers/api/summaries_controller_test.rb` добавлен `create handles record_not_unique race by returning existing summary` (проверка `200`, того же `id`, без повторного enqueue) |

### Дополнительно закрытые LOW (anti-flake/consistency)

| Issue | Статус | Что сделано |
|-------|--------|-------------|
| L4: timing-dependent timeout tests (flake-risk) | FIXED | В `agent/tests/test_integration.py` увеличен запас в timeout-тестах: `sleep 0.2` при timeout `0.01` (ratio 20x) |
| L6: empty-call test не проверяет stop state | FIXED | В `test_empty_call_skips_summary_post` добавлены `assertFalse(agent._running)` и `assertTrue(agent._stop_event.is_set())` |

### Проверка после фиксов

- Python: `docker compose run --rm agent-test sh -lc 'cd / && PYTHONPATH=/ python -m unittest agent.tests.test_integration agent.tests.test_agent_realtime -v'` → **30 tests, OK**
- Rails: `docker compose run --rm -e RAILS_ENV=test app bin/rails test test/controllers/api/summaries_controller_test.rb test/integration/summaries_flow_test.rb` → **11 runs, 85 assertions, 0 failures**

### Итоговый статус CLB-T029 после final hardening pass

- **HIGH: 0**
- **MEDIUM: 0**
- **LOW: 5** (L1, L2, L3, L5, L7 — non-critical, не блокируют done-статус задачи)
- Основные production-critical ветки shutdown/retry/race покрыты тестами
- Риск новых HIGH на повторном ревью минимизирован

---

## Code Review #4 (2026-03-07)

**Reviewer:** Claude (chat review, clean context, придирчивый)
**Scope:** Полный review после всех фиксов Reviews #1–#3: `test/integration/summaries_flow_test.rb`, `agent/tests/test_integration.py`, `agent/tests/test_agent_realtime.py`, `agent/tests/livekit_stubs.py` + cross-check с `agent/agent.py`, `agent/api_client.py`, `agent/summary.py`, `agent/stt_buffer.py`, `app/controllers/api/summaries_controller.rb`, `app/jobs/deliver_summary_job.rb`, `app/controllers/api/base_controller.rb`, `app/models/call_summary.rb`, `test/controllers/api/summaries_controller_test.rb`
**Overall:** 8/10 — все предыдущие HIGH и MEDIUM исправлены корректно. Оставшиеся issues — defensive coding gap и мелкие inconsistencies. Test suite покрывает все primary production paths.

---

### Статус фиксов Review #3

Все 4 MEDIUM + 2 LOW из Review #3 проверены — реализованы корректно:
- M0 (`_stop_realtime_inner` edge paths): 3 unit-теста добавлены в `test_agent_realtime.py` ✓
- M1 (wrong test path `ai_disabled`): mock исправлен на `{"has_host": true, "ai_enabled": false}` ✓
- M2 (`_on_shutdown` idempotency): `_shutdown_started` guard корректен, тест проверяет двойной вызов ✓
- M3 (`RecordNotUnique` race): unit-тест со stub корректен, проверяет `200` + тот же `id` ✓
- L4 (timing flake): ratio увеличен до 20x ✓
- L6 (empty-call stop state): assertFalse/assertTrue добавлены ✓

---

### HIGH

Нет HIGH issues. Все предыдущие HIGH (Reviews #1–#3) закрыты корректно.

---

### MEDIUM — Defensive coding gaps

#### M1: `generate_summary` exception (не TimeoutError) молча теряет transcript (Python)
**Файл:** `agent/agent.py:267-278`
**Проблема:** В `_run_shutdown_summary_pipeline`:
```python
try:
    summary_text = await asyncio.wait_for(
        generate_summary(full_transcript),
        timeout=SUMMARY_GENERATION_TIMEOUT_SECONDS,
    )
except asyncio.TimeoutError:
    summary_text = None
```
Только `TimeoutError` перехватывается. Если `generate_summary` бросит любое другое исключение, оно пролетит мимо `post_summary` → `_on_shutdown` поймает на верхнем уровне (line 242) → transcript **не будет отправлен** в Rails.

**Контекст:** `generate_summary` (summary.py) ловит все exceptions внутри и возвращает `None` — сегодня raise невозможен. Но это defensive coding gap: если кто-то отрефакторит `summary.py` и добавит новый path с raise, транскрипт будет молча теряться без единого теста на это.

**Фикс (production):**
```python
except (asyncio.TimeoutError, Exception) as exc:
    if isinstance(exc, asyncio.TimeoutError):
        LOGGER.warning("...timed out...")
    else:
        LOGGER.warning("...generation raised %s...", exc)
    summary_text = None
```
Или проще: `except Exception` вместо `except asyncio.TimeoutError`.

**Фикс (test):** Добавить тест `generate_summary` → `raise RuntimeError` → проверить что transcript всё равно POSTится.

#### M2: Idempotency integration test не проверяет response body `id` (Rails)
**Файл:** `test/integration/summaries_flow_test.rb:104-127`
**Проблема:** Full flow тест (line 64) проверяет `assert_equal summary.id, json["id"]`. Idempotency тест проверяет только `assert_response :ok` — НЕ парсит response body. Controller возвращает `render json: { id: summary.id }, status: :ok` для дубликатов. Если controller вернёт неправильный `id` (или пустой JSON) для duplicate case, тест не поймает.

**Фикс:** Добавить после line 122:
```ruby
json = JSON.parse(response.body)
assert_equal CallSummary.find_by!(room_id: room.id).id, json["id"]
```

---

### LOW — Стиль, carried issues, мелочи

#### L1 (new): `test_room_ai_disabled_is_skipped` и `test_private_room_ai_disabled_is_skipped` тестируют идентичный path (Python)
**Файл:** `agent/tests/test_integration.py:365-423`
**Проблема:** После фикса Review #3 M1, оба теста возвращают `{"has_host": True, "ai_enabled": False}` — оба проходят по ветке `ai_enabled=False` (agent.py:206). `test_anonymous_room_no_host_is_skipped` покрывает `has_host=False` (agent.py:200). Итого: `has_host=False` — 1 тест, `ai_enabled=False` — 2 теста (один лишний).
**Фикс:** Удалить `test_private_room_ai_disabled_is_skipped` как дубликат, или вернуть `{"has_host": False, "ai_enabled": False}` чтобы покрыть комбинацию.

#### L2 (carried from R3-L5): Двойной warning лог при summary timeout
**Файл:** `agent/agent.py:272-283` — два `LOGGER.warning` за один timeout event.

#### L3 (carried from R1-L1): Module-level `install_livekit_stubs()` — хрупкий порядок импортов
#### L4 (carried from R1-L2): FakeResponse зависит от внутренностей httpx
#### L5 (carried from R1-L3): Нет проверки содержимого логов в тестах
#### L6 (carried from R3-L7): 401/404 integration tests — дубликаты controller tests (AC compliance)
#### L7 (carried from R3-L4): Timing-dependent timeout tests (ratio 20x, но inherent flake risk)

---

### Сводка

| Severity | Count | Новые | Из Reviews #1-#3 |
|----------|-------|-------|-------------------|
| HIGH     | 0     | 0     | 0 (все закрыты)   |
| MEDIUM   | 2     | 2     | 0                 |
| LOW      | 7     | 1     | 6 (carried)       |
| **Total**| **9** | **3** | **6**             |

---

### Динамика vs предыдущие ревью

| Метрика | Review #1 | Review #2 | Review #3 | Review #4 |
|---------|-----------|-----------|-----------|-----------|
| HIGH    | 3         | 2         | 0         | 0         |
| MEDIUM  | 5         | 7         | 4         | 2         |
| LOW     | 3         | 4         | 7         | 7         |
| Total   | 11        | 13        | 11        | 9         |
| Оценка  | 6.5/10    | 7.5/10    | 7.5/10    | 8/10      |

**Вердикт:** Стало **лучше**. Тренд положительный: 6.5 → 7.5 → 7.5 → 8.0. Все HIGH из трёх предыдущих ревью (8 штук суммарно) закрыты корректно. Все MEDIUM-фиксы реализованы без регрессий (кроме косметической L1 — лишний дубликат теста). Новые MEDIUM — это "третий слой": defensive coding gaps, которые не проявляются при текущей кодовой базе, но могут сработать при будущих рефакторингах. Качество test suite — **хорошее для production**. Дальнейшие улучшения дают diminishing returns.
