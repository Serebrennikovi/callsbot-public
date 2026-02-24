# Задача: RoomsController — создание и join page (HTML)

**ID:** CLB-T003
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** done
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T001, CLB-T002

---

## Описание

Реализовать `RoomsController` с действиями `new`, `create`, `show`. Форма создания комнаты (временный UI до TG-бота), создание комнаты на LiveKit + в БД с compensation при ошибке, join page с React mount point.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/rooms_controller.rb` | Создать |
| `app/views/rooms/new.html.erb` | Создать — форма с полем Topic + кнопка Create Room |
| `app/views/rooms/show.html.erb` | Создать — join page с `<div id="livekit-root">` и data-атрибутами |
| `config/routes.rb` | Добавить `resources :rooms, only: [:new, :create, :show], param: :room_name` |
| `test/controllers/rooms_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [x] `GET /rooms/new` — рендерит форму с полем Topic (optional) и кнопкой Create Room
- [x] `POST /rooms` — генерирует `room_name = "room_#{SecureRandom.alphanumeric(12)}"`, создаёт комнату на LiveKit (empty_timeout: 300), сохраняет Room в БД, redirect на `GET /rooms/:room_name`
- [x] `POST /rooms` compensation: если DB save fails после create_room → `LivekitService.delete_room(room_name)`, flash error, render :new
- [x] `POST /rooms` при недоступности LiveKit → flash error, render :new
- [x] `GET /rooms/:room_name` — находит Room по room_name, 404 если не найден
- [x] `GET /rooms/:room_name` — если status == "ended" → показывает "This room has ended"
- [x] `GET /rooms/:room_name` — если active → рендерит show.html.erb с `<div id="livekit-root">` с data-room-name, data-ws-url, data-token-url
- [x] show.html.erb подключает room.js через `javascript_include_tag` внутри шаблона (не в layout). Сам файл room.js создаётся в T006
- [x] CSRF-защита стандартная (Rails default)
- [x] Тесты контроллера: create → redirect, show active → render, show ended → ended message, show not found → 404

---

## Заметки

- Routes используют `param: :room_name` для ЧПУ
- `data-token-url` указывает на `POST /api/rooms/:room_name/token`
