# Задача: Landing page перед видеокомнатой (anti-Zoom interception)

**ID:** CLB-T041
**Спецификация:** [CLB-S01_video_room_by_link.md](../../2.%20specifications/CLB-S01_video_room_by_link.md)
**Статус:** in_progress
**Приоритет:** P0
**Размер:** M
**Зависит от:** —

---

## Описание

При клике на ссылку комнаты из Telegram, у некоторых пользователей телефон перехватывает URL и открывает его в Zoom (ошибка 3001 "Недопустимая ссылка на конференцию"). Причина: текущая страница `/rooms/:room_name` сразу загружает React + WebRTC (room.js), что триггерит перехват.

Решение: показать сначала простую HTML-страницу (без JS, без React, без WebRTC) с кнопкой "Join Call". Клик по кнопке — уже из браузера — не перехватывается. Стандартный паттерн (Zoom/Meet/Teams показывают landing перед комнатой).

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/rooms_controller.rb` | Изменить — добавить landing guard в `show`, добавить `join: "1"` в redirect `create` |
| `app/views/rooms/landing.html.erb` | Создать — HTML landing page (Tailwind, тёмная тема) |
| `test/controllers/rooms_controller_test.rb` | Изменить — обновить 2 теста, добавить ~7 новых |
| `docs/2. specifications/CLB-S01_video_room_by_link.md` | Изменить — обновить описание GET /rooms/:room_name (landing → ?join=1 → room) |

---

## Acceptance Criteria

### Матрица поведения (active/ended × join/no-join)

| Состояние комнаты | URL | Результат |
|-------------------|-----|-----------|
| active | `/rooms/:name` | Landing page (HTML, кнопка "Join Call") |
| active | `/rooms/:name?join=1` | React-комната (show.html.erb, room.js) |
| ended | `/rooms/:name` | Landing с "This room has ended" + ссылка на новую |
| ended | `/rooms/:name?join=1` | Landing с "This room has ended" (НЕ React) |
| не существует | `/rooms/:name` | 404 "Room not found" |
| не существует | `/rooms/:name?join=1` | 404 "Room not found" |
| active, ws/assets broken | `/rooms/:name?join=1` | 503 "Service unavailable" |

### Функциональные

- [x] `GET /rooms/:room_name` рендерит landing page (HTML, без room.js)
- [x] Landing показывает тему комнаты (если есть) или дефолтный текст "You've been invited to a video call"
- [x] Кнопка "Join Call" ведёт на `/rooms/:room_name?join=1` (сохраняя `?hs=` если есть)
- [x] `GET /rooms/:room_name?join=1` рендерит текущую React-комнату (show.html.erb) без изменений
- [x] `POST /rooms` (create) редиректит на `?join=1&hs=...` (создатель минует landing)
- [x] Landing НЕ загружает room.js (никакого React/WebRTC)

### Регрессии

- [x] 404 для несуществующей комнаты сохраняется (и без join, и с ?join=1)
- [x] 503 fallback сохраняется при проблемах LIVEKIT_WS_URL/assets (при ?join=1)
- [x] `?hs=` корректно передаётся из landing в React-комнату (отдельный тест)

### Тесты

- [x] Docker: `docker compose run --rm -e RAILS_ENV=test app bin/rails test test/controllers/rooms_controller_test.rb` — 0 failures
- [x] Все существующие тесты проходят (с учётом обновлений)

### Prod-smoke (PROD-SMOKE-PLAYWRIGHT)

- [ ] Деплой на прод
- [ ] Playwright smoke: минимум 3 скриншота (landing, join-flow, room-active)
- [ ] `result.json`: runtimeErrorCount=0, consoleErrorCount=0, requestFailureCount=0, serverErrorCount=0
- [ ] Commit SHA совпадает с деплоем
- [ ] В задаче зафиксированы пути/ссылки на артефакты smoke (`result.json` и скриншоты)
- [ ] Ручной mobile-check: Telegram iOS + Telegram Android (in-app browser + "открыть в браузере")

### Документация

- [x] CLB-S01 спека обновлена (GET /rooms/:room_name теперь landing → ?join=1)
- [x] CLB-HANDOFF.md обновлён (статус задачи)
- [x] CLB-CHANGELOG.md обновлён

---

## Заметки

- Landing в тёмной теме (`bg-gray-900`, `bg-gray-800`) — визуально совпадает с GuestJoinForm для плавного перехода
- `room.js` уже читает `?hs=` из `window.location.search` — работает без изменений с `?join=1&hs=...`
- Не нужны новые роуты, изменения JS или Telegram-бота
- Landing использует Tailwind из `application.css` (глобальный). `room.css` — LiveKit-специфичные стили, на landing не нужен

### Проверки (2026-03-10)

- `docker compose run --rm -e RAILS_ENV=test app bin/rails test test/controllers/rooms_controller_test.rb` → `15 runs, 56 assertions, 0 failures`
- `docker compose run --rm -e RAILS_ENV=test app bin/rails test test/integration/full_flow_test.rb` → `7 runs, 54 assertions, 0 failures`
- `docker compose run --rm -e RAILS_ENV=test app bin/rails test` → `284 runs, 996 assertions, 0 failures`

### Открытые пункты

- Prod-smoke (`PROD-SMOKE-PLAYWRIGHT`) и mobile-check не выполнялись в этом проходе; нужны отдельный деплой и прогон против production URL.
