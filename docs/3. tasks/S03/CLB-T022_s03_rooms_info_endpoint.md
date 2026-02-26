# Задача: GET /api/rooms/:room_name/info (internal API)

**ID:** CLB-T022
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T001 (Rails project), CLB-T004 (Api::RoomsController)

---

## Описание

Добавить action `info` в `Api::RoomsController` — internal endpoint для Python-агента. Агент проверяет наличие хоста и флаг `ai_enabled` перед подключением к комнате. Аутентификация через `X-Internal-Secret` header.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/rooms_controller.rb` | Изменить — добавить action `info` |
| `config/routes.rb` | Изменить — добавить route |
| `test/controllers/api/rooms_controller_test.rb` | Изменить — добавить тесты |

---

## Acceptance Criteria

- [ ] `GET /api/rooms/:room_name/info` — JSON endpoint
- [ ] Аутентификация: `X-Internal-Secret` header == `ENV["INTERNAL_SECRET"]`
- [ ] Без валидного секрета → 401 `{"error": "Unauthorized"}`
- [ ] Room не найден → 404 `{"error": "Room not found"}`
- [ ] Response 200:
  ```json
  { "has_host": true, "ai_enabled": true, "room_name": "room_abc123" }
  ```
- [ ] `has_host` = true если `room.host_id` не nil
- [ ] `ai_enabled` берётся из `room.ai_enabled` (default: true)
- [ ] `authenticate_internal!` — reusable private method для проверки `X-Internal-Secret` header (переиспользуется в T023)
- [ ] Тесты: valid secret → 200, invalid secret → 401, room not found → 404, room с host → has_host:true, room без host → has_host:false

---

## Заметки

Endpoint используется Python-агентом при подключении к комнате. Без хоста или с `ai_enabled: false` — агент не подключается.

**Reusable auth:** Реализовать `authenticate_internal!` как private method (проверка `X-Internal-Secret` header). Метод будет переиспользован в `Api::SummariesController` (T023). Вынести в `Api::BaseController` или concern, если контроллеры наследуют общий базовый класс.
