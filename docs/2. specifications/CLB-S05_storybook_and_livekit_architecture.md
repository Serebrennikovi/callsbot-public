# Функциональная спецификация: Storybook каталог UI и расширение LiveKit архитектуры

**ID:** CLB-S05
**Статус:** draft
**Версия:** 1.1
**Дата:** 2026-03-08

---

## Цель

Собрать единый и воспроизводимый каталог UI-состояний CallsBot через Storybook, чтобы ускорить разработку, ревью и отладку React-острова видеокомнаты без обязательного запуска полного e2e-сценария.

Дополнительно устранить пробел в документации: расширить `CLB-architecture.md` отдельной подробной секцией про LiveKit (что уже реализовано, как работает, какие границы/ограничения, какие режимы и точки интеграции используются в проекте).

---

## Scope

### Входит:
- Подключение Storybook в проекте CLB как dev-инструмента для локальной разработки UI.
- Базовая конфигурация Storybook v8.x с фиксированным builder `@storybook/react-vite` (framework + builder + scripts + decorators).
- Базовый mock-layer для LiveKit-зависимых компонентов (`useRoomContext`, room events, publishData), чтобы stories были изолированы от реального сервера.
- Набор stories для ключевых компонентов видеокомнаты и связанных UX-состояний.
- Фикстуры/моки для сценариев, которые зависят от LiveKit context или network-состояний, размещённые в `.storybook/mocks/`.
- Документирование сценариев использования Storybook для разработчика (как запустить, где смотреть, как добавлять новые stories).
- Запуск Storybook через Docker-контур проекта (без требования локального Node вне контейнера).
- Расширение `docs/CLB-architecture.md` секцией `LiveKit в CallsBot` с детализацией:
  - контуров системы и ролей;
  - жизненного цикла комнаты;
  - токенов, прав и модели доступа;
  - realtime-событий и поведения UI;
  - связки с Python AI Agent;
  - operational ограничений и практик диагностики.
- Ссылочная синхронизация между `CLB-architecture.md`, `CLB-S01`, `CLB-S02`, `CLB-S03`, `sdk_reference.md`.

### Не входит:
- Изменение продуктового поведения звонка, API или БД-схем.
- Редизайн UI или внедрение новой дизайн-системы.
- Публикация Storybook во внешний интернет/отдельный хостинг.
- CI/CD пайплайн для автопубликации Storybook.
- Переписывание существующих компонент с нуля ради Storybook.

---

## Осознанное решение по Scope

Storybook-контур (`T037–T039`) и расширение архитектурной документации LiveKit (`T040`) объединены в одну спеку **осознанно** как единый dev-enablement инкремент: одновременно улучшаются инженерный цикл разработки UI и качество технической документации по LiveKit.

---

## User Flow

1. Разработчик запускает Storybook через Docker (например: `docker compose run --rm --service-ports app npm run storybook`).
2. Открывает локальный Storybook URL и выбирает раздел CallsBot Room UI.
3. Проверяет нужное состояние компонента (happy path/error/loading/host/guest).
4. Вносит изменения в компонент и моментально сверяет поведение в Storybook.
5. При изменениях в LiveKit-потоке сверяет раздел `LiveKit в CallsBot` в архитектуре.

---

## Архитектура и структура

### Storybook (новый dev-контур)

```
.storybook/
├── main.(js|ts)
├── preview.(js|ts)
├── manager.(js|ts)            # опционально
└── mocks/
    ├── livekit.(js|ts)
    └── scenarios.(js|ts)

app/javascript/
└── components/
    └── *.stories.jsx
```

### Минимальный набор покрываемых stories

- `GuestJoinForm`
  - valid name
  - validation error
  - submitting/loading
- `ErrorDisplay`
  - generic error
  - retry path
- `LeaveActionDialog`
  - idle state
  - leaving state
  - ending state
  - API error state
- `AiVoiceToggle` (через LiveKit mock wrappers)
  - host enabled/disabled/pending
  - guest indicator
- `CustomControlBar`
  - guest controls
  - host controls (с AI и leave-flow)
  - disabled/pending states
- `VideoRoom` (через mock wrappers)
  - connecting
  - connected (participants present)
  - reconnecting/disconnected/error surface
- `RoomApp` (через network/livekit mock wrappers)
  - idle
  - joining
  - connected
  - error
  - ended
- `ErrorBoundary`
  - fallback UI state

### Принципы мока и изоляции

- Storybook не должен требовать реального подключения к LiveKit server.
- Состояния LiveKit и network моделируются фикстурами/моками.
- Моки расположены в `.storybook/mocks/` и импортируются только в storybook-контуре.
- Моки не должны протекать в production bundle.
- Все stories детерминированы и воспроизводимы.

### Расширение `CLB-architecture.md`

Добавляется отдельная структурированная секция `LiveKit в CallsBot` с подпунктами:

1. Роль LiveKit в системе (что обслуживает, где границы ответственности Rails/LiveKit/Agent).
2. Room lifecycle:
   - создание Room DB-записи;
   - lazy create комнаты в LiveKit при первом join;
   - завершение (`disconnect` vs `end for everyone`/delete_room);
   - cleanup-синхронизация.
3. Токены и права:
   - guest token;
   - host token (`roomAdmin`);
   - ограничения и auth-проверки.
4. Realtime-события и UI:
   - `Reconnecting`, `Reconnected`, `Disconnected`;
   - expected UX-поведение.
5. AI-интеграция:
   - host-only `set_ai_speaking`;
   - STT/realtime режимы агента;
   - итоговые summary flow.
6. Operational:
   - ключевые env-переменные;
   - типовые failure-сценарии;
   - что и где смотреть при дебаге.

---

## Ограничения и допущения

- Реализация должна оставаться совместимой с текущим стеком CLB (Rails + esbuild + React 18 + Node 20).
- Storybook используется как локальный инструмент разработки и ревью.
- Любые runtime-изменения в существующем UI должны быть минимальными и обоснованными (only if required for testability).
- Документация должна быть консистентна с фактическим кодом (не с планируемым состоянием).

---

## Риски и меры

- Риск: Storybook-конфигурация конфликтует с текущим сборочным контуром esbuild.
  - Мера: изолировать storybook scripts и не менять production build pipeline.
- Риск: stories станут неактуальными относительно реального UI.
  - Мера: при изменении компонента обновление stories обязательно в рамках той же задачи/PR.
- Риск: разрастание документации без практической пользы.
  - Мера: секция LiveKit должна описывать только реально используемые в CLB пути и ограничения.

---

## Acceptance Criteria / DoD

- [ ] В проекте добавлен и запускается Storybook (`npm run storybook`) без изменения production runtime.
- [ ] Storybook запускается в Docker-контуре проекта (без обязательной локальной установки Node/npm вне контейнера), с доступным портом dev-server.
- [ ] Добавлен `npm run build-storybook` для сборки статического Storybook.
- [ ] В `.storybook/main.*` явно зафиксирован `@storybook/react-vite` и версия Storybook `8.x`.
- [ ] Storybook применяет базовые стили проекта и корректно рендерит React-компоненты CLB.
- [ ] В Storybook зафиксирован единый способ подключения стилей (через prebuilt CSS или отдельный storybook-css pipeline), который не влияет на production runtime.
- [ ] Tailwind 4 стили корректно применяются в Storybook (утилитарные классы визуально подтверждены в stories).
- [ ] Реализованы stories минимум для `GuestJoinForm`, `ErrorDisplay`, `AiVoiceToggle`, `LeaveActionDialog`, `CustomControlBar`, `VideoRoom`, `RoomApp`, `ErrorBoundary` (с моками там, где требуется).
- [ ] Для каждого из перечисленных компонентов есть минимум один позитивный и один негативный/edge сценарий.
- [ ] Stories запускаются без реального LiveKit подключения (полная локальная воспроизводимость).
- [ ] В `docs/CLB-architecture.md` добавлена отдельная подробная секция `LiveKit в CallsBot`.
- [ ] Новая секция LiveKit содержит room lifecycle, token/role model, realtime events, AI integration, operational notes.
- [ ] В архитектуре добавлены ссылки на релевантные документы (`CLB-S01`, `CLB-S02`, `CLB-S03`, `sdk_reference.md`).
- [ ] Изменения не ломают существующие Rails/Python тесты или локальные dev-команды проекта.
- [ ] Для задач этой спеки, которые затрагивают runtime UI/UX видеокомнаты, выполнен `PROD-SMOKE-PLAYWRIGHT` по правилам проекта (скриншоты + `result.json` + commit SHA).
- [ ] Если конкретная задача меняет только документацию/Storybook без runtime-изменений продукта, в задаче явно зафиксировано `PROD-SMOKE-PLAYWRIGHT: N/A` с обоснованием.

---

## Рекомендуемая декомпозиция задач

- `CLB-T037` (L): ✅ Storybook инфраструктура и базовая конфигурация + базовый mock-layer для LiveKit + Docker run mode.
- `CLB-T038` (M): ✅ Stories для UI-компонентов без LiveKit context (`GuestJoinForm`, `ErrorDisplay`, `LeaveActionDialog`).
- `CLB-T039` (L): ✅ Stories для LiveKit-зависимых компонентов (`AiVoiceToggle`, `CustomControlBar`, `VideoRoom`, `RoomApp`, `ErrorBoundary`) и моков LiveKit/network-состояний.
- `CLB-T040` (S): ✅ Расширение `CLB-architecture.md` секцией `LiveKit в CallsBot`, синхронизация ссылок.

---

## Связанные документы

- [CLB-architecture.md](../CLB-architecture.md)
- [CLB-HANDOFF.md](../CLB-HANDOFF.md)
- [CLB-S01_video_room_by_link.md](CLB-S01_video_room_by_link.md)
- [CLB-S02_telegram_bot.md](CLB-S02_telegram_bot.md)
- [CLB-S03_ai_agent.md](CLB-S03_ai_agent.md)
- [sdk_reference.md](../5.%20unsorted/sdk_reference.md)
- [specifications_guide.md](../4.%20guides/specifications_guide.md)
- [task_decomposition_guide.md](../4.%20guides/task_decomposition_guide.md)
