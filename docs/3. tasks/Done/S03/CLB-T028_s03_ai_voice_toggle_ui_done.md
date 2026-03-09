# Задача: React — кнопка AI Voice toggle в CustomControlBar

**ID:** CLB-T028
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T007 (React island + CustomControlBar), CLB-T018 (host token + isHost prop + ai_enabled в token response)

---

## Описание

Добавить компонент `AiVoiceToggle` в `CustomControlBar` — кнопка для хоста (toggle AI speaking) и индикатор для гостей (AI Active). Общение с агентом через LiveKit data messages.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/components/AiVoiceToggle.jsx` | Создать |
| `app/javascript/components/CustomControlBar.jsx` | Изменить — добавить AiVoiceToggle |

---

## Acceptance Criteria

- [x] Компонент `AiVoiceToggle` принимает prop `isHost`
- [x] **Хост видит:** кнопку toggle (AI Off / AI On / pending "...")
- [x] **Гости видят:** только индикатор "AI Active" (когда AI включён), без кнопки
- [x] При нажатии → data message `{"type": "set_ai_speaking", "enabled": true/false}` (explicit, не toggle)
- [x] Слушает data message `{"type": "ai_speaking_state", "enabled": true/false}` от агента
- [x] При получении подтверждения → обновляет UI state
- [x] Error handling: если `ai_speaking_state` содержит `error` → логировать в console
- [x] Pending state: кнопка disabled пока ждём подтверждения от агента
- [x] 5-секундный timeout: если подтверждение не получено → сброс pending, warn в console
- [x] Если `aiEnabled` prop = false (приватный звонок без AI) → кнопка НЕ рендерится (ни для хоста, ни для гостей)
- [x] `aiEnabled` prop flow: `POST /api/token` response `ai_enabled: true/false` → RoomApp state → VideoRoom → CustomControlBar → AiVoiceToggle
- [x] `AiVoiceToggle` встроен в `CustomControlBar` рядом с Mic/Camera/Leave
- [x] Использует `useRoomContext()` для доступа к room и `DataPacket_Kind.RELIABLE`

---

## Заметки

`isHost` prop flow: URL `?hs=` → POST /api/token → response `is_host: true` → RoomApp state → VideoRoom → CustomControlBar → AiVoiceToggle. Подробности в CLB-S02 спеке.

**ai_enabled:** POST /api/token response должен возвращать `ai_enabled` (из `room.ai_enabled`). Если `ai_enabled: false` — кнопка не рендерится, хост не видит зависающий UI при отсутствии агента.

### Post-production addendum (2026-03-08)

- Убрана стартовая блокировка кнопки AI до `Connected`.
- Добавлена очередь для раннего клика хоста: если нажато в `connecting/reconnecting`, команда `set_ai_speaking` отправляется автоматически после установления соединения.
- Добавлен connect-timeout 15s для queued-состояния, чтобы pending не зависал бесконечно.

---

## Code Review

**Дата:** 2026-03-06
**Reviewer:** Claude Opus 4.6 (manual, придирчивый)
**Scope:** AiVoiceToggle.jsx, CustomControlBar.jsx (изменения), RoomApp.jsx/VideoRoom.jsx (prop flow), agent.py (_on_data_received + _publish_state)
**Общая оценка:** Качество высокое. Все AC выполнены. Архитектура правильная (hooks before conditional return, functional state updates, cleanup effects, timeout ref). Не найдено CRITICAL или HIGH багов. Код production-ready для текущего scope.

---

### MEDIUM (3)

#### T028-M1: Late joiners не видят текущее состояние AI

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:11`

**Проблема:**

`aiSpeaking` инициализируется как `false`. LiveKit data messages — fire-and-forget, не persistent. Новый участник, подключившийся после того как хост включил AI, не получит `ai_speaking_state` message.

**Сценарий:**
1. Хост включает AI → agent confirms → все текущие участники видят "AI Active"
2. Новый гость заходит → `aiSpeaking = false` → индикатор "AI Active" **НЕ отображается**
3. Гость не знает, что AI активен, пока хост не переключит снова

**Последствия:** UX-проблема. Гость не видит, что AI участвует в звонке.

**Fix:** Agent должен ре-транслировать `ai_speaking_state` при `participant_joined` event. Либо использовать `room.metadata` для persistent state.

---

#### T028-M2: Нет ресинхронизации состояния после reconnect

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:11`

**Проблема:**

При потере соединения и автоматическом reconnect (LiveKitRoom встроенный retry), локальное состояние `aiSpeaking` сохраняется из предыдущей сессии. Но за время disconnect агент мог перезапуститься (новый instance, realtime не активен).

**Сценарий:**
1. Хост включил AI → aiSpeaking = true
2. Сеть упала на 30 секунд → LiveKit reconnect
3. За это время agent crash/restart → realtime session потеряна
4. UI показывает "AI On", но агент в STT-only mode

**Последствия:** UX confusion. Self-recoverable: хост кликает "AI On" → agent confirms → state syncs. Но до клика состояние ложное.

**Fix:** Подписаться на `RoomEvent.Reconnected` и запрашивать текущее состояние от agent (новый message type `get_ai_state`), либо сбрасывать `aiSpeaking` на `false` при reconnect.

---

#### T028-M3: Нет верификации отправителя data message в UI

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:25`

**Проблема:**

`handleDataReceived` обрабатывает `ai_speaking_state` от **любого** участника. Параметр `_participant` игнорируется. Гость может отправить поддельный:
```json
{"type": "ai_speaking_state", "enabled": true}
```

**Последствия:**
- UI всех участников покажет "AI Active" / "AI On" хотя agent не запущен
- Agent state не затронут (agent проверяет roomAdmin перед обработкой)
- Spoofing сбросится при следующем реальном message от агента
- Для MVP acceptable — attack surface минимальный (нужен доступ к room)

**Fix:** Проверять `participant.identity === "callsbot-ai"` или `participant.permissions?.roomAdmin` перед обработкой.

---

### LOW (4)

#### T028-L1: Ошибка AI-агента видна только в console

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:47-49`

**Проблема:**

Когда agent не может запустить Realtime (OpenAI down, etc.), он отправляет `{enabled: false, error: "AI unavailable"}`. UI корректно сбрасывает pending и показывает "AI Off", но **причина ошибки не видна пользователю** — только `console.error`.

**Примечание:** Полностью соответствует AC ("логировать в console"). Но UX можно улучшить — хост не понимает, почему AI не включился.

**Fix (optional):** Добавить transient error toast/notification при получении `message.error`.

---

#### T028-L2: Нет accessibility атрибутов на кнопке

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:100-112`

**Проблема:** Кнопка имеет `title` (tooltip), но нет `aria-label`. Screen readers прочитают текстовое содержимое кнопки ("AI On"/"AI Off"/"AI ..."), что acceptable, но `role="switch"` и `aria-checked` были бы семантически правильнее для toggle-кнопки.

---

#### T028-L3: Теоретический double-click race с orphaned timeout

**Файл:** `app/javascript/components/AiVoiceToggle.jsx:62-88`

**Проблема:**

Если пользователь кликнет дважды до React re-render (оба клика увидят `aiPending=false` из одного closure):
1. Оба клика пройдут guard `if (aiPending) return`
2. Первый timeout orphaned (ref перезаписан вторым)
3. Два `set_ai_speaking` отправлены агенту

**Mitigation:** `disabled={aiPending}` на кнопке блокирует клики после re-render. Agent обрабатывает дубли идемпотентно через `_realtime_lock`. Self-recoverable.

---

#### T028-L4: Agent `_publish_state` не указывает `reliable` явно

**Файл:** `agent/agent.py:598`

**Проблема:** `method(data)` вызывается без `reliable=True`. Полагается на дефолт SDK (который reliable), но не документировано явно.

**Mitigation:** UI defensive check `kind !== undefined && kind !== DataPacket_Kind.RELIABLE` пропускает сообщения с undefined kind. Дефолт SDK — reliable.

---

### Summary

| Severity | Count | Блокирует? | Action |
|----------|-------|------------|--------|
| CRITICAL | 0 | - | - |
| HIGH | 0 | - | - |
| MEDIUM | 3 | Нет | Бэклог (UX improvements) |
| LOW | 4 | Нет | Не фиксить |

**Production Ready:** ✅ Да
**Все AC выполнены:** ✅ Да
**Security:** ✅ (M3 — cosmetic spoofing, agent state не затронут)

### Что сделано отлично

1. **Hooks before conditional return** — все useState/useEffect/useCallback до `if (!aiEnabled) return null`. Правила хуков соблюдены
2. **Functional state update в timeout** — `setAiPending((wasPending) => ...)` предотвращает stale closure
3. **Cleanup effect для timeout** — `useEffect(() => () => clearPendingTimeout(), ...)` предотвращает leak при unmount
4. **Explicit enable/disable** вместо toggle — предотвращает race conditions при быстрых кликах
5. **Atomic state в RoomApp** — `aiEnabled` обновляется атомарно с `token`, `isHost`, `status` (один `setRoomState`)
6. **Module-level TextDecoder/TextEncoder** — переиспользуются между рендерами, эффективно
7. **publishData в try/catch** — при ошибке сбрасывает pending, логирует

### Сравнение с предыдущими ревью

Предыдущих ревью **для S03 задач не было**. Ближайшие сравнения:

| Задача | CRITICAL | HIGH | MEDIUM | LOW | Вердикт |
|--------|----------|------|--------|-----|---------|
| T007 (React island) | 0 | 0 | 5 | 2 | Production-ready |
| T008 (RoomCleanupJob) | 0 | 0 | 3 | 1 | Production-ready |
| T010 (integration tests) | 2 | 3 | 4 | 3 | Production-ready с оговорками |
| **T028 (AI toggle)** | **0** | **0** | **3** | **4** | **Production-ready** |

**Тренд:** Качество **стабильное или улучшилось** относительно S01 задач. T028 показывает зрелость: правильные React-паттерны (cleanup, functional updates, atomic state), отсутствие блокирующих багов, грамотная обработка edge cases (timeout, pending, error). Найденные MEDIUM issues — архитектурные ограничения LiveKit data messages (не persistent, не re-broadcast), а не баги в коде.
