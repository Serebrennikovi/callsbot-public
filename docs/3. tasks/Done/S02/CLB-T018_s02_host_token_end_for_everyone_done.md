# Задача: Host Token + End for Everyone (frontend)

**ID:** CLB-T018
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T004, CLB-T007, CLB-T011

---

## Описание

Реализовать host-привилегии в видеокомнате: token API возвращает `roomAdmin` при наличии `host_secret`, DELETE /api/rooms проверяет host_secret для TG-комнат. На фронте — кнопка "End for Everyone" только для хоста.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/rooms_controller.rb` | Изменить — host_secret → roomAdmin, is_host в response; destroy проверяет host_secret |
| `app/javascript/components/RoomApp.jsx` | Изменить — передать hostSecret в handleJoin, isHost в state |
| `app/javascript/components/VideoRoom.jsx` | Изменить — передать isHost в CustomControlBar |
| `app/javascript/components/CustomControlBar.jsx` | Изменить — добавить "End for Everyone" кнопку |
| `app/javascript/entrypoints/room.js` | Изменить — читать `hs` из URL search params |
| `test/controllers/api/rooms_controller_test.rb` | Изменить — тесты host token, destroy auth |

---

## Acceptance Criteria

### Backend (API)

- [ ] `POST /api/rooms/:room_name/token` — если `host_secret` совпадает → roomAdmin: true в JWT
- [ ] Response включает `is_host: true/false`
- [ ] Response включает `ai_enabled: room.ai_enabled` (используется в S03 для AiVoiceToggle)
- [ ] `DELETE /api/rooms/:room_name` — если room.host_id present → проверяет host_secret
- [ ] Комнаты из S01 (без host_id) — destroy без проверки (MVP ограничение)

### Frontend

- [ ] `room.js` entrypoint читает `hs` из `window.location.search`
- [ ] `RoomApp` передаёт `hostSecret` в POST /api/token body
- [ ] `RoomApp` сохраняет `isHost` из response в state
- [ ] `CustomControlBar` показывает "End for Everyone" только если `isHost === true`
- [ ] "End for Everyone" вызывает `DELETE /api/rooms/${roomName}` с host_secret в body
- [ ] Гость видит только "Leave Room"

### Безопасность

- [ ] `host_secret` передаётся в POST body (не URL) при запросе token
- [ ] `host_secret` в `filter_parameters` (из T011)

---

## Заметки

- Зависит от S01 задач (T004 — API controller, T007 — React island)
- `isHost` flow: URL ?hs= → POST body → response is_host → React state → CustomControlBar
- Это "мост" между S01 (frontend) и S02 (TG bot с host concept)
- **DELETE body parsing:** Rails 7 парсит JSON body для DELETE-запросов, если клиент отправляет `Content-Type: application/json`. Убедиться, что frontend `fetch` для "End for Everyone" включает `headers: { "Content-Type": "application/json" }` — иначе `params[:host_secret]` будет nil. Это не API-only приложение, поэтому дополнительная настройка parameter parsers не требуется

---

## Code Review

**Дата:** 2026-03-04
**Reviewer:** Claude Sonnet 4.6 (manual)
**Статус:** ✅ ФИКСЫ ПРИМЕНЕНЫ — 2026-03-04

---

### 🔴 HIGH: `handleEndForEveryone` не проверяет HTTP-статус ответа

**Файл:** `app/javascript/components/CustomControlBar.jsx:43-50`

`fetch` в JS бросает исключение только при сетевой ошибке. HTTP-ответы 401, 404, 503 — **не исключение**, они тихо проглатываются. Если DELETE вернул 401 (неверный `host_secret`) или 503 (LiveKit упал), код молча переходит к `room.disconnect()`.

**Сценарий:**
- `host_secret` устарел/изменился в DB → DELETE → 401
- Код идёт дальше → хост отключается
- **Гости остаются в активной комнате**, никто не был выброшен
- Хост видит "Call Ended", думает что закрыл — но нет

```js
// Сейчас — response.ok не проверяется:
try {
  await fetch(`/api/rooms/${roomName}`, {
    method: 'DELETE',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ host_secret: hostSecret }),
  });
} catch (error) {
  // ловит только NetworkError, не 4xx/5xx
  console.error('[CustomControlBar] Error ending room for everyone:', error);
}
// Продолжает disconnect независимо от HTTP-статуса
```

**Фикс:** проверять `response.ok`, при ошибке сбросить `isEnding` и показать сообщение пользователю (через onError или локальный state).

---

### 🟡 MEDIUM: DELETE /api/rooms без аутентификации для S01-комнат

**Файл:** `app/controllers/api/rooms_controller.rb:91-122`

S01-комнаты (без `host_id`) не требуют никакой авторизации для DELETE. Любой, кто знает `room_name`, может завершить чужую комнату. Это **регрессия** по сравнению с T004, где был `authenticate_api_key!` с `ROOMS_API_KEY`.

Архитектурный документ (CLB-architecture.md строка 247) говорит: `Browser → DELETE API: X-Api-Key header или api_key query param (ROOMS_API_KEY env)` — но этого кода больше нет.

AC явно разрешает "без проверки" для S01 (MVP limitation), однако вектор DoS реален: перебор room_name'ов → массовое завершение чужих звонков.

---

### 🟡 MEDIUM: Слабый тест для `ai_enabled` в ответе token

**Файл:** `test/controllers/api/rooms_controller_test.rb:64`

```ruby
assert_not_nil json["ai_enabled"]
```

`false` тоже не `nil` — тест пройдёт если `ai_enabled` равен `false`. Не проверяет конкретное значение. @room создаётся без `ai_enabled`, должно быть `true` по умолчанию из БД.

**Фикс:** `assert_equal true, json["ai_enabled"]`

---

### 🟡 MEDIUM: Нет теста на идемпотентность destroy TG-комнаты с host_secret

**Файл:** `test/controllers/api/rooms_controller_test.rb`

Тест "destroy is idempotent" покрывает только S01-комнату (без auth). Сценарий: TG-комната уже `ended`, хост вызывает DELETE ещё раз с правильным `host_secret` — не покрыт тестом. Ожидается `{ status: "ended" }` и 200, но может ли auth-проверка сработать раньше, чем idempotency-ответ?

В текущем коде:
```ruby
room = Room.find_by(room_name: params[:room_name])
# проверяет host_id и host_secret
unless room.end!
  return render json: { status: "ended" }  # already ended — idempotent
end
```
`find_by` найдёт ended-комнату, пройдёт auth-проверку (host_secret совпадает), потом `room.end!` вернёт false → idempotent 200. Работает корректно, но тест отсутствует.

---

### 🟡 MEDIUM: Экземплярные переменные `@is_host`/`@ai_enabled` внутри блока транзакции

**Файл:** `app/controllers/api/rooms_controller.rb:47-48`

`jwt_token` и `identity` — локальные переменные, выживающие из блока. `@is_host` и `@ai_enabled` — экземплярные. Причина отличия неочевидна и создаёт когнитивную нагрузку.

Не баг (транзакция либо завершается успешно, либо rescue перехватывает исключение), но code smell.

---

### 🔵 LOW: Нет подтверждения перед "End for Everyone"

**Файл:** `app/javascript/components/CustomControlBar.jsx:159-183`

Один клик — и звонок завершён для всех без возможности отмены. Случайное нажатие на мобильном прерывает чужой звонок. Рекомендуется `window.confirm()` или inline-подтверждение.

---

### 🔵 LOW: `hs` параметр остаётся в URL и браузерной истории

**Файл:** `app/javascript/entrypoints/room.js:119`

`host_secret` читается из `window.location.search` (`?hs=...`). Rails-сторона: `filter_parameters` включает `:hs` — логи чистые. Но URL остаётся в:
- браузерной истории
- access logs nginx/Caddy (до того как Rails обработает)
- Referer-заголовке при переходе на внешний сайт

Это по дизайну (ссылка из TG-бота), но риск реален при использовании публичных компьютеров.

---

### ⚠️ PRE-EXISTING HIGH (из T007, не введён T018): Reconnection уничтожает VideoRoom

**Файл:** `app/javascript/components/RoomApp.jsx:113-180`

Логика рендера содержит логическое противоречие:

```js
// Условие 1 (строка 113): возвращает spinner И early return
if (status === 'joining' || status === 'reconnecting') {
  return <Spinner message="Reconnecting..." />;
}

// Условие 2 (строка 180): НИКОГДА НЕ ДОСТИГАЕТСЯ при status='reconnecting'
if ((status === 'connected' || status === 'reconnecting') && token) {
  return <VideoRoom ... />;
}
```

При потере связи: `onReconnecting` → status='reconnecting' → spinner → **VideoRoom размонтируется** → `LiveKitRoom` unmount → `room.disconnect()` → `onDisconnected` → status='ended' → пользователь видит "Call Ended".

**Переподключение никогда не работает.** Условие `status === 'reconnecting'` в последнем блоке — мёртвый код. Введено в T007, не замечено при ревью.

Прямо влияет на T018: если соединение хоста прерывается, он видит "Call Ended" вместо прозрачного переподключения и теряет доступ к "End for Everyone".

---

### 📊 Итог

| Severity | Кол-во | Введён T018? |
|----------|--------|--------------|
| HIGH | 1 | ✅ |
| MEDIUM | 4 | ✅ |
| LOW | 2 | ✅ |
| HIGH (pre-existing) | 1 | ❌ (T007) |

**Блокирует приёмку:** HIGH #1 — `handleEndForEveryone` не проверяет `response.ok`

**Сравнение с предыдущими ревью T007/T008/T009:** T007 дал 0 HIGH, T008 — 0 HIGH. T018 вводит 1 HIGH баг (молчащий фейл в "End for Everyone") и 4 MEDIUM. Качество чуть хуже, чем в предыдущих задачах S02, которые прошли pipeline-ревью. Основная проблема — отсутствие обработки HTTP-ошибок на фронте (паттерн встречается уже второй раз после T007-Issue #1).

---

## Фиксы

**Дата:** 2026-03-04
**Исполнитель:** Claude Sonnet 4.6

### Применённые фиксы

#### ✅ Fix 1 (🔴 HIGH): `handleEndForEveryone` — проверка `response.ok`

**Файл:** `app/javascript/components/CustomControlBar.jsx`

- Добавлен `const [endError, setEndError] = React.useState(null)`
- После `fetch` — проверка `response.ok`; при ошибке: логировать, `setEndError(message)`, `setIsEnding(false)`, `return` (без disconnect)
- Disconnect вызывается только после успешного HTTP-ответа
- `endError` отображается inline над кнопкой "End for Everyone"
- Network error (NetworkError, CORS) тоже перехватывается — `setEndError('Network error. Please try again.')`

#### ✅ Fix 2 (🟡 MEDIUM): `assert_not_nil` → `assert_equal true`

**Файл:** `test/controllers/api/rooms_controller_test.rb:64`

`assert_not_nil json["ai_enabled"]` → `assert_equal true, json["ai_enabled"]`

`@room` без explicit `ai_enabled` получает `true` из DB default (`add_column :rooms, :ai_enabled, :boolean, default: true`).

#### ✅ Fix 3 (🟡 MEDIUM): Тест идемпотентности destroy TG-комнаты с host_secret

**Файл:** `test/controllers/api/rooms_controller_test.rb`

Добавлен тест `"destroy TG room is idempotent when already ended with correct host_secret"`:
- `@host_room` уже `ended` + правильный `host_secret`
- Ожидается: 200, `{status: "ended"}`, `ended_at` не изменился
- Auth-проверка проходит, `room.end!` → false → idempotent response

#### ✅ Fix 4 (⚠️ PRE-EXISTING HIGH, T007): Reconnection уничтожал VideoRoom

**Файл:** `app/javascript/components/RoomApp.jsx`

Убрано `|| status === 'reconnecting'` из условия spinner (строка 113).

**Было:** `if (status === 'joining' || status === 'reconnecting')` → VideoRoom размонтировался → `onDisconnected` → `status='ended'`. Строка 180 с `(status === 'connected' || status === 'reconnecting') && token` была мёртвым кодом.

**Стало:** `if (status === 'joining')` → при `reconnecting` VideoRoom остаётся смонтированным → LiveKit SDK reconnects автоматически → `onConnected` → `status='connected'`. Хост не теряет "End for Everyone".

### Пропущенные (intentional)

| Issue | Решение | Причина |
|-------|---------|---------|
| 🟡 MEDIUM: S01 rooms без auth (DoS вектор) | SKIP | AC явно говорит "MVP limitation" |
| 🟡 MEDIUM: `@is_host`/`@ai_enabled` instance vars в транзакции | SKIP | Code smell, не баг (reviewer сам написал "not a bug") |
| 🔵 LOW: Нет confirm перед "End for Everyone" | SKIP | Nice to have, не блокирует |
| 🔵 LOW: `hs` в браузерной истории | SKIP | By design — ссылка из TG-бота |

---

## Code Review Round 2 (Post-Fix)

**Дата:** 2026-03-04
**Reviewer:** Claude Sonnet 4.6 (manual)
**Scope:** Полный re-review всех файлов после применения фиксов

### Подтверждено как исправлено

| Fix | Статус | Верификация |
|-----|--------|-------------|
| HIGH: response.ok check в handleEndForEveryone | ✅ Исправлено | CustomControlBar.jsx:51-61 — проверяет, логирует, setEndError, return |
| MEDIUM: assert_not_nil → assert_equal true | ✅ Исправлено | rooms_controller_test.rb:64 |
| MEDIUM: тест идемпотентности TG-комнаты | ✅ Исправлено | rooms_controller_test.rb:279-295 |
| PRE-EXISTING HIGH: reconnection уничтожал VideoRoom | ✅ Исправлено | RoomApp.jsx:113 — только `status === 'joining'` → spinner |

---

### 🟡 MEDIUM (новый): Нет AbortController-таймаута на DELETE fetch в `handleEndForEveryone`

**Файл:** `app/javascript/components/CustomControlBar.jsx:44-50`

`handleJoin` в `RoomApp.jsx:29-44` имеет явный AbortController + 30s timeout — это паттерн проекта, зафиксированный в CLB-T010. `handleEndForEveryone` не следует этому паттерну.

**Сценарий:**
- Сервер завис (503, timeout) без network error → fetch "зависает" → кнопка "Ending..." навсегда
- Пользователь не может нажать "End for Everyone" повторно (`isEnding=true`)
- **Митигация:** "Leave Room" кнопка NOT disabled при `isEnding=true` → пользователь может выйти через неё
- **Побочный эффект:** после нажатия Leave → component unmounts → fetch резолвится позже → `setEndError`/`setIsEnding` вызываются на размонтированном компоненте

React 18 тихо игнорирует setState после unmount (нет утечки, нет crash), но это stale closure и шум в отладке.

**Фикс:** обернуть fetch в AbortController с 15-30s таймаутом, аналогично `handleJoin`:
```js
const controller = new AbortController();
const timeoutId = setTimeout(() => controller.abort(), 15000);
const response = await fetch(..., { signal: controller.signal });
clearTimeout(timeoutId);
```

---

### 🔵 LOW (новый): `endError` рендерится как inline flex-элемент в ряду кнопок

**Файл:** `app/javascript/components/CustomControlBar.jsx:176-178`

```jsx
{isHost && endError && (
  <span className="text-red-400 text-sm">{endError}</span>  // flex child в ряду кнопок
)}
{isHost && (
  <button ...>End for Everyone</button>
)}
```

Ошибка — flex-child в том же `flex items-center justify-center gap-4` контейнере, что и кнопки. На узких экранах (мобильные, портретная ориентация) длинный текст ошибки (`"Failed to end room (503)"`) выталкивает кнопки за край экрана или вызывает непредсказуемый перенос.

**Фикс:** вынести в отдельную строку над кнопками или использовать `position: absolute` / `flex-wrap` на контейнере.

---

### AC-верификация (полная)

| AC | Реализация | Статус |
|----|------------|--------|
| POST token + host_secret → roomAdmin: true | rooms_controller.rb:45 `room_admin: is_host` | ✅ |
| Response is_host: true/false | rooms_controller.rb:64 | ✅ |
| Response ai_enabled | rooms_controller.rb:65 | ✅ |
| DELETE + host_id → проверяет host_secret | rooms_controller.rb:99-104 | ✅ |
| S01 rooms → destroy без проверки (MVP) | rooms_controller.rb:98 `if room.host_id.present?` | ✅ |
| room.js читает `hs` из URL | room.js:119 `URLSearchParams.get('hs')` | ✅ |
| RoomApp передаёт hostSecret в POST body | RoomApp.jsx:38 `host_secret: hostSecret` | ✅ |
| RoomApp сохраняет isHost из response | RoomApp.jsx:66 `isHost: !!data.is_host` | ✅ |
| CustomControlBar — "End for Everyone" только при isHost | CustomControlBar.jsx:179 `{isHost && <button>}` | ✅ |
| DELETE с host_secret в body | CustomControlBar.jsx:47-49 | ✅ |
| host_secret в filter_parameters | filter_parameter_logging.rb:8 `:host_secret, :hs` | ✅ |
| host_secret в POST body (не URL) | RoomApp.jsx:38 (body), room.js:119 (читает из URL только для передачи) | ✅ |

---

### 📊 Итог Round 2

| Severity | Pre-fix | Post-fix (сейчас) |
|----------|---------|-------------------|
| HIGH | 1 | 0 ✅ |
| MEDIUM | 4 (+ 1 pre-existing) | 1 (новый) + 2 intentionally skipped |
| LOW | 2 | 1 (новый) + 2 intentionally skipped |

**Блокирует приёмку:** нет. Новые находки не блокируют.

**Относительно предыдущих ревью T018:**
- Round 1 (pre-fix): 1 HIGH + 4 MEDIUM — T018 ввёл серьёзную ошибку в критическом пути
- Round 2 (post-fix): 0 HIGH, 1 MEDIUM (new) — улучшение, HIGH устранён

**Системные паттерны:**
1. `response.ok` не проверялся (Round 1 HIGH) — исправлен
2. AbortController/timeout пропущен (Round 2 MEDIUM) — **повторяющийся паттерн**: тот же тип упущения, что в Round 1, только для другого fetch
3. Рекомендация: добавить стандартный fetch-wrapper с timeout + response.ok в shared utils, чтобы не повторять один и тот же паттерн в каждом компоненте
