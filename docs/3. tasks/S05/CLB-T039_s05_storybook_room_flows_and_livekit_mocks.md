# Задача: Stories для room-flow и моков LiveKit состояний

**ID:** CLB-T039
**Спецификация:** docs/2. specifications/CLB-S05_storybook_and_livekit_architecture.md
**Статус:** draft
**Приоритет:** P1
**Размер:** L
**Зависит от:** CLB-T037

---

## Описание

Добавить stories для LiveKit/network-зависимых компонентов, связанных с логикой комнаты и LiveKit-событиями, с изолированными моками состояния подключения.  
Цель: воспроизводимо показывать состояния `connected/reconnecting/disconnected/error` и host/guest-варианты control bar/AI-toggle без реального сервера.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/components/AiVoiceToggle.stories.*` | Создать |
| `app/javascript/components/CustomControlBar.stories.*` | Создать |
| `app/javascript/components/VideoRoom.stories.*` | Создать |
| `app/javascript/components/RoomApp.stories.*` | Создать |
| `app/javascript/components/ErrorBoundary.stories.*` | Создать |
| `.storybook/mocks/livekit.*` | Использовать/расширить моки room/participant/events |
| `.storybook/mocks/scenarios.*` | Использовать/расширить сценарные данные |

---

## Acceptance Criteria

- [ ] Добавлены stories для `AiVoiceToggle`, `CustomControlBar`, `VideoRoom`, `RoomApp`, `ErrorBoundary`.
- [ ] Есть сценарии минимум для: `guest`, `host`, `connecting`, `connected`, `reconnecting`, `disconnected`, `error`.
- [ ] LiveKit контекст и события замоканы; Storybook не требует реального `LIVEKIT_WS_URL`.
- [ ] Моки deterministic: повторный запуск даёт одинаковое поведение.
- [ ] Визуально и поведенчески истории отражают фактический UX компонентов.
- [ ] Для `AiVoiceToggle` отдельно покрыты `enabled/disabled/pending` для host и `AI Active` indicator для guest.
- [ ] Для `RoomApp` покрыты состояния `idle`, `joining`, `connected`, `error`, `ended`.
- [ ] Для `ErrorBoundary` покрыт fallback UI при runtime-ошибке дочернего компонента.
- [ ] Если runtime-код UI изменён, выполнен `PROD-SMOKE-PLAYWRIGHT` с артефактами (`home`, `flow-start`, `flow-active`, `result.json`, commit SHA). Если runtime не менялся: `PROD-SMOKE-PLAYWRIGHT: N/A`.

---

## Заметки

- В моках явно разделить статические данные и эмуляцию событий.
- Не дублировать бизнес-логику прод-кода в story helpers.

---

## Code Review #1 (2026-03-08, ручной)

**Скоуп:** 5 story-файлов (AiVoiceToggle, CustomControlBar, VideoRoom, RoomApp, ErrorBoundary) + mock-инфраструктура из T037.

### HIGH (2)

**CR1-1: VideoRoom `Error` story не показывает error UI**
- Файл: `app/javascript/components/VideoRoom.stories.jsx:66-71`
- Story `Error` использует сценарий `error` (participants=[], connectionState=disconnected, error='...'). Но VideoRoom НЕ обрабатывает ошибки сам — он передаёт `onError` колбэк в `LiveKitRoom`, а тот пробрасывает ошибку в `RoomApp.handleError`. В изоляции VideoRoom с пустыми участниками показывает спиннер "Connecting to video...", а через 10 секунд — "Connection Error" по таймауту. Story не имеет play-функции и ассершенов, поэтому визуально показывает loading spinner, а НЕ error UI. **Стори врёт названием.**
- Fix: добавить play-функцию с `waitFor` на появление текста ошибки (или timeout mock), либо удалить story и покрыть error-path через RoomApp.

**CR1-2: Отложенные из T037 CR4 баги в моках НЕ исправлены**
- Файл: `.storybook/mocks/livekit-components-react.jsx`
- В T037 CR4 были зафиксированы 3 MEDIUM с пометкой "для T039":
  - **Event bus `emit()` не ловит исключения** (строка 63): если один listener бросит, остальные не вызовутся. Реальный SDK изолирует слушателей.
  - **Mock room не эмитит `RoomEvent.Connected`**: при переходе в connected-сценарий событие не эмитится. `LiveKitRoom` mock обходит это через useEffect + callback, но прямые подписчики на `room.on(RoomEvent.Connected)` не сработают.
  - **`useTrackToggle` возвращает неполный shape** (строка 300-303): реальный SDK возвращает `{ enabled, toggle, pending }`, mock не возвращает `pending`.
- Задача T039 явно указана в таблице файлов: "Использовать/расширить моки". Баги остались.
- Fix: try-catch в emit(), добавить emit Connected в applyScenario, добавить pending в useTrackToggle.

### MEDIUM (4)

**CR1-3: RoomApp — отсутствует story для `reconnecting` состояния**
- Файл: `app/javascript/components/RoomApp.stories.jsx`
- AC: "Для RoomApp покрыты состояния idle, joining, connected, error, ended." Описание задачи также требует `reconnecting`. В продакшн-коде RoomApp имеет состояние `reconnecting` (строка 121 RoomApp.jsx), при котором показывается VideoRoom с reconnecting overlay. Story для этого состояния отсутствует.
- Fix: добавить story `Reconnecting` с `livekitScenario: 'reconnecting'` и play-функцией, эмулирующей join → reconnect transition.

**CR1-4: CustomControlBar — нет интерактивных тестов для media toggles**
- Файл: `app/javascript/components/CustomControlBar.stories.jsx`
- Mic/camera/screenshare toggles — основные интерактивные элементы с визуальным фидбеком (цвет кнопки: gray↔red). Ни одна story не имеет play-функции для проверки toggle behavior. AC: "Визуально и поведенчески истории отражают фактический UX компонентов."
- Fix: добавить play-функцию в `HostConnected` или отдельный story с кликами по mic/camera и ассершенами на изменение title.

**CR1-5: `withMockedFetch` дублирован с разными API**
- Файлы: `CustomControlBar.stories.jsx:16-33` и `RoomApp.stories.jsx:5-22`
- В CustomControlBar: `withMockedFetch(handler)` — каррированная функция, принимает хэндлер напрямую.
- В RoomApp: `withMockedFetch(Story, context)` — стандартный decorator, читает `context.parameters.fetchHandler`.
- Два разных паттерна для одной задачи. При расширении stories непонятно какой использовать. Нарушает заметку "Не дублировать бизнес-логику прод-кода в story helpers" (хотя это helper, а не бизнес-логика, принцип DRY тот же).
- Fix: вынести единый `withMockedFetch` в `.storybook/helpers/` или `.storybook/decorators/`.

**CR1-6: AiVoiceToggle — нет story для `aiEnabled=false`**
- Файл: `app/javascript/components/AiVoiceToggle.stories.jsx`
- Когда `aiEnabled=false`, компонент возвращает `null` (AiVoiceToggle.jsx:67-69). Это важный edge case — комната без AI. Ни одна story не покрывает это поведение.
- Fix: добавить story `AiDisabledRoom` с `args: { aiEnabled: false }` и play-ассершеном что кнопка отсутствует.

### LOW (4)

**CR1-7: VideoRoom — нет `ConnectedGuest` story**
- Файл: `app/javascript/components/VideoRoom.stories.jsx`
- Есть `ConnectedHost`, но нет гостевого варианта. AC требует "guest, host" варианты.
- Fix: добавить `ConnectedGuest` с `livekitScenario: 'connectedGuest'`.

**CR1-8: ErrorBoundary `componentDidCatch` делает fetch в Storybook**
- Файл: `app/javascript/components/ErrorBoundary.jsx:19-27`, `ErrorBoundary.stories.jsx:38-49`
- `RuntimeFallback` story рендерит CrashingChild → componentDidCatch → `fetch('/logs', ...)` — запрос в никуда. Вызывает ошибки в консоли Storybook. Не критично, но грязно.
- Fix: обернуть story в decorator с мокнутым fetch, или принять как known limitation.

**CR1-9: `HostDisabled` — неоднозначное имя экспорта**
- Файл: `app/javascript/components/AiVoiceToggle.stories.jsx:37-39`
- Экспорт `HostDisabled` в React-контексте ассоциируется с `disabled` атрибутом кнопки. На самом деле кнопка enabled, просто AI в состоянии "Off". Поле `name: 'Host: AI Off'` корректное, но ID экспорта путает.
- Fix: переименовать в `HostAiOff`.

**CR1-10: Непоследовательное указание сценариев**
- Файлы: все story-файлы
- Некоторые stories явно указывают `globals: { livekitScenario: '...' }`, другие полагаются на дефолт `connectedHost` из preview.jsx. Если дефолт изменится — молчаливая поломка stories без явного сценария.
- Fix: явно указывать сценарий во всех stories, зависящих от конкретного состояния.

### Итого

| Severity | Count |
|----------|-------|
| CRITICAL | 0 |
| HIGH     | 2 |
| MEDIUM   | 4 |
| LOW      | 4 |
| **Total** | **10** |
