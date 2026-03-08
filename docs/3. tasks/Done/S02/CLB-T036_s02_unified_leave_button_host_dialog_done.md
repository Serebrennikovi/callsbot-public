# Задача: Единая кнопка Leave с host-диалогом (без второй кнопки End for Everyone)

**ID:** CLB-T036
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P1
**Размер:** M
**Зависит от:** CLB-T018, CLB-T028
**Supersedes:** CLB-S02 v3.7, R14 (two-button UX: `Leave Room` + `End for Everyone`)

---

## Описание

Убрать одновременный показ двух кнопок `Leave Room` и `End for Everyone` в control bar и оставить единый entrypoint через кнопку `Leave`.
Для хоста показывать блокирующий диалог с выбором действия (`Leave only me` / `End for everyone`), для гостя оставить мгновенный выход.
Мотивация: закрыть UX-gap из review CLB-T018 — отсутствие явного подтверждения перед действием `End for Everyone`.
Реализация только в app-коде (без изменений `node_modules`).

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/components/CustomControlBar.jsx` | Изменить — убрать отдельную кнопку End for Everyone, добавить host leave-dialog flow |
| `app/javascript/components/LeaveActionDialog.jsx` | Создать — модалка выбора действия для хоста (`Cancel` / `Leave only me` / `End for everyone`) |
| `app/javascript/components/AiVoiceToggle.jsx` | Проверить совместимость (без изменения логики) |
| `app/javascript/components/VideoRoom.jsx` | Изменить при необходимости (если потребуется доп. пропсы/коллбеки для диалога) |

---

## Acceptance Criteria

- [ ] В control bar отображается одна кнопка выхода (`Leave Room`) для всех ролей.
- [ ] Для `isHost=false` клик по `Leave Room` выполняет обычный локальный выход (как сейчас).
- [ ] Для `isHost=true` клик по `Leave Room` открывает блокирующий диалог выбора действия.
- [ ] В диалоге есть 3 действия: `Cancel`, `Leave only me`, `End for everyone`.
- [ ] `Cancel` закрывает диалог без дисконнекта и без API-запросов.
- [ ] Диалог закрывается по `Escape`.
- [ ] Поведение backdrop определено и реализовано: клик вне диалога закрывает модалку без побочных действий.
- [ ] `Leave only me` использует текущий safe-disconnect (таймаут 5s) и НЕ вызывает `DELETE /api/rooms/:room_name`.
- [ ] `End for everyone` вызывает `DELETE /api/rooms/:room_name` с `host_secret`; запрос защищён `AbortController` timeout.
- [ ] При успехе `End for everyone` выполняется локальный disconnect.
- [ ] При ошибке `End for everyone` пользователь видит ошибку в диалоге и может повторить или выбрать `Leave only me`.
- [ ] Во время выполнения `Leave only me` или `End for everyone` кнопки в диалоге disabled; текст действия показывает loading state (`Leaving...` / `Ending...`).
- [ ] Если `RoomEvent.Reconnecting`/`RoomEvent.Disconnected` произошёл при открытом диалоге, диалог закрывается и pending-состояния сбрасываются.
- [ ] Отдельная кнопка `End for Everyone` в control bar отсутствует.
- [ ] Поведение `AiVoiceToggle` не меняется.
- [ ] Диалог корректно работает на mobile: не выходит за viewport, кнопки доступны для touch.

---

## Code Review #1 (2026-03-08)

**Файлы:** `CustomControlBar.jsx` (diff), `LeaveActionDialog.jsx` (new)
**Предыдущие ревью этой фичи:** нет

### HIGH

#### H1. Диалог закрывается до завершения disconnect после "End for everyone"

**Файл:** `CustomControlBar.jsx`, `handleEndForEveryone()`

```js
// После успешного DELETE:
setIsLeaveDialogOpen(false);   // ← диалог закрылся
await disconnectSafely();       // ← disconnect идёт до 5s
setIsEnding(false);
```

Проблема: между закрытием диалога и завершением disconnect пользователь видит disabled кнопку "Leave Room" без спиннера и без объяснения. `isEnding=true` блокирует кнопку, но текст показывает "Leave Room" (не "Ending..."), т.к. спиннер привязан к `isLeaving`, а не `isEnding`. Disconnect может длиться до 5 секунд — это заметный UX gap.

**Fix:** не закрывать диалог до завершения disconnect:
```js
await disconnectSafely();
setIsLeaveDialogOpen(false);
setIsEnding(false);
```

#### H2. Нет focus trap — Tab уходит за пределы диалога

**Файл:** `LeaveActionDialog.jsx`

Диалог имеет `aria-modal="true"`, но focus trap не реализован. При нажатии Tab фокус уходит на кнопки control bar за backdrop'ом. Пользователь с клавиатуры может:
- Нажать Enter на невидимой кнопке Mic/Camera
- Потерять фокус и не найти кнопки диалога

Также отсутствует auto-focus на первый элемент при открытии — screen reader не объявит появление диалога.

**Fix:** добавить focus trap (цикл Tab внутри диалога) и `autoFocus` на первую кнопку или `ref.focus()` на контейнер при `open=true`.

### MEDIUM

#### M1. AbortError не различает timeout и event-driven abort

**Файл:** `CustomControlBar.jsx`, `handleEndForEveryone()` catch-блок

```js
if (error?.name === 'AbortError') {
  setEndError('Request timed out. Please try again.');
}
```

`AbortController` абортится в двух случаях: (1) по таймауту `END_FOR_EVERYONE_TIMEOUT_MS` и (2) из `resetLeaveFlow()` при `RoomEvent.Reconnecting`. Оба создают `AbortError`, но сообщение "Request timed out" неверно для случая Reconnecting.

Функционально ошибка не видна пользователю (resetLeaveFlow уже закрывает диалог, а при следующем открытии handleLeaveClick вызывает `setEndError(null)`), но логика некорректна — catch-блок перезаписывает уже сброшенное состояние.

**Fix:** проверять `endRequestControllerRef.current === controller` перед установкой ошибки:
```js
if (error?.name === 'AbortError') {
  if (endRequestControllerRef.current === controller) {
    endRequestControllerRef.current = null;
    setEndError('Request timed out. Please try again.');
  }
  // else: abort from resetLeaveFlow, state already cleaned up
  setIsEnding(false);
  return;
}
```

#### M2. "Leave Room" кнопка не показывает loading для non-host disconnect

**Файл:** `CustomControlBar.jsx`, кнопка Leave Room

Для non-host `handleLeaveClick` → `handleLeaveOnlyMe()` → `setIsLeaving(true)`. Кнопка показывает спиннер "Leaving...". Однако `disconnectSafely()` вызывает `room.disconnect()`, который тригерит `RoomEvent.Disconnected` → `resetLeaveFlow()` → `setIsLeaving(false)`. Затем `handleLeaveOnlyMe` продолжает `setIsLeaving(false)` и `setIsLeaveDialogOpen(false)` — state updates на unmounted компоненте (parent уже unmount'нул VideoRoom по onDisconnected).

React 18 не бросает warning на unmounted updates, но это race condition: порядок `Disconnected event → parent unmount → state update` не гарантирован. В React 17 будет console warning.

**Fix:** убрать `setIsLeaving(false)` и `setIsLeaveDialogOpen(false)` после `disconnectSafely()` в `handleLeaveOnlyMe` — компонент всё равно unmount'ится, а `resetLeaveFlow` уже сбрасывает состояние.

### LOW

#### L1. `disconnectSafely` не очищает timeout при успешном disconnect

**Файл:** `CustomControlBar.jsx`, `disconnectSafely()`

```js
await Promise.race([
  room.disconnect(),
  new Promise((_, reject) => {
    setTimeout(() => reject(new Error('Disconnect timeout')), DISCONNECT_TIMEOUT_MS);
  }),
]);
```

Если `room.disconnect()` резолвится быстро, таймер на 5s продолжает висеть. Reject промиса игнорируется (Promise.race уже resolved), но `setTimeout` callback выполняется впустую — создаёт `new Error()` без причины.

**Fix:** сохранить `timeoutId` и `clearTimeout` после resolve. Или использовать `AbortSignal.timeout()`.

#### L2. Отсутствует `aria-describedby` для описания диалога

**Файл:** `LeaveActionDialog.jsx`

Есть `aria-labelledby="leave-action-dialog-title"` (→ h2), но параграф "Choose whether to leave..." не связан через `aria-describedby`. Screen readers не озвучат описание автоматически.

---

### Соответствие Acceptance Criteria

| AC | Статус | Комментарий |
|----|--------|-------------|
| Одна кнопка Leave Room | OK | Отдельная "End for Everyone" убрана |
| Guest — обычный выход | OK | `handleLeaveClick` → `handleLeaveOnlyMe()` |
| Host — блокирующий диалог | OK | `setIsLeaveDialogOpen(true)` |
| 3 действия в диалоге | OK | Cancel, Leave only me, End for everyone |
| Cancel закрывает без побочных | OK | `handleCloseDialog` |
| Escape закрывает | OK | `keydown` listener |
| Backdrop закрывает | OK | `event.target === event.currentTarget` |
| Leave only me — safe-disconnect | OK | `disconnectSafely()`, без DELETE |
| End for everyone — DELETE + AbortController | OK | fetch + AbortController timeout 10s |
| Успех End → disconnect | OK, но с UX gap (H1) | Диалог закрывается до завершения disconnect |
| Ошибка End → видна в диалоге | OK | `endError` + retry доступен |
| Loading state на кнопках | OK | `Leaving...` / `Ending...` + disabled |
| Reconnecting/Disconnected → reset | OK | `resetLeaveFlow` на оба события |
| Нет отдельной кнопки End | OK | Удалена из JSX |
| AiVoiceToggle не затронут | OK | Код не изменён |
| Mobile — не выходит за viewport | OK | `max-h-[calc(100vh-2rem)]`, `items-end sm:items-center` |

---

## Fix Pass #2 (2026-03-08)

**Контекст:** после `Code Review #1` внесены правки в app-код и выполнен повторный smoke.

### Статус замечаний ревью #1

| ID | Severity | Статус | Что сделано |
|----|----------|--------|-------------|
| H1 | HIGH | ✅ fixed | Для `End for everyone` диалог теперь не закрывается до завершения `disconnectSafely()`; пользователь видит `Ending...` до выхода |
| H2 | HIGH | ✅ fixed | В `LeaveActionDialog` добавлен focus trap (`Tab`/`Shift+Tab`), автофокус при открытии и возврат фокуса при закрытии |
| M1 | MEDIUM | ✅ fixed | `AbortError` теперь различает timeout и event-driven abort через проверку владения текущим `AbortController` |
| M2 | MEDIUM | ✅ fixed | Убраны лишние post-disconnect `setState` после `handleLeaveOnlyMe()`; сброс состояния централизован через room events/unmount |
| L1 | LOW | ✅ fixed | В `disconnectSafely()` добавлен `clearTimeout` в `finally` |
| L2 | LOW | ✅ fixed | Добавлен `aria-describedby` и связанный description id в диалоге |

### Smoke / Verification

- `npm run build:dev` — OK.
- `PROD-SMOKE-PLAYWRIGHT` — OK (повторный прогон после фиксов).
- Артефакты: `tmp/playwright-smoke/a1_01_home.png`, `tmp/playwright-smoke/a1_02_room_created.png`, `tmp/playwright-smoke/a1_03_after_join.png`, `tmp/playwright-smoke/result.json`.
- `result.json`:
  - `status: ok`
  - `startedAt: 2026-03-08T09:55:23.378Z`
  - `finishedAt: 2026-03-08T09:55:34.605Z`
  - `runtimeErrorCount: 0`
  - `consoleErrorCount: 0`
  - `requestFailureCount: 0`
  - `serverErrorCount: 0`
  - `baseUrl: https://clbcalls.ngrok.app`

### Изменённые файлы (fix pass #2)

- `app/javascript/components/CustomControlBar.jsx`
- `app/javascript/components/LeaveActionDialog.jsx`

### Ограничение до перевода в done

- Commit SHA для пары `deploy/smoke` ещё не зафиксирован (изменения не коммичены в рамках этого прохода), поэтому formal `done` пока не выставлялся.

---

## Code Review #2 (2026-03-08)

**Файлы:** `CustomControlBar.jsx`, `LeaveActionDialog.jsx`, `VideoRoom.jsx`, `RoomApp.jsx`, `room.js`
**Предыдущие ревью этой фичи:** Code Review #1 (2026-03-08) — 2 HIGH, 2 MEDIUM, 2 LOW. Все исправлены в Fix Pass #2.

### Проверка фиксов Review #1

| ID | Статус | Комментарий |
|----|--------|-------------|
| H1 | ✅ verified | Диалог остаётся открытым с "Ending..." до завершения `disconnectSafely()`. Закрытие происходит через `resetLeaveFlow` по `RoomEvent.Disconnected`. |
| H2 | ✅ verified | Focus trap корректно циклит Tab/Shift+Tab, auto-focus на первую кнопку при открытии, возврат фокуса при закрытии. |
| M1 | ✅ verified | `ownsController` проверка корректно разделяет timeout и event-driven abort. При abort из `resetLeaveFlow` catch-блок не трогает UI-состояние. |
| M2 | ✅ verified | Post-disconnect `setState` убраны из `handleLeaveOnlyMe`. Сброс централизован через `resetLeaveFlow` по room events. |
| L1 | ✅ verified | `clearTimeout` в `finally` блоке `disconnectSafely()`. |
| L2 | ✅ verified | `aria-describedby="leave-action-dialog-description"` связан с `<p>`. |

### Новые замечания

### MEDIUM

#### M1. Нестабильная ссылка `onCancel` вызывает useEffect churn и focus flicker

**Файл:** `CustomControlBar.jsx` (handleCloseDialog) + `LeaveActionDialog.jsx` (useEffect deps)

`handleCloseDialog` в `CustomControlBar.jsx` не обёрнут в `useCallback`:

```js
const handleCloseDialog = () => {
  if (isLeaving || isEnding) return;
  setIsLeaveDialogOpen(false);
  setEndError(null);
};
```

Каждый ре-рендер `CustomControlBar` создаёт новый function reference → передаётся как `onCancel` в `LeaveActionDialog` → `useEffect` зависит от `[open, isBusy, onCancel]` → cleanup + re-run при каждом ре-рендере пока диалог открыт.

Cleanup эффекта восстанавливает фокус на элемент **за** диалогом:

```js
return () => {
  document.removeEventListener('keydown', handleKeyDown);
  if (previousFocusRef.current && ...) {
    previousFocusRef.current.focus();  // ← фокус на "Leave Room" button
  }
};
```

Затем эффект перезапускается и возвращает фокус внутрь диалога. Результат: на каждый ре-рендер фокус прыгает на "Leave Room" кнопку и обратно в диалог.

**Последствия:**
- Screen reader объявляет "Leave Room button" при каждом ре-рендере (любое изменение `isEnding`, `endError`, room context)
- При flow "End for everyone": минимум 2 фокус-скачка (setIsEnding(true), затем ответ сервера)
- Визуально незаметно для sighted-пользователей, но нарушает a11y

**Fix (вариант A — минимальный):** обернуть `handleCloseDialog` в `useCallback`:

```js
const handleCloseDialog = React.useCallback(() => {
  setIsLeaveDialogOpen(false);
  setEndError(null);
}, []);
// guard isLeaving/isEnding перенести внутрь LeaveActionDialog
// (уже есть: disabled={isBusy} на Cancel + backdrop check)
```

**Fix (вариант B — лучший):** в `LeaveActionDialog` убрать `onCancel` из deps и использовать ref:

```js
const onCancelRef = React.useRef(onCancel);
onCancelRef.current = onCancel;
const isBusyRef = React.useRef(isBusy);
isBusyRef.current = isBusy;

React.useEffect(() => {
  if (!open) return undefined;
  previousFocusRef.current = document.activeElement;
  // focusTarget()...
  const handleKeyDown = (event) => {
    // use isBusyRef.current и onCancelRef.current
  };
  document.addEventListener('keydown', handleKeyDown);
  return () => {
    document.removeEventListener('keydown', handleKeyDown);
    if (previousFocusRef.current) previousFocusRef.current.focus();
  };
}, [open]); // ← только open
```

### LOW

#### L1. `roomName` не URL-encoded в fetch path

**Файл:** `CustomControlBar.jsx:111`

```js
const response = await fetch(`/api/rooms/${roomName}`, { ... });
```

Если `roomName` содержит спецсимволы URL (`/`, `?`, `#`, пробелы), запрос уйдёт на неверный path. Текущие room names генерируются сервером (alphanumeric), поэтому риск минимален, но это нарушение корректности.

**Fix:**
```js
fetch(`/api/rooms/${encodeURIComponent(roomName)}`, { ... })
```

---

### Общая оценка

Код после Fix Pass #2 в **хорошем состоянии**. Все 6 замечаний Review #1 корректно исправлены. Новых HIGH-проблем нет. Единственное MEDIUM-замечание (M1) — a11y-issue с focus churn, не влияющее на функциональность для sighted-пользователей. LOW (L1) — defensive coding, в текущей конфигурации не стреляет.

**Сравнение с Review #1:**
| | Review #1 | Review #2 |
|---|-----------|-----------|
| HIGH | 2 | 0 |
| MEDIUM | 2 | 1 |
| LOW | 2 | 1 |
| **Итого** | **6** | **2** |

Качество кода улучшилось. Все structural/logic-баги закрыты, остались только edge-case и a11y polish.

---

## Заметки

- В этой задаче НЕ делаем рефактор/форк библиотечного `ControlBar`; меняем только app-компоненты.
- Для UI-задачи обязателен `PROD-SMOKE-PLAYWRIGHT` перед переводом в `done` (скриншоты + `result.json` + один commit SHA для deploy/smoke).
