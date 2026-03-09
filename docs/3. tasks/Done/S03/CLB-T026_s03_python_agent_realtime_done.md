# Задача: Python Agent — Realtime mode + speaking toggle

**ID:** CLB-T026
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T025 (STT pipeline)

---

## Описание

Добавить в агент Realtime mode: приём data messages для toggle speaking (только от хоста), динамическое создание/уничтожение AgentSession (Realtime), инжект STT-транскрипта в instructions, подтверждение состояния всем участникам.

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/agent.py` | Изменить — добавить Realtime mode, data message handler |

---

## Acceptance Criteria

- [x] Обработка data message `{"type": "set_ai_speaking", "enabled": true/false}`
- [x] Проверка отправителя: host-only (`test-token|roomAdmin`, fallback identity `host_*` для SDK-вариантов без permissions)
- [x] `enabled: true` + нет active session → создать AgentSession (Realtime)
- [x] При создании Realtime session — инжект STT-транскрипта (max 20k chars) в instructions
- [x] System prompt агента соответствует спеке (секция "System prompt агента")
- [x] `enabled: false` + есть active session → graceful close Realtime session
- [x] При закрытии Realtime session — `conversation_history` (ответы агента) извлекается и добавляется в `SttBuffer` (чтобы ответы агента попали в саммари)
- [x] После close — STT продолжает работать (возврат в STT-only mode)
- [x] Подтверждение состояния: data message `{"type": "ai_speaking_state", "enabled": true/false}` всем участникам
- [x] Error handling: если Realtime session не создалась — data message `{"type": "ai_speaking_state", "enabled": false, "error": "AI unavailable, please try again later"}`
- [x] Игнорирование невалидных data messages (не JSON, неизвестный type)
- [x] Игнорирование data messages от не-хостов
- [x] Тесты: enable от хоста → Realtime starts, disable → Realtime stops, enable от гостя → ignored, invalid JSON → ignored, Realtime error → error message sent

---

## Заметки

API для создания/уничтожения AgentSession определяется результатом PoC (T020). Explicit enable/disable (не toggle) предотвращает race condition при одновременных нажатиях.

### Post-production addendum (2026-03-08)

- Добавлена совместимость STT final-event parsing с текущим SDK: поддержка `SpeechEventType.FINAL_TRANSCRIPT`, `final_transcript`, enum-like `.name/.value`.
- Добавлен INFO-лог при приёме toggle-команды: `Received set_ai_speaking enabled=... from participant=...`.

---

## Code Review (2026-03-06)

**Reviewer:** Claude Opus 4.6 (ручной придирчивый ревью)
**Scope:** agent/agent.py, agent/stt_buffer.py, agent/api_client.py, agent/summary.py, agent/tests/test_agent_realtime.py, agent/tests/test_integration.py, agent/tests/test_consume_track.py, agent/tests/livekit_stubs.py
**Статус кода:** Функционально корректный, но есть баги в error-path
**Предыдущие ревью этой фичи:** нет (первый ревью S03 AI agent)

---

### HIGH Severity Issues

#### T026-H1: `stop_realtime` failure — UI зависает без обратной связи

**Файл:** `agent/agent.py:427-431`

**Проблема:**

Когда `stop_realtime()` возвращает `False` (exception при закрытии сессии), `_on_data_received` делает `return` БЕЗ публикации состояния. Пользователь нажал "отключить AI", но UI не получает подтверждения. React-компонент остаётся в состоянии "pending" до 5-секундного таймаута.

Сравни с `start_realtime()` (строки 476-480), который при ошибке ПУБЛИКУЕТ `{enabled: false, error: "AI unavailable"}`. Асимметрия в обработке ошибок.

```python
# Текущий код (строки 427-431):
if self.realtime_session is not None:
    stopped = await self.stop_realtime()
    if not stopped:
        return  # ← UI не получает никакого ответа!
await self._publish_state(enabled=False)
```

**Последствия:**
- UI зависает на 5 секунд (до React timeout)
- Пользователь не знает, произошла ли ошибка
- Нет error message в UI

**Fix:**
```python
if self.realtime_session is not None:
    stopped = await self.stop_realtime()
    if not stopped:
        await self._publish_state(enabled=False, error="Failed to stop AI session")
        return
await self._publish_state(enabled=False)
```

---

#### T026-H2: `stop_realtime` exception — потеря conversation_history + потенциальная zombie-сессия

**Файл:** `agent/agent.py:497-527`

**Проблема:**

Если `close()` бросает exception (строка 503-506), код перескакивает через extraction `conversation_history` (строки 513-519) к `except` блоку (строка 523). Последствия:

1. **Потеря данных:** Ответы AI не попадают в `SttBuffer` → не включаются в итоговое саммари
2. **Zombie-сессия:** `self.realtime_session = None` (в `finally`, строка 527) удаляет ссылку, но если `close()` не завершился, OpenAI Realtime WebSocket может остаться открытым. GC не гарантирует своевременное закрытие → утечка $0.06/мин

```python
try:
    close_method = ...
    if callable(close_method):
        await asyncio.wait_for(...)  # ← может бросить exception

    # Этот код НЕ выполнится при exception в close():
    history = getattr(session, "conversation_history", None)
    for line in _extract_assistant_history_lines(history):
        self.stt_buffer.append(text=line, speaker="CallsBot AI")
    return True
except Exception as error:
    LOGGER.exception(...)
    return False  # ← history потеряна
finally:
    self.realtime_session = None  # ← ссылка удалена, но WebSocket может жить
```

**Fix:** Извлекать history ДО close(), или в отдельном try/except внутри finally:
```python
try:
    # Extract history BEFORE close (SDK may clear it during close)
    history = getattr(session, "conversation_history", None)
    ...
    # Now close
    close_method = ...
    await asyncio.wait_for(...)
except Exception:
    ...
finally:
    # Fallback: try extracting history even on error
    if not history_extracted:
        try:
            history = getattr(session, "conversation_history", None)
            ...
        except Exception:
            pass
    self.realtime_session = None
```

---

### MEDIUM Severity Issues

#### T026-M1: Race condition — concurrent enable/disable через asyncio tasks

**Файл:** `agent/agent.py:379-431`

**Проблема:**

`_on_data_received` проверяет `self.realtime_session` ВНЕ lock, затем вызывает `start_realtime()`/`stop_realtime()` которые берут lock ВНУТРИ. Между проверкой и lock есть `await` points, где другой handler может начать выполняться.

**Сценарий:**
1. Message `enabled: true` → Task A начинает `_on_data_received`, видит `session is None`, вызывает `start_realtime()`
2. `start_realtime()` берёт lock, начинает `await start_method(...)` → yields control
3. Message `enabled: false` → Task B начинает `_on_data_received`, видит `session is None` (ещё не установлена)
4. Task B: условие `if self.realtime_session is not None` → False → публикует `enabled: False`
5. Task A: завершает `start_realtime()`, устанавливает session, публикует `enabled: True`
6. **Результат:** Сессия запущена, последнее состояние `enabled: True`, но хост хотел `enabled: False`

**Mitigation:**
- UI имеет pending state (5 секунд) — быстрые нажатия заблокированы
- Вероятность в реальном использовании низкая

**Fix:** Использовать `_realtime_lock` вокруг всей логики `_on_data_received`, а не только внутри start/stop.

---

#### T026-M2: `_on_data_received` не проверяет `_running` → можно запустить сессию во время shutdown

**Файл:** `agent/agent.py:379`

**Проблема:**

Если data message приходит одновременно с shutdown, `_on_data_received` может вызвать `start_realtime()` и создать новую сессию, пока `_on_shutdown` уже пытается всё закрыть. `_on_shutdown` зовёт `stop_realtime()` (строка 255), но только для `self.realtime_session` на момент входа в shutdown — сессия, созданная ПОСЛЕ, останется zombie.

**Fix:** Добавить проверку в начало `_on_data_received`:
```python
if not self._running:
    return
```

---

#### T026-M3: `stop_realtime` читает history ПОСЛЕ `close()` — SDK может очистить данные

**Файл:** `agent/agent.py:513-516`

**Проблема:**

`conversation_history` читается ПОСЛЕ вызова `close()` (строка 503). Если LiveKit SDK очищает внутреннее состояние при закрытии, history будет `None` или пустой. Код имеет fallback через `report.conversation_history` (строка 515), но это зависит от SDK.

**Последствия:** Ответы AI могут не попасть в итоговое саммари. Пользователь не получит полную картину звонка.

**Fix:** Извлекать history ДО вызова `close()`.

---

#### T026-M4: Тесты — пробелы в покрытии edge cases

**Файл:** `agent/tests/test_agent_realtime.py`

Отсутствуют тесты для:
1. `participant is None` в `_on_data_received` (строка 387) — обработка есть, теста нет
2. `enabled` не boolean (строка 415) — например `{"enabled": 1}` или `{"enabled": "true"}`
3. Concurrent enable/disable race condition (T026-M1)
4. Propagation ошибки из `stop_realtime` в `_on_data_received` (T026-H1)
5. Двойной enable (session уже существует) — поведение покрыто, но не тестируется напрямую

---

### LOW Severity Issues

#### T026-L1: `_extract_stt_text` — избыточная проверка dict

**Файл:** `agent/agent.py:132-136`

Строки 132-136 повторно проверяют `isinstance(event, dict)` и `event.get("text")`. Но `_safe_get(event, "text")` на строке 122 уже обрабатывает dict (через `mapping_or_obj.get(key)` в `_safe_get`). Код работает корректно, но дублирует логику.

---

#### T026-L2: `_register_event` — широкий catch TypeError

**Файл:** `agent/agent.py:59-64`

`except TypeError` ловит ВСЕ TypeError, включая реальные баги (неправильный тип аргумента). Если `on_method(event_name, handler)` бросает TypeError из-за бага, код молча переходит к decorator-паттерну.

---

#### T026-L3: Избыточная defensive-обёртка кода

**Файл:** `agent/agent.py` (passim)

Множество duck-typing обёрток (`_safe_get`, `_maybe_await`, `_extract_data_event`) делают код трудночитаемым. Это цена совместимости с нестабильным LiveKit SDK, но усложняет отладку. При стабилизации SDK стоит упростить.

---

### Что сделано ХОРОШО

1. **Lock на start/stop Realtime** — `asyncio.Lock` корректно защищает от двойного запуска/остановки
2. **Idempotent enable/disable** — повторный `enabled: true` при активной сессии просто публикует состояние без пересоздания
3. **Graceful close с timeout** — `asyncio.wait_for` с `REALTIME_CLOSE_TIMEOUT_SECONDS` предотвращает зависание
4. **Error state при start failure** — пользователь получает понятное сообщение "AI unavailable"
5. **Conversation history extraction** — ответы AI добавляются в SttBuffer для полного саммари
6. **System prompt с transcript injection** — max 20k chars, соответствует спеке
7. **Хорошее тестовое покрытие** — 10 тестов покрывают основные сценарии
8. **N1 fix (pre-connect check)** — check_room_info ДО connect предотвращает ghost joins

---

### Summary

| Severity | Count | Блокирует production? |
|----------|-------|-----------------------|
| CRITICAL | 0     | —                     |
| HIGH     | 2     | Нет (mitigated by UI timeout), но нужно фиксить |
| MEDIUM   | 4     | Нет                   |
| LOW      | 3     | Нет                   |

**AC Coverage:** Все acceptance criteria реализованы ✅
**Security:** Без уязвимостей ✅
**Test Coverage:** Основные сценарии покрыты, но есть пробелы в edge cases

---

### Сравнение с предыдущими ревью

Предыдущие ревью S03 AI agent: **отсутствуют** (это первый ревью фичи).

Сравнение с качеством S01 кода (T007, T008, T009):
- **Качество сопоставимо с S01** — те же паттерны: основная логика корректна, проблемы в error-path и edge cases
- **Сложность выше** — asyncio + LiveKit SDK нестабильность добавляют неочевидные race conditions
- **Defensive coding** — значительно больше duck-typing обёрток, что вынужденно из-за нестабильного SDK, но увеличивает cognitive load
- **Общий вердикт:** Качество не ухудшилось. Код production-ready для MVP scope (баги в error-path mitigated React UI timeout).

---

## Code Review #2 (2026-03-06, независимый придирчивый ревью post-fix)

**Reviewer:** Claude Opus 4.6 (независимое ревью, свежий контекст)
**Scope:** Весь Python-agent: `agent/agent.py`, `agent/stt_buffer.py`, `agent/api_client.py`, `agent/summary.py`, все тест-файлы (`test_agent_realtime.py`, `test_integration.py`, `test_consume_track.py`, `test_api_client.py`, `test_summary.py`, `test_stt_buffer.py`, `livekit_stubs.py`)
**Baseline:** Код ПОСЛЕ исправлений из Review #1 (H1, H2, M1, M2, M3 — все зафиксены)

---

### Статус исправлений из Review #1

Все 9 issues из Review #1 проверены в текущем коде:

| ID | Статус | Как исправлено |
|----|--------|----------------|
| T026-H1 | **FIXED** | `agent.py:441-444` — `_publish_state(enabled=False, error=...)` при stop failure |
| T026-H2 | **FIXED** | `agent.py:515-524` — history extraction ПЕРЕД close() + комментарий `(fixes T026-H2, T026-M3)` |
| T026-M1 | **FIXED** | `agent.py:427` — `async with self._realtime_lock` обёрнут вокруг ВСЕЙ логики `_on_data_received`, inner-методы (`_start_realtime_inner`/`_stop_realtime_inner`) не берут lock сами |
| T026-M2 | **FIXED** | `agent.py:385-386` — `if not self._running: return` в начале handler'а |
| T026-M3 | **FIXED** | `agent.py:518` — history = getattr(session, ...) ДО вызова close() |
| T026-M4 | **PARTIAL** | Тесты для H1 и M2 добавлены (строки 259-288), но пробелы остаются (см. ниже) |
| T026-L1 | **FIXED** | Код рефакторнут, дублирование dict-проверки убрано |
| T026-L2 | **NOT FIXED** | `_register_event` по-прежнему ловит broad TypeError (строки 59-64) |
| T026-L3 | **BY DESIGN** | Duck-typing обёртки — вынужденная цена совместимости с нестабильным SDK |

---

### MEDIUM Severity Issues (новые)

#### T026-R2-M1: Zombie Realtime session на close timeout — утечка $0.06/мин

**Файл:** `agent/agent.py:542-551`

**Проблема:**

Когда `close()` Realtime сессии превышает `REALTIME_CLOSE_TIMEOUT_SECONDS` (10 сек):
1. `asyncio.wait_for` бросает `TimeoutError` (строка 535)
2. `close_timed_out = True` → метод возвращает `False` (строка 544)
3. `finally` (строка 550): `self.realtime_session = None` — ссылка удалена

Но сам объект сессии (и его WebSocket к OpenAI Realtime) остаётся в памяти без ссылки. GC соберёт его «когда-нибудь», но `__del__` не гарантирует закрытие WebSocket. Пока соединение открыто — OpenAI тарифицирует ~$0.06/мин.

```python
# Текущий код:
except asyncio.TimeoutError:
    close_timed_out = True  # ← session obj still alive, WebSocket open
    LOGGER.warning(...)

if close_timed_out:
    return False  # ← caller gets False, but can't retry (ref gone in finally)
finally:
    self.realtime_session = None  # ← drops only reference
```

**Mitigation:**
- Timeout = 10 сек уже означает, что session вероятно мертва (сервер не ответил)
- При shutdown процесс завершается вскоре → zombie short-lived
- В нормальной работе close() не должен тайм-аутить

**Последствия:** В worst case: ~$0.06 * минуты до GC. При shutdown — минимальное (процесс завершится). При ручном disable — потенциально дольше.

**Fix:** Сохранить ссылку на session и попытаться force-close (e.g., `del session` или фоновый task):
```python
finally:
    self.realtime_session = None
    if close_timed_out:
        # Background force-cleanup attempt
        asyncio.get_event_loop().call_soon(lambda: setattr(session, '_force_closed', True))
```

---

#### T026-R2-M2: `_publish_state` внутри `_realtime_lock` без timeout

**Файл:** `agent/agent.py:427-446`

**Проблема:**

`_publish_state()` вызывается ВНУТРИ `async with self._realtime_lock:`. Метод `_publish_state` (строки 557-576) вызывает `publish_data()` LiveKit SDK БЕЗ timeout.

Если `publish_data` зависнет (сетевая проблема, LiveKit SDK баг), `_realtime_lock` удерживается бесконечно → ВСЕ последующие `_on_data_received` блокируются на lock → UI хоста зависает навсегда (не только 5 сек как при обычном timeout).

```python
async with self._realtime_lock:       # ← lock acquired
    if enabled:
        ...
        await self._publish_state(enabled=True)  # ← can hang here
        return                                    # ← lock released only on return
    ...
    await self._publish_state(enabled=False)      # ← or hang here
```

**Mitigation:**
- `publish_data` обычно быстрый (локальная сеть до LiveKit)
- LiveKit SDK вероятно имеет внутренний timeout
- На практике маловероятно

**Fix:** Вынести `_publish_state` за пределы lock или обернуть в `asyncio.wait_for`:
```python
async with self._realtime_lock:
    if enabled:
        if self.realtime_session is None:
            started = await self._start_realtime_inner()
            if not started:
                state_to_publish = (False, AI_UNAVAILABLE_MESSAGE)
                break  # somehow
        state_to_publish = (True, None)
    ...
# publish OUTSIDE lock:
await self._publish_state(enabled=state_to_publish[0], error=state_to_publish[1])
```

---

#### T026-R2-M3: Пробелы в тестовом покрытии (5 непокрытых путей)

**Файл:** `agent/tests/test_agent_realtime.py`

Непокрытые пути:

1. **Close timeout** (`_stop_realtime_inner` строки 535-540): `asyncio.TimeoutError` при close → returns False, logs warning. Тест `test_stop_failure_publishes_error_state` мокает `_stop_realtime_inner` целиком, но не тестирует ВНУТРЕННИЙ timeout-путь.

2. **Double enable (idempotent)**: `enabled: true` когда `self.realtime_session is not None` → пропускает `_start_realtime_inner`, публикует `enabled: True`. Нигде не тестируется напрямую.

3. **Non-boolean `enabled`**: `{"enabled": 1}`, `{"enabled": "true"}`, `{"enabled": null}` → строка 423-425 отвергает с warning. Нет теста.

4. **`_start_realtime_inner` guard**: строка 451 `if self.realtime_session is not None: return True` — guard от повторного создания. Нет теста.

5. **Shutdown с failed stop_realtime**: `_run_shutdown_summary_pipeline` вызывает `stop_realtime()` (строка 250), но не проверяет результат. Если stop вернул False (zombie), pipeline продолжает. Это поведение не тестируется.

---

### LOW Severity Issues (новые)

#### T026-R2-L1: `post_summary` не ретраит HTTP 429 (Rate Limit)

**Файл:** `agent/api_client.py:126-128`

Retry только для `status_code >= 500`. HTTP 429 (Too Many Requests) будет raise без retry. Для internal API маловероятно, но технически некорректно.

---

#### T026-R2-L2: Redundant encode/decode строковых payload в `_on_data_received`

**Файл:** `agent/agent.py:410-414`

```python
if isinstance(payload, str):
    payload_bytes = payload.encode("utf-8")
else:
    payload_bytes = bytes(payload)
message = json.loads(payload_bytes.decode("utf-8"))
```

Для `str` payload: encode → bytes → decode → str → json.loads. Можно: `json.loads(payload)`.

---

#### T026-R2-L3: `_register_event` broad TypeError (не исправлен из Review #1)

**Файл:** `agent/agent.py:59-64`

Ловит ВСЕ TypeError, включая реальные баги (неправильный тип аргумента). Остаётся из Review #1 (L2).

---

### Summary Review #2

| Severity | Count | Блокирует production? |
|----------|-------|-----------------------|
| CRITICAL | 0     | —                     |
| HIGH     | 0     | —                     |
| MEDIUM   | 3     | Нет                   |
| LOW      | 3     | Нет                   |

**AC Coverage:** Все acceptance criteria реализованы и протестированы
**Security:** Без уязвимостей
**Fixes из Review #1:** 7/9 исправлены, 1 partial (тесты), 1 by design

---

### Сравнение с предыдущими ревью

**Review #1 (этот файл) → Review #2 (текущий):**

| Метрика | Review #1 (pre-fix) | Review #2 (post-fix) |
|---------|---------------------|----------------------|
| CRITICAL | 0 | 0 |
| HIGH | 2 | **0** |
| MEDIUM | 4 | 3 (все новые) |
| LOW | 3 | 3 (2 новые + 1 unfixed) |
| Всего | 9 | 6 |

**Сравнение с T025 (STT pipeline):**
- T025 Review #1: 3H + 5M + 2L = 10. Review #2: 1H + 5M + 3L = 9. Review #3: 0H + 2M + 1L = 3
- T026 Review #1: 2H + 4M + 3L = 9. Review #2: 0H + 3M + 3L = 6

**Динамика:** Качество НЕ ухудшилось. Паттерн тот же что в T025:
- Первая имплементация имеет HIGH баги в error-path
- После фиксов остаются MEDIUM/LOW в edge cases и test gaps
- Основная логика (happy path) корректна с первой итерации
- Defensive duck-typing обёртки — вынужденная мера из-за нестабильного LiveKit SDK, создают cognitive load, но не создают багов

**Вердикт:** Код production-ready для MVP. MEDIUM issues — edge cases (timeout zombie, lock contention), не блокеры. Стало лучше после фиксов Review #1.
