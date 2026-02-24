# Задача: Health check endpoint

**ID:** CLB-T005
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P1
**Размер:** S
**Зависит от:** CLB-T001, CLB-T002

---

## Описание

Реализовать `GET /health` — JSON endpoint для проверки подключения к PostgreSQL, Redis и LiveKit. Возвращает 200 если всё OK, 503 если хотя бы один сервис недоступен.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/health_controller.rb` | Создать |
| `config/routes.rb` | Добавить `get "/health", to: "health#show"` |
| `test/controllers/health_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `GET /health` → 200 `{ status: "ok", postgres: "ok", redis: "ok", livekit: "ok" }` когда все сервисы доступны
- [ ] `GET /health` → 503 с указанием failed сервиса, если хотя бы один недоступен
- [ ] PostgreSQL проверяется через `ActiveRecord::Base.connection.execute("SELECT 1")`
- [ ] Redis проверяется через `REDIS.ping`
- [ ] LiveKit проверяется через `LivekitService.new.list_rooms` (rescue → fail)
- [ ] HealthController — отдельный контроллер, вне `Api::` namespace
- [ ] Тесты: all OK → 200, one failing → 503
