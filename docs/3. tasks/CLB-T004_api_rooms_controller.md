# Задача: Api::RoomsController — token и destroy (JSON API)

**ID:** CLB-T004
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T001, CLB-T002

---

## Описание

Реализовать `Api::RoomsController` с JSON API endpoints: `POST /api/rooms/:room_name/token` (получение JWT для LiveKit) и `DELETE /api/rooms/:room_name` (завершение комнаты). CSRF: `null_session`. Валидация имени гостя на сервере.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/rooms_controller.rb` | Создать |
| `config/routes.rb` | Добавить `namespace :api { resources :rooms, only: [:destroy], param: :room_name { post :token } }` |
| `test/controllers/api/rooms_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `Api::RoomsController` с `protect_from_forgery with: :null_session`
- [ ] `POST /api/rooms/:room_name/token`:
  - Находит Room по room_name, проверяет status == "active"
  - Валидирует name: 1-30 символов, только буквы (латиница + кириллица), цифры, пробелы
  - Lazy creation: `LivekitService.create_room(room_name, empty_timeout: 300)` (idempotent)
  - Генерирует identity = `"guest_#{SecureRandom.alphanumeric(8)}"`
  - Возвращает `{ token, server_url, identity }` где `server_url = ENV['LIVEKIT_WS_URL']`
- [ ] `POST /api/rooms/:room_name/token` → 404 если room не найден или ended
- [ ] `POST /api/rooms/:room_name/token` → 422 если name невалидно
- [ ] `DELETE /api/rooms/:room_name`:
  - `LivekitService.delete_room(room_name)` — отключает всех
  - Обновляет Room: status = "ended", ended_at = Time.current
  - Возвращает `{ status: "ended" }`
- [ ] Тесты: valid token request → 200, empty name → 422, ended room → 404, destroy → 200

---

## Заметки

- В S01 фронтенд НЕ вызывает DELETE — endpoint существует для API/программного использования и будущей S02
- `server_url` в ответе = ENV['LIVEKIT_WS_URL']
- T003 также модифицирует `config/routes.rb` — координировать порядок при параллельном выполнении
