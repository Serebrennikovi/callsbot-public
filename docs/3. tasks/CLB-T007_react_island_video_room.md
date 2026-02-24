# Задача: React-остров — видеокомната

**ID:** CLB-T007
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T006, CLB-T004

---

## Описание

Реализовать React-компоненты для видеокомнаты: `RoomApp` (state machine), `GuestJoinForm`, `VideoRoom`, `CustomControlBar`, `ErrorDisplay`. Используются `@livekit/components-react` для видео-сетки, аудио-рендеринга, media permissions и reconnection. Frontend-инфраструктура (npm-пакеты, esbuild, entrypoint) уже настроена в T006.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/entrypoints/room.js` | Изменить — заменить placeholder на import RoomApp |
| `app/javascript/components/RoomApp.jsx` | Создать — state machine (idle → joining → connected → error → ended) |
| `app/javascript/components/GuestJoinForm.jsx` | Создать — форма ввода имени |
| `app/javascript/components/VideoRoom.jsx` | Создать — `<LiveKitRoom>` + `<GridLayout>` + `<RoomAudioRenderer>` |
| `app/javascript/components/CustomControlBar.jsx` | Создать — mute mic, toggle camera, leave room |
| `app/javascript/components/ErrorDisplay.jsx` | Создать — сообщение об ошибке + кнопка "Try Again" |

---

## Acceptance Criteria

- [ ] `room.js` — обновлён: импортирует и рендерит RoomApp (вместо placeholder из T006)
- [ ] `RoomApp` — state machine: idle → joining → connected → error → ended
- [ ] Состояние `idle`: показывает GuestJoinForm
- [ ] Состояние `joining`: показывает спиннер "Connecting..."
- [ ] Состояние `connected`: показывает VideoRoom
- [ ] Состояние `error`: показывает `ErrorDisplay` — сообщение об ошибке + кнопка "Try Again" (→ idle)
- [ ] Состояние `ended`: показывает "This room has ended"
- [ ] `GuestJoinForm` — поле имени (1-30 символов, валидация на клиенте) + кнопка "Join Room"
- [ ] `RoomApp.handleJoin` — fetch POST tokenUrl с name, получает token, переходит в connected
- [ ] `VideoRoom` — `<LiveKitRoom>` с serverUrl, token, onDisconnected, onError
- [ ] `VideoRoom` — `<GridLayout>` + `<ParticipantTile>` для адаптивной видео-сетки
- [ ] `VideoRoom` — `<RoomAudioRenderer>` для аудио всех участников
- [ ] `CustomControlBar` — кнопки Mute/Unmute (mic), Cam Off/Cam On, Leave Room
- [ ] Leave Room → `room.disconnect()` → состояние ended
- [ ] Media permissions: при отказе → onError → состояние error с сообщением
- [ ] Reconnection: обрабатывается `<LiveKitRoom>` автоматически
- [ ] CSS: базовая тема `@livekit/components-styles` + кастомные стили для control bar и join form (Tailwind)

---

## Заметки

- Frontend-инфраструктура (npm-пакеты, esbuild config, entrypoint) настроена в T006
- В S02 в CustomControlBar добавляется "End for Everyone" для хоста (T018)
- В S03 добавляется AI Voice toggle
