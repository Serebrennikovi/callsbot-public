# Задача: Frontend-инфраструктура (npm, esbuild, entrypoint)

**ID:** CLB-T006
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T003

---

## Описание

Установить frontend-зависимости (react, react-dom, livekit-client, @livekit/components-react, @livekit/components-styles), добавить entrypoint `room.js` в esbuild конфигурацию с JSX-лоадерами, создать `room.js` — точку монтирования React в `#livekit-root`. Smoke test: React рендерится на странице комнаты.

---

## Файлы

| Файл | Действие |
|------|----------|
| `package.json` | Изменить — добавить `react ^18`, `react-dom ^18`, `livekit-client ^2`, `@livekit/components-react ^2`, `@livekit/components-styles ^1`. Добавить entrypoint room.js в esbuild build script с `--loader:.js=jsx --loader:.jsx=jsx` |
| `app/javascript/entrypoints/room.js` | Создать — mount React в #livekit-root (минимальный placeholder-компонент для smoke test) |

---

## Acceptance Criteria

- [ ] package.json: `react ^18`, `react-dom ^18`, `livekit-client ^2`, `@livekit/components-react ^2`, `@livekit/components-styles ^1`
- [ ] esbuild build script: добавить entrypoint room.js, `--loader:.js=jsx --loader:.jsx=jsx`
- [ ] `--format=iife` сохранён (без `type="module"`)
- [ ] `room.js` — entrypoint, монтирует React в `#livekit-root`, читает data-атрибуты (roomName, wsUrl, tokenUrl)
- [ ] `yarn build` / `npm run build` проходит без ошибок
- [ ] Smoke test: при открытии `GET /rooms/:room_name` React монтируется в `#livekit-root` (placeholder-компонент виден)

---

## Заметки

- React (~40KB gzipped) загружается ТОЛЬКО на странице комнаты (room.js подключён в show.html.erb, не в layout)
- `@livekit/components-styles` CSS обрабатывается esbuild автоматически при `--bundle`
- React-компоненты (RoomApp, GuestJoinForm, VideoRoom, CustomControlBar, ErrorDisplay) создаются в T007
