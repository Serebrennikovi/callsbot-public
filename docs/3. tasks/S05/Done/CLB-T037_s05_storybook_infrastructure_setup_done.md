# Задача: Storybook инфраструктура для CLB

**ID:** CLB-T037
**Спецификация:** docs/2. specifications/CLB-S05_storybook_and_livekit_architecture.md
**Статус:** done
**Приоритет:** P1
**Размер:** L
**Зависит от:** —

---

## Описание

Подключить Storybook как локальный инструмент разработки и ревью UI-компонентов видеокомнаты.  
Сделать базовую конфигурацию (Storybook 8.x + `@storybook/react-vite`), скрипты запуска/сборки, интеграцию Tailwind 4, запуск через Docker-контур проекта, и базовый mock-layer для LiveKit-зависимых stories.

---

## Файлы

| Файл | Действие |
|------|----------|
| `package.json` | Изменить — добавить `storybook`/`build-storybook` scripts |
| `.storybook/main.*` | Создать — базовая конфигурация Storybook |
| `.storybook/preview.*` | Создать — глобальные стили/декораторы |
| `.storybook/manager.*` | Создать/изменить при необходимости |
| `.storybook/mocks/livekit.*` | Создать — базовые моки `useRoomContext`, room events, `publishData` (или эквивалентная инфраструктура) |
| `.storybook/mocks/scenarios.*` | Создать — сценарные данные для LiveKit/network состояний |
| `docker-compose.yml` или `docker-compose.override.yml` | Изменить — запуск Storybook dev-server с пробросом порта |
| `README.md` или `docs/4. guides/*` | Обновить — как запускать Storybook в CLB |

---

## Acceptance Criteria

- [ ] Storybook успешно устанавливается и запускается в Docker-контуре проекта (`docker compose ... npm run storybook`).
- [ ] Добавлена команда `npm run build-storybook` и она выполняется без ошибок.
- [ ] Storybook не ломает существующие команды сборки (`npm run build`, `npm run build:dev`).
- [ ] В `.storybook/main.*` явно зафиксирован `@storybook/react-vite` и версия Storybook `8.x`.
- [ ] Глобальные стили компонентов подключаются в stories (без ручного импорта в каждой story) и зафиксирован единый способ их получения.
- [ ] Tailwind 4 утилитарные классы корректно рендерятся в Storybook.
- [ ] Добавлена базовая инфраструктура моков LiveKit, на которую могут опираться `AiVoiceToggle`/`CustomControlBar`/`VideoRoom` stories.
- [ ] Настроен доступ к Storybook dev-server из Docker (проброшен порт и проверен локальный доступ).
- [ ] Добавлена краткая инструкция по запуску/использованию Storybook в документацию проекта.
- [ ] `PROD-SMOKE-PLAYWRIGHT: N/A` (инфраструктурная dev-задача без изменения runtime-поведения продукта).

---

## Заметки

- Не менять production entrypoints ради Storybook.
- Любые compatibility-хаки должны быть локализованы в `.storybook/`.

---

## Code Review (2026-03-08, ручной)

**Ревьюер:** Claude (chat)
**Предыдущие ревью:** нет

### CRITICAL

**CR-1. Tailwind 4 не работает в Storybook — отсутствует `@tailwindcss/vite`**
Файл: `.storybook/preview.jsx:2`, `.storybook/main.js`
`preview.jsx` импортирует `application.tailwind.css` (`@import "tailwindcss"`).
Tailwind v4 с Vite требует плагин `@tailwindcss/vite` в Vite-конфиге. Без него `@import "tailwindcss"` — просто мёртвый CSS-импорт, Tailwind-классы **не компилируются**.
Продакшен-сборка использует `@tailwindcss/cli` (скрипт `build:css`), но Storybook работает через Vite (`@storybook/react-vite`), и CLI к нему не имеет отношения.
**AC нарушен:** «Tailwind 4 утилитарные классы корректно рендерятся в Storybook» — **не выполнено**.
**Фикс:** установить `@tailwindcss/vite`, добавить в `viteFinal()` в `main.js`:
```js
const tailwindcss = require('@tailwindcss/vite');
// в viteFinal:
config.plugins = [...(config.plugins || []), tailwindcss()];
```

### HIGH

**CR-2. `storybook-static/` не в `.gitignore` — build-артефакты попадут в git**
Файл: `.gitignore`
Директория `storybook-static/` уже создана (22 файла), но не добавлена в `.gitignore`. При коммите попадёт в репозиторий — мусор в git-истории.
**Фикс:** добавить `storybook-static/` в `.gitignore`.

**CR-3. `argTypesRegex` удалён в Storybook 8.0 — конфиг-ошибка**
Файл: `.storybook/preview.jsx:19`
`actions: { argTypesRegex: '^on[A-Z].*' }` — implicit action args на основе regex [удалены в Storybook 8.0](https://storybook.js.org/docs/8/migration-guide). Конфиг игнорируется, onX-хэндлеры не логируются в Actions-панели.
**Фикс:** удалить `argTypesRegex`, использовать явный `fn()` из `@storybook/test` в конкретных stories.

**CR-4. Mock `useTracks()` игнорирует аргументы — несовместим с реальным API**
Файл: `.storybook/mocks/livekit-components-react.jsx:93-95`
Реальный вызов в `VideoRoom.jsx:15-21`:
```js
useTracks([{ source: Track.Source.Camera, withPlaceholder: true }, ...], { onlySubscribed: false })
```
Мок: `function useTracks() { return state.tracks; }` — аргументы полностью игнорируются. При написании stories для `VideoRoom` мок вернёт все треки без фильтрации, поведение не будет соответствовать реальному.
**Фикс:** добавить хотя бы базовую фильтрацию по `source` из переданного массива.

### MEDIUM

**CR-5. Mock `useTrackToggle` не реагирует на смену сценария**
Файл: `.storybook/mocks/livekit-components-react.jsx:97-112`
`useEffect` зависит только от `[source]`. При переключении сценария (например, `connectedHost` → `connectedGuest` где camera=false) декоратор вызывает `applyLiveKitScenario()` → глобальный state обновлён, но `useEffect` не сработает (source не менялся). React `useState` сохранит старое значение. Тогл камеры покажет "enabled" хотя сценарий говорит "disabled".
**Фикс:** добавить key к Story в декораторе для форсирования re-mount, или подписаться на state-change через event bus.

**CR-6. Mock `LiveKitRoom` не принимает ключевые пропсы**
Файл: `.storybook/mocks/livekit-components-react.jsx:114-119`
`VideoRoom.jsx:102-111` передаёт `serverUrl`, `token`, `connect`, `onDisconnected`, `onError`, `onReconnecting`, `data-lk-theme`. Мок принимает только `children` и `className`. `onDisconnected`, `onError`, `onReconnecting` — не прокидываются и не вызываются.
Для инфраструктурного этапа — допустимо, но при написании stories для `VideoRoom` (T039) это сразу сломается.
**Фикс:** принять и при необходимости вызывать callback-пропсы (хотя бы `onConnected`/`onDisconnected`).

**CR-7. Пустая директория `.storybook/stories/`**
Создана, но пуста. При этом демо-story лежит в `app/javascript/components/StorybookInfrastructure.stories.jsx` — среди продакшен-компонентов. Нет ли путаницы? По `main.js` stories ищутся в `../app/javascript/**/*.stories.@(js|jsx)` — значит `.storybook/stories/` вообще не сканируется. Мёртвая директория.
**Фикс:** удалить `.storybook/stories/` или добавить паттерн в `main.js`. Перенести демо-story из production-папки.

### LOW

**CR-8. `@livekit/components-styles` импортируется без alias-мока**
Файл: `.storybook/preview.jsx:3`
Импортируется реальный пакет (не мок). Стили рассчитаны на реальный DOM LiveKit-компонентов (`data-lk-theme` и пр.), которых в мок-среде нет. Может вызвать визуальный шум, но не критично.

**CR-9. Docker-сервис storybook не зависит от npm install**
Файл: `docker-compose.yml`
Сервис `storybook` монтирует `node_modules` volume, но нет `depends_on` или entrypoint с `npm install`. Если volume пустой (первый запуск), `npm run storybook` упадёт. Другие сервисы (`app`) тоже так устроены, так что это системная проблема, не специфичная для T037.

### Итого по AC

| AC | Статус | Комментарий |
|----|--------|-------------|
| Storybook запускается в Docker | ⚠️ Не проверено | CR-9: возможен сбой при чистом volume |
| `build-storybook` без ошибок | ✅ | `storybook-static/` создан |
| Не ломает build/build:dev | ✅ | Стриптки не пересекаются |
| `@storybook/react-vite` 8.x | ✅ | 8.6.14 |
| Глобальные стили без ручного импорта | ❌ | CR-1: Tailwind не работает без `@tailwindcss/vite` |
| Tailwind 4 рендерится | ❌ | CR-1: критический блокер |
| Моки LiveKit | ⚠️ Частично | CR-4, CR-5, CR-6: API расхождения |
| Docker порт проброшен | ✅ | 6006:6006 |
| Документация | ✅ | `docs/4. guides/storybook_guide.md` |

---

## Результаты выполнения (2026-03-08, после ревью)

### Закрытые замечания ревью

- CR-1: Добавлен `@tailwindcss/vite` и подключение плагина в `.storybook/main.js` (`plugins: [..., tailwindcss()]`).
- CR-2: Добавлен `storybook-static/` в `.gitignore`.
- CR-3: Удалён `actions.argTypesRegex` из `.storybook/preview.jsx`.
- CR-4: В моках `useTracks()` добавлена фильтрация по `source` из аргументов.
- CR-5: В `useTrackToggle()` добавлена синхронизация со сменой сценария (`scenarioVersion`) + remount story по `key`.
- CR-6: Мок `LiveKitRoom` расширен: `connect`, `onConnected`, `onDisconnected`, `onReconnecting`, `onError`, `data-lk-theme`.
- CR-7: Demo-story перенесена в `.storybook/stories`, продакшен-папка `app/javascript/components` очищена от infra-story.
- CR-9: `docker-compose.yml` обновлён для устойчивого первого старта: `storybook` сервис делает `npm install`, если `node_modules/.bin/storybook` отсутствует.

### Проверки (Docker-only)

Выполнены команды:

- `docker compose run --rm app npm install` — OK
- `docker compose run --rm app npm run build` — OK
- `docker compose run --rm app npm run build:dev` — OK
- `docker compose run --rm app npm run build-storybook` — OK
- `docker compose up -d storybook` + `curl -I http://localhost:6006` — `HTTP/1.1 200 OK`

Дополнительно подтверждено:

- Tailwind 4 реально компилируется в Storybook (`storybook-static/assets/preview-*.css` содержит `/*! tailwindcss v4.2.1 */` и utility-классы).

### Актуальный статус AC

| AC | Статус | Комментарий |
|----|--------|-------------|
| Storybook запускается в Docker | ✅ | `docker compose up -d storybook`, HTTP 200 на `localhost:6006` |
| `build-storybook` без ошибок | ✅ | `docker compose run --rm app npm run build-storybook` |
| Не ломает build/build:dev | ✅ | Обе сборки проходят в Docker |
| `@storybook/react-vite` 8.x | ✅ | `@storybook/react-vite` 8.6.14 |
| Глобальные стили без ручного импорта | ✅ | Подключение в `.storybook/preview.jsx` |
| Tailwind 4 рендерится | ✅ | Подключён `@tailwindcss/vite`, CSS сгенерирован |
| Моки LiveKit | ✅ | Базовая инфраструктура готова для `AiVoiceToggle`/`CustomControlBar`/`VideoRoom` |
| Docker порт проброшен | ✅ | `6006:6006` |
| Документация | ✅ | `docs/4. guides/storybook_guide.md`, `README.md` |
| `PROD-SMOKE-PLAYWRIGHT: N/A` | ✅ | Инфраструктурная dev-задача, runtime-поведение продукта не менялось |

### Неблокирующие замечания

- В логах Storybook остаётся предупреждение про CommonJS-конфиг (`main.js`) с рекомендацией миграции на ESM.
- В логах остаётся предупреждение `unable to find package.json for @livekit/components-styles`, не влияет на запуск/сборку.

---

## Code Review #2 (2026-03-08, ручной — после фиксов)

**Ревьюер:** Claude (chat)
**Предыдущие ревью:** CR #1 (9 замечаний, все зафиксированы)

### HIGH

**CR2-1. `stories` pattern в `main.js` исключает штатное расположение stories из спеки**
Файл: `.storybook/main.js:6`
Паттерн `'./stories/**/*.stories.@(js|jsx)'` сканирует только `.storybook/stories/`. Спека CLB-S05 (секция «Архитектура и структура») явно указывает stories в `app/javascript/components/*.stories.jsx`. Задачи T038/T039 предполагают co-located stories рядом с продакшен-компонентами (например, `AiVoiceToggle.stories.jsx` рядом с `AiVoiceToggle.jsx`). Текущий паттерн их не найдёт.
CR-7 правильно убрал инфра-story из production-папки, но при этом убрал и паттерн сканирования `../app/javascript/`.
**Фикс:** добавить второй паттерн `'../app/javascript/**/*.stories.@(js|jsx)'` в массив `stories`.

**CR2-2. Мок `LiveKitRoom` вызывает `onError` при `connect=false` — неверная семантика SDK**
Файл: `.storybook/mocks/livekit-components-react.jsx:161-165`
В реальном LiveKit `connect=false` — валидное состояние (pre-join, отложенное подключение). Мок трактует это как ошибку: `onError(new Error('LiveKit mock: connect=false'))`. При написании stories для `RoomApp` (T039), где нужно тестировать idle/pre-join состояния, это вызовет ложный переход в error state.
**Фикс:** убрать автоматический вызов `onError` при `connect=false`. Для тестирования ошибок использовать отдельный сценарий.

**CR2-3. `useTrackToggle` не пропагирует state-изменения между потребителями**
Файл: `.storybook/mocks/livekit-components-react.jsx:119-123`
`toggle()` мутирует `state.trackState[source]` и вызывает локальный `setEnabled()`, но другие компоненты с тем же `source` не перерендериваются. В production LiveKit track state шарится. В T039 stories для `VideoRoom` (где `ParticipantGrid` и `CustomControlBar` оба потребляют track state) они тихо рассинхронятся.
**Фикс:** использовать `useSyncExternalStore` или event-bus для уведомления всех подписчиков при toggle.

### MEDIUM

**CR2-4. `useTracks` игнорирует `withPlaceholder` — тайлы без видео не отображаются**
Файл: `.storybook/mocks/livekit-components-react.jsx:96-108`
Production `VideoRoom.jsx:17` вызывает `useTracks([{ source: Track.Source.Camera, withPlaceholder: true }, ...])`. Мок фильтрует только по `source`, без генерации placeholder-записей. В реальном LiveKit `withPlaceholder: true` создаёт тайлы для участников без опубликованного трека. В T039 stories для `VideoRoom` раскладка участников будет неполной.
**Фикс:** при `withPlaceholder: true` генерировать placeholder-трек для каждого участника из `state.participants`, у которого нет реального трека данного source.

**CR2-5. `scenarioVersion` в deps `useTrackToggle` — мёртвый код, синхронизация держится на `key` трюке**
Файл: `.storybook/mocks/livekit-components-react.jsx:115`
`state.scenarioVersion` — мутабельное число на уровне модуля, не React state. React не детектирует его изменения. Effect перезапускается только потому, что декоратор в `preview.jsx:13` использует `key={scenarioName}`, форсируя полный remount. Если кто-то уберёт `key` из декоратора — переключение сценариев тихо сломается. Код создаёт ложное впечатление реактивности.
**Фикс:** либо убрать `scenarioVersion` из deps и добавить комментарий что sync работает через key-remount, либо перевести state на `useSyncExternalStore`.

**CR2-6. Сценарии `connecting`/`connectionError`/`disconnected` оставляют default trackState (mic=on, camera=on)**
Файл: `.storybook/mocks/scenarios.js:28-37`
Эти сценарии не устанавливают `trackState`. После `__resetLiveKitMockState()` остаются дефолты: `mic=true, camera=true`. В story с disconnected-сценарием `useTrackToggle` покажет «микрофон включён» — вводящее в заблуждение визуальное состояние.
**Фикс:** добавить `trackState: { microphone: false, camera: false, screenShare: false }` для `connecting`, `connectionError`, `disconnected`.

**CR2-7. `globalTypes.defaultValue` deprecated в Storybook 8 — дефолт toolbar может не применяться**
Файл: `.storybook/preview.jsx:31`
`defaultValue` в `globalTypes` deprecated начиная со Storybook 7. В Storybook 8 рекомендуется `initialGlobals` на верхнем уровне preview config. Текущее поведение зависит от minor-версии и может молча дефолтить в `undefined` вместо `'connectedHost'`.
**Фикс:** заменить на `initialGlobals: { livekitScenario: 'connectedHost' }` в объекте preview.

### LOW

**CR2-8. CommonJS `main.js` — Storybook предупреждает о миграции на ESM**
Файл: `.storybook/main.js`
Используются `require()` / `module.exports`. Storybook 8 рекомендует ESM-формат. Подтверждено в логах. Не блокирует, но шумит.

**CR2-9. `@livekit/components-styles` импортируется без mock-alias**
Файл: `.storybook/preview.jsx:3`
Загружается реальный CSS-пакет с селекторами `[data-lk-theme]`, `.lk-*`. В мок-среде часть правил не матчится — возможен визуальный шум. Не критично.

**CR2-10. Singleton state на уровне модуля — интерференция stories в Docs mode**
Файл: `.storybook/mocks/livekit-components-react.jsx:57-66`
Весь mock state — singleton. Если Storybook рендерит несколько stories одновременно (Docs page), они шарят и мутируют одно состояние. Side-by-side сравнение разных сценариев будет ломаться.

### Сводка по AC (после ревью #2)

| AC | Статус | Блокер |
|----|--------|--------|
| Storybook запускается в Docker | ✅ | — |
| `build-storybook` без ошибок | ✅ | — |
| Не ломает build/build:dev | ✅ | — |
| `@storybook/react-vite` 8.x | ✅ | — |
| Глобальные стили без ручного импорта | ✅ | — |
| Tailwind 4 рендерится | ✅ | — |
| Моки LiveKit | ⚠️ Частично | CR2-2 (onError семантика), CR2-3 (state sync), CR2-4 (placeholders) |
| Docker порт проброшен | ✅ | — |
| Документация | ✅ | — |

### Динамика относительно CR #1

| Метрика | CR #1 | CR #2 |
|---------|-------|-------|
| CRITICAL | 1 | 0 |
| HIGH | 3 | 3 |
| MEDIUM | 3 | 4 |
| LOW | 2 | 3 |
| **Итого** | **9** | **10** |

CR #1 нашёл 1 CRITICAL (Tailwind не работает вообще) + 3 HIGH (gitignore, argTypesRegex, useTracks). Все были зафиксированы.
CR #2 не нашёл CRITICAL, но обнаружил 3 новых HIGH в mock-слое, которые станут блокерами для T038/T039. Основная проблема сместилась: инфраструктура (Storybook, Tailwind, Docker) в порядке, но mock-layer недостаточно совместим с production API для написания полноценных stories.

**Вердикт:** инфраструктура стабильна, но mock-слой нуждается в доработке до начала T039. CR2-1 (stories pattern) — фикс в 1 строку, блокирует T038/T039. CR2-2 и CR2-3 — блокируют T039 (LiveKit-зависимые stories).

---

## Результаты выполнения (2026-03-08, Codex fix pass #3)

### Закрытые HIGH из CR #2

- CR2-1: в `.storybook/main.js` возвращён паттерн для co-located stories в `app/javascript` (добавлен вместе с `.storybook/stories`).
- CR2-2: в моке `LiveKitRoom` убран ложный `onError` при `connect=false`; `connect=false` теперь валидное pre-join состояние.
- CR2-3: `useTrackToggle` переведён на общий reactive-store (`useSyncExternalStore`), чтобы состояние треков синхронно обновлялось во всех потребителях.

### Дополнительно закрыто (анти-регресс для следующего ревью)

- CR2-4: `useTracks` теперь поддерживает `withPlaceholder` и добавляет placeholder-треки для участников без опубликованного видео.
- CR2-5: удалена хрупкая логика `scenarioVersion`; синхронизация идёт через store subscriptions, а не через `key`-ремаунт.
- CR2-6: для `connecting` / `connectionError` / `disconnected` добавлен явный `trackState` с выключенными mic/camera/screenshare.
- CR2-7: в `preview.jsx` заменено deprecated `globalTypes.defaultValue` на `initialGlobals`.
- Дополнительно: моки расширены под актуальный API компонентов (`useConnectionState`, `ConnectionState`) для совместимости с текущим `AiVoiceToggle`.

### Изменённые файлы

- `.storybook/main.js`
- `.storybook/preview.jsx`
- `.storybook/mocks/livekit-client.js`
- `.storybook/mocks/livekit-components-react.jsx`
- `.storybook/mocks/scenarios.js`

### Проверки (Docker-only)

- `docker compose run --rm app npm run build` — OK
- `docker compose run --rm app npm run build:dev` — OK
- `docker compose run --rm app npm run build-storybook` — OK
- `docker compose up -d storybook` + `curl -I http://localhost:6006` — `HTTP/1.1 200 OK`

Наблюдаемые предупреждения:

- `WARN unable to find package.json for @livekit/components-styles` (не блокирует сборку/запуск).
- `WARN No story files found for pattern app/javascript/**/*.stories...` — ожидаемо до выполнения T038/T039 (co-located stories ещё не добавлены).

### Актуальный статус AC (после fix pass #3)

| AC | Статус | Комментарий |
|----|--------|-------------|
| Storybook запускается в Docker | ✅ | `docker compose up -d storybook`, HTTP 200 на `localhost:6006` |
| `build-storybook` без ошибок | ✅ | `docker compose run --rm app npm run build-storybook` |
| Не ломает build/build:dev | ✅ | Обе сборки проходят в Docker |
| `@storybook/react-vite` 8.x | ✅ | Зафиксирован в `package.json` |
| Глобальные стили без ручного импорта | ✅ | Подключение в `.storybook/preview.jsx` |
| Tailwind 4 рендерится | ✅ | Через `@tailwindcss/vite` в `viteFinal` |
| Моки LiveKit | ✅ | Синхронный store + `withPlaceholder` + корректная семантика `connect=false` |
| Docker порт проброшен | ✅ | `6006:6006` |
| Документация | ✅ | README + `docs/4. guides/storybook_guide.md` |
| `PROD-SMOKE-PLAYWRIGHT: N/A` | ✅ | Инфраструктурная Storybook-задача без изменений runtime-поведения продукта |

### Динамика относительно CR #2 (по выполненным фиксам)

| Метрика | Было в CR #2 | После fix pass #3 |
|---------|--------------|-------------------|
| CRITICAL | 0 | 0 |
| HIGH | 3 | 0 |
| MEDIUM | 4 | 0 |
| LOW | 3 | 2-3 (только неблокирующие предупреждения) |

---

## Code Review #3 (2026-03-08, ручной — после fix pass #3)

**Ревьюер:** Claude (chat)
**Предыдущие ревью:** CR #1 (9 замечаний, все зафиксированы), CR #2 (10 замечаний, зафиксированы в pass #3)

### Методология

Прочитан весь код Storybook-инфраструктуры (`.storybook/`, docker-compose, package.json, gitignore, guide) и все production-компоненты, потребляющие LiveKit (`VideoRoom.jsx`, `AiVoiceToggle.jsx`, `CustomControlBar.jsx`, `RoomApp.jsx`). Каждый мок сверен с реальным API, который он подменяет. Фиксы из CR #2 верифицированы.

### Статус фиксов CR #2

Все 7 заявленных фиксов из pass #3 подтверждены:
- CR2-1 (stories pattern) — ✅ два паттерна в `main.js:6-7`
- CR2-2 (onError при connect=false) — ✅ убран
- CR2-3 (useTrackToggle sync) — ✅ `useSyncExternalStore` + `updateStore()`
- CR2-4 (withPlaceholder) — ✅ placeholder-треки генерируются
- CR2-5 (scenarioVersion) — ✅ удалён, sync через store
- CR2-6 (trackState для connecting/error/disconnected) — ✅ `mic: false, camera: false, screenShare: false`
- CR2-7 (initialGlobals) — ✅ `preview.jsx:38-40`

### HIGH

**CR3-1. `__resetLiveKitMockState()` уничтожает event-хэндлеры компонентов при переключении сценария**
Файл: `.storybook/mocks/livekit-components-react.jsx:130` → `room.__reset()` → `bus.clear()`

Цепочка: пользователь переключает сценарий в toolbar → `applyLiveKitScenario()` → `__resetLiveKitMockState()` → `storeState.room.__reset()` → `bus.clear()` (строка 49). Все обработчики, зарегистрированные компонентами через `room.on()`, удаляются.

Ключевая проблема: объект `room` — тот же (ссылка не меняется), поэтому React-эффекты в `LiveKitRoom` (строки 234-250) и `CustomControlBar` (строки 64-65 в production) **не перезапускаются** — хэндлеры `onDisconnected`, `onReconnecting`, `RoomEvent.Reconnecting/Disconnected` **навсегда потеряны**.

Результат: после переключения сценария `room.disconnect()` не триггерит `onDisconnected`, `RoomEvent.Reconnecting` не триггерит `resetLeaveFlow()`.

**Фикс:** не вызывать `bus.clear()` в `__reset()`, или создавать новый room-объект при reset (тогда React-эффекты перезапустятся по изменению ссылки).

---

**CR3-2. `LiveKitRoom` mock вызывает `onConnected` через `useEffect` — бесконечный ре-рендер с нестабильными коллбеками**
Файл: `.storybook/mocks/livekit-components-react.jsx:252-256`

```jsx
React.useEffect(() => {
  if (connect && typeof onConnected === 'function') {
    onConnected();
  }
}, [connect, onConnected]);
```

Production `VideoRoom.jsx:109` передаёт `onConnected={onReconnected}`, где `onReconnected` = `handleReconnected` из `RoomApp.jsx:124-126` — **не обёрнут в `useCallback`**. Каждый рендер RoomApp создаёт новую ссылку → deps эффекта меняются → `onConnected()` вызывается → `setRoomState(prev => ({...prev, status: 'connected'}))` → новый объект state → ре-рендер RoomApp → новая ссылка → **бесконечный цикл**.

С `fn()` из `@storybook/test` (стабильная ссылка) проблема не проявится, но при написании stories через `RoomApp` или с инлайн-коллбеками — гарантированный infinite loop.

**Фикс:** сохранить `onConnected` в ref, вызывать один раз при mount (если `connect=true`):
```jsx
const onConnectedRef = React.useRef(onConnected);
onConnectedRef.current = onConnected;
React.useEffect(() => {
  if (connect) onConnectedRef.current?.();
}, [connect]);
```

---

**CR3-3. `LiveKitRoom` mock не обрабатывает `onError` — error-сценарии молчат**
Файл: `.storybook/mocks/livekit-components-react.jsx:230`

Production `VideoRoom.jsx:108` передаёт `onError={onError}` в `LiveKitRoom`. В моке `onError` попадает в `...rest` и нигде не используется. В T039 при написании stories для error-сценариев `RoomApp` (status=error) — `onError` не будет вызван, переход в error state невозможен через mock.

**Фикс:** деструктурировать `onError`, вызывать при error-сценариях или предоставить способ тригерить (`room.simulateError()`).

### MEDIUM

**CR3-4. `publishData` mock мгновенно эхо-ит `DataReceived` — семантическое расхождение с production**
Файл: `.storybook/mocks/livekit-components-react.jsx:44-45` (через `createRoomMock`)

```js
publishData: async (payload, options) => {
  bus.emit(RoomEvent.DataReceived, payload, { identity: 'ai-agent' }, ...);
}
```

В production `publishData` отправляет данные удалённым участникам; отправитель **не получает** `DataReceived`. Мок эхо-ит сообщение обратно с `identity: 'ai-agent'`.

Сейчас безвредно: `AiVoiceToggle` фильтрует по `message.type === 'ai_speaking_state'`, а publishData отправляет `type: 'set_ai_speaking'` — типы не совпадают, эхо игнорируется. Но если story-автор отправит payload с `type: 'ai_speaking_state'` — получится бесконечный цикл: publish → receive → handler → publish → ...

**Фикс:** убрать авто-эхо из `publishData`. Для симуляции AI-ответов использовать явный `room.emit(RoomEvent.DataReceived, ...)` в story/decorator.

---

**CR3-5. `applyLiveKitScenario` дважды обновляет store — двойной notify listeners**
Файл: `.storybook/mocks/scenarios.js:61-62`

```js
__resetLiveKitMockState();                    // updateStore() + notifyStoreUpdated()
__setLiveKitMockState(LIVEKIT_SCENARIOS[name]); // updateStore() + notifyStoreUpdated()
```

Два синхронных вызова `notifyStoreUpdated()` → все подписчики `useSyncExternalStore` уведомляются дважды → потенциально двойной ре-рендер (React может смержить, но не гарантировано для синхронных external store уведомлений).

**Фикс:** заменить на один вызов `updateStore()` с финальным состоянием, или добавить batching (один notify в конце).

---

**CR3-6. `useTracks` mock игнорирует второй аргумент `options`**
Файл: `.storybook/mocks/livekit-components-react.jsx:154`

Сигнатура: `useTracks(definitions = [])`. Production вызов: `useTracks([...], { onlySubscribed: false })`. Опция `onlySubscribed` молча отбрасывается. `onlySubscribed: false` — пермиссивная настройка (показывать все треки), поэтому сейчас не ломает. Но если будущая story захочет `onlySubscribed: true` (фильтрация по подписке) — мок не отреагирует.

**Фикс:** принять второй аргумент, документировать как unsupported, или добавить базовую фильтрацию.

### LOW

**CR3-7. CommonJS `main.js` — Storybook 8 предупреждает о миграции на ESM**
Файл: `.storybook/main.js`
Повтор CR2-8. `require()`/`module.exports` вместо `import`/`export`. Шум в логах, не блокирует.

**CR3-8. `@livekit/components-styles` импортируется без alias-мока**
Файл: `.storybook/preview.jsx:3`
Повтор CR2-9. Реальный CSS с селекторами `[data-lk-theme]`, `.lk-*` — часть правил не матчится в мок-среде. Визуальный шум.

**CR3-9. `viteFinal` alias merge хрупок — предполагает array-формат**
Файл: `.storybook/main.js:21-23`
```js
const alias = Array.isArray(config.resolve?.alias) ? config.resolve.alias : [];
```
Если Storybook/Vite в будущей версии переключится на object-формат для `resolve.alias`, все внутренние alias будут молча отброшены (fallback на пустой `[]`). Сейчас работает, т.к. `@storybook/react-vite` 8.x использует array-формат.

### Сводка по AC (после CR #3)

| AC | Статус | Блокер |
|----|--------|--------|
| Storybook запускается в Docker | ✅ | — |
| `build-storybook` без ошибок | ✅ | — |
| Не ломает build/build:dev | ✅ | — |
| `@storybook/react-vite` 8.x | ✅ | — |
| Глобальные стили без ручного импорта | ✅ | — |
| Tailwind 4 рендерится | ✅ | — |
| Моки LiveKit | ⚠️ Частично | CR3-1 (event bus), CR3-2 (infinite loop), CR3-3 (onError) |
| Docker порт проброшен | ✅ | — |
| Документация | ✅ | — |

### Динамика по ревью

| Метрика | CR #1 | CR #2 | CR #3 |
|---------|-------|-------|-------|
| CRITICAL | 1 | 0 | 0 |
| HIGH | 3 | 3 | 3 |
| MEDIUM | 3 | 4 | 3 |
| LOW | 2 | 3 | 3 |
| **Итого** | **9** | **10** | **9** |

### Анализ динамики

Фиксы CR #2 подтверждены — `useSyncExternalStore`, `withPlaceholder`, `initialGlobals`, корректные trackState для non-connected сценариев — всё на месте. Инфраструктура (Storybook, Tailwind, Docker, esbuild-совместимость) **стабильна и полностью закрыта**.

Новые 3 HIGH — **всё ещё в mock-слое**, но на более глубоком уровне:
- CR #2 нашёл проблемы API-совместимости (useTracks без фильтрации, onError при connect=false, shared state без sync)
- CR #3 нашёл проблемы **lifecycle** (event bus lifecycle, effect-deps infinite loop, missing error propagation)

**Тренд:** каждое ревью копает глубже. Инфраструктура больше не генерирует замечаний. Проблемы сместились в тонкости mock-lifecycle, которые проявятся только при написании production-компонентных stories (T038/T039).

**Вердикт:** для AC задачи T037 («базовая инфраструктура моков LiveKit, на которую могут опираться stories») — моки работают для простых stories, но содержат lifecycle-баги, которые сломают stories для `VideoRoom`/`RoomApp`. CR3-1 и CR3-2 — блокеры для T039. Рекомендуется зафиксировать HIGH до начала T039, MEDIUM — по ходу.

---

## Результаты выполнения (2026-03-08, Codex fix pass #4)

### Закрытые HIGH из CR #3

- CR3-1: устранена потеря event-handlers при смене сценария. Сброс/применение сценария переведён на атомарную замену store (`__replaceLiveKitMockState`) с созданием нового room mock, без `bus.clear()` на живом room-объекте.
- CR3-2: устранён риск бесконечного re-render в `LiveKitRoom` на нестабильных коллбэках. `onConnected` теперь вызывается по переходу `connectionState -> connected` через `ref`, а не по deps `[onConnected]`.
- CR3-3: добавлена обработка `onError` в `LiveKitRoom` через store-состояние `error`; error-сценарии теперь доставляют callback в consumer (`RoomApp`/`VideoRoom` stories).

### Дополнительно закрыто (анти-регресс для следующего ревью)

- CR3-4: `publishData` больше не эхо-эмитит `RoomEvent.DataReceived`; сохранена production-подобная семантика (данные не возвращаются отправителю автоматически).
- CR3-5: `applyLiveKitScenario()` переведён на single update (`__replaceLiveKitMockState`) вместо двух последовательных notify.
- CR3-6: `useTracks` теперь принимает второй аргумент `options` и поддерживает `onlySubscribed` (базовая фильтрация).
- CR3-9: `viteFinal` в `.storybook/main.js` сделан устойчивым к `resolve.alias` в array/object формате, без потери существующих alias.

### Изменённые файлы

- `.storybook/mocks/livekit-components-react.jsx`
- `.storybook/mocks/scenarios.js`
- `.storybook/main.js`

### Проверки (Docker-only, в этом pass)

- `docker compose run --rm app sh -lc "npm run build && npm run build:dev && npm run build-storybook"` — OK
- `docker compose up -d storybook` + `curl -I http://localhost:6006` — `HTTP/1.1 200 OK`

Наблюдаемые предупреждения:

- `WARN unable to find package.json for @livekit/components-styles` (не блокирует).
- `WARN No story files found for pattern app/javascript/**/*.stories...` (ожидаемо до T038/T039).

### Актуальный статус AC (после fix pass #4)

| AC | Статус | Комментарий |
|----|--------|-------------|
| Storybook запускается в Docker | ✅ | `docker compose up -d storybook`, HTTP 200 на `localhost:6006` |
| `build-storybook` без ошибок | ✅ | `docker compose run --rm app npm run build-storybook` |
| Не ломает build/build:dev | ✅ | Комбинированный прогон в одном docker run проходит |
| `@storybook/react-vite` 8.x | ✅ | `@storybook/react-vite` зафиксирован |
| Глобальные стили без ручного импорта | ✅ | `preview.jsx` |
| Tailwind 4 рендерится | ✅ | `@tailwindcss/vite` в `viteFinal` |
| Моки LiveKit | ✅ | Закрыты lifecycle-blockers CR3-1/2/3 + синхронизация через external store |
| Docker порт проброшен | ✅ | `6006:6006` |
| Документация | ✅ | README + `docs/4. guides/storybook_guide.md` |
| `PROD-SMOKE-PLAYWRIGHT: N/A` | ✅ | Инфраструктурная Storybook-задача без runtime-изменений продукта |

### Примечание

В этом проходе выполнены код-фиксы и валидация сборок/доступности Storybook. Отдельный внешний ручной code review после pass #4 ещё не проводился.

---

## Code Review #4 (2026-03-08, ручной — после fix pass #4)

**Ревьюер:** Claude (chat, отдельный контекст)
**Предыдущие ревью:** CR #1 (9 замечаний → все зафиксированы), CR #2 (10 замечаний → все зафиксированы в pass #3), CR #3 (9 замечаний → 7 зафиксированы в pass #4)

### Методология

Полная вычитка всех файлов Storybook-инфраструктуры (`.storybook/main.js`, `preview.jsx`, `mocks/livekit-components-react.jsx`, `mocks/livekit-client.js`, `mocks/scenarios.js`, `stories/StorybookInfrastructure.stories.jsx`) и всех production-потребителей LiveKit (`VideoRoom.jsx`, `AiVoiceToggle.jsx`, `CustomControlBar.jsx`, `RoomApp.jsx`, `LeaveActionDialog.jsx`). Каждый мок-хук и мок-компонент сверен с реальным API, который он подменяет. Все 7 фиксов из pass #4 верифицированы. Проверены lifecycle-сценарии: scenario switch, disconnect, error propagation, track toggle sync, data publish/receive.

### Статус фиксов CR #3

Все 7 заявленных фиксов подтверждены:
- CR3-1 (event bus lifecycle) — ✅ `__replaceLiveKitMockState` создаёт новый room через `createBaseState()`, старый bus не затирается; React-эффекты в `LiveKitRoom` / `AiVoiceToggle` / `CustomControlBar` корректно перерегистрируются по deps `[room, ...]`
- CR3-2 (infinite re-render) — ✅ `onConnected` вызывается через ref + `previousConnectionStateRef` transition detection (строки 292-338)
- CR3-3 (onError) — ✅ `onError` деструктурирован, вызывается через ref при появлении `error` в store (строки 341-360)
- CR3-4 (publishData echo) — ✅ `publishData` только записывает в store `lastPublishedData`, без авто-эмита `DataReceived` (строки 84-92)
- CR3-5 (double notify) — ✅ `applyLiveKitScenario` вызывает один `__replaceLiveKitMockState` → один `updateStore` → один `notifyStoreUpdated` (scenarios.js:62)
- CR3-6 (useTracks options) — ✅ второй аргумент `options` принимается, `onlySubscribed` поддерживается (строки 203-258)
- CR3-9 (viteFinal alias format) — ✅ обработка и array и object формата `resolve.alias` (main.js:34-41)

### CRITICAL

Нет.

### HIGH

Нет.

### MEDIUM

**CR4-1. Event bus `emit()` не ловит исключения — один сбойный handler убивает все последующие**
Файл: `.storybook/mocks/livekit-components-react.jsx:61-65`

```js
emit(eventName, ...args) {
  handlers.forEach((handler) => handler(...args));
}
```

`forEach` пропагирует throw из первого handler'а и прерывает цепочку. В production LiveKit SDK используется EventEmitter с обработкой ошибок. При `room.disconnect()` на `RoomEvent.Disconnected` зарегистрированы два handler'а: `onDisconnected` (от `LiveKitRoom`, строка 307) и `handleRoomStatusChange` (от `CustomControlBar`, строка 64-65). Если первый бросит исключение, второй (`resetLeaveFlow`) не сработает — UI останется в состоянии "Leaving..." без возможности восстановления.

Сейчас все handler'ы — простые setState, не бросают. Но при написании error-scenario stories для T039 это может стать проблемой.

**Фикс:** обернуть каждый handler в try-catch:
```js
handlers.forEach((handler) => {
  try { handler(...args); } catch (e) { console.error(`[LiveKitMock] Event handler error (${eventName}):`, e); }
});
```

---

**CR4-2. Mock room не эмитит `RoomEvent.Connected` при подключении — асимметрия с disconnect**
Файл: `.storybook/mocks/livekit-components-react.jsx:69-98`

`room.disconnect()` (строка 76-82) эмитит `RoomEvent.Disconnected`. Но нигде не эмитится `RoomEvent.Connected`. `RoomEvent.Connected` определён в `livekit-client.js:4`, но room-объект никогда его не fire'ит.

`LiveKitRoom` mock обрабатывает подключение через `onConnected` prop + `previousConnectionStateRef` (строки 323-338) — это работает. Но компонент, который слушает `room.on(RoomEvent.Connected, ...)` напрямую (а не через prop), не получит событие.

Текущие production-компоненты не используют `room.on(Connected, ...)`, но паттерн `room.on(Disconnected)` уже используется в `CustomControlBar:64`, и симметричный `room.on(Connected)` — логичное ожидание для story-авторов.

**Фикс:** эмитить `RoomEvent.Connected` при переходе `connectionState → Connected` (например, в `LiveKitRoom` effect рядом с `onConnected` вызовом, или в store update middleware).

---

**CR4-3. `useTrackToggle` возвращает неполный shape — отсутствуют `pending` и `track`**
Файл: `.storybook/mocks/livekit-components-react.jsx:260-278`

Mock возвращает `{ enabled, toggle }`. Real `@livekit/components-react` `useTrackToggle` возвращает `{ enabled, toggle, pending, track }`. Если T038/T039 story или custom component обратится к `pending` (для показа индикатора переключения) — получит `undefined`, что может привести к неожиданному rendering.

`CustomControlBar` деструктурирует только `{ enabled, toggle }` — текущий код не ломается. Но AC T037 говорит «базовая инфраструктура моков, на которую могут опираться stories» — неполный shape может запутать story-авторов.

**Фикс:** добавить `pending: false, track: null` в возвращаемый объект.

### LOW

**CR4-4. `main.js` alias DRY violation — array и object ветки задают aliases независимо**
Файл: `.storybook/main.js:24-41`

Array-формат использует `storybookAliases` (строки 24-33), а object-формат (строки 38-40) — хардкод тех же путей. При добавлении нового alias нужно обновить оба места. Несогласованность при рефакторинге.

**CR4-5. `useConnectionState(room)` — аргумент игнорируется**
Файл: `.storybook/mocks/livekit-components-react.jsx:199-201`

`AiVoiceToggle.jsx:11` вызывает `useConnectionState(room)`. Mock не принимает аргумент. С единственным room в mock — безвредно, но не соответствует API сигнатуре.

**CR4-6. CommonJS `main.js` — Storybook 8 предупреждает о миграции на ESM**
Файл: `.storybook/main.js`
Повтор CR2-8 / CR3-7. `require()` / `module.exports` → шум в логах.

**CR4-7. `@livekit/components-styles` импортируется без alias-мока**
Файл: `.storybook/preview.jsx:3`
Повтор CR2-9 / CR3-8. Реальный CSS с `[data-lk-theme]` / `.lk-*` селекторами — визуальный шум в мок-среде.

**CR4-8. LiveKit decorator применяется глобально ко ВСЕМ stories, включая не-LiveKit**
Файл: `.storybook/preview.jsx:57`
`decorators: [withLiveKitScenario]` — каждая story получает `applyLiveKitScenario()` при mount, даже `StorybookInfrastructure.stories.jsx`, которая не использует LiveKit. Лишний overhead и потенциально запутывающий toolbar для stories без LiveKit-зависимостей.

**CR4-9. `applyLiveKitScenario` тихо fallback на `connectedHost` при неизвестном сценарии**
Файл: `.storybook/mocks/scenarios.js:62`
`LIVEKIT_SCENARIOS[name] || LIVEKIT_SCENARIOS.connectedHost` — typo в имени сценария молча подменяется на дефолт без warning. Может запутать story-автора.

### Сводка по AC (после CR #4)

| AC | Статус | Блокер |
|----|--------|--------|
| Storybook запускается в Docker | ✅ | — |
| `build-storybook` без ошибок | ✅ | — |
| Не ломает build/build:dev | ✅ | — |
| `@storybook/react-vite` 8.x | ✅ | 8.6.14 |
| Глобальные стили без ручного импорта | ✅ | — |
| Tailwind 4 рендерится | ✅ | `@tailwindcss/vite` в `viteFinal` |
| Моки LiveKit | ✅ | Базовая инфраструктура полноценна; CR4-1/2/3 — polish для robustness |
| Docker порт проброшен | ✅ | 6006:6006 |
| Документация | ✅ | README + `storybook_guide.md` |
| `PROD-SMOKE-PLAYWRIGHT: N/A` | ✅ | — |

### Динамика по ревью

| Метрика | CR #1 | CR #2 | CR #3 | CR #4 |
|---------|-------|-------|-------|-------|
| CRITICAL | 1 | 0 | 0 | 0 |
| HIGH | 3 | 3 | 3 | 0 |
| MEDIUM | 3 | 4 | 3 | 3 |
| LOW | 2 | 3 | 3 | 6 |
| **Итого** | **9** | **10** | **9** | **9** |

### Анализ динамики

**Качество значительно улучшилось.** Впервые за 4 ревью — **0 HIGH и 0 CRITICAL**.

Эволюция по ревью:
- **CR #1:** Tailwind не работает (CRITICAL), gitignore, argTypesRegex, API расхождения → фундаментальные проблемы инфраструктуры
- **CR #2:** API-совместимость моков (onError семантика, state sync, placeholders) → фиксы перевели store на `useSyncExternalStore`
- **CR #3:** Lifecycle-баги (event bus clear, infinite re-render, error propagation) → фиксы в pass #4 закрыли все 3 HIGH
- **CR #4:** Осталось только polish-уровень — exception safety, API shape completeness, DRY

Инфраструктура (Storybook, Tailwind, Docker, esbuild-совместимость) стабильна с CR #2 и не генерирует новых замечаний. Mock-слой прошёл через 3 итерации глубокого рефакторинга и теперь корректно обрабатывает: reactive state (`useSyncExternalStore`), callback stability (refs), lifecycle (new room on scenario switch), placeholders, error propagation, track sync between consumers.

**Вердикт:** Задача T037 может быть закрыта. Mock-инфраструктура достаточна для начала T038/T039. Оставшиеся 3 MEDIUM (exception safety, Connected event, shape completeness) — рекомендуется зафиксировать в рамках T039, когда будут написаны реальные stories и проблемы проявятся (или не проявятся) на практике.
