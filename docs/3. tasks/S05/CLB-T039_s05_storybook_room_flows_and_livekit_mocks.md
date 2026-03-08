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
