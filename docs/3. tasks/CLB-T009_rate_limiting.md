# Задача: Rate limiting (rack-attack)

**ID:** CLB-T009
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P1
**Размер:** S
**Зависит от:** CLB-T001, CLB-T003, CLB-T004

---

## Описание

Настроить rate limiting через `rack-attack`: ограничить создание комнат (5 req/min/IP), запросы токенов (10 req/min/IP) и завершение комнат (5 req/min/IP). DELETE endpoint в S01 публичный (без auth), throttle — минимальная защита от abuse.

---

## Файлы

| Файл | Действие |
|------|----------|
| `config/initializers/rack_attack.rb` | Создать |
| `test/integration/rate_limiting_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `Rack::Attack.throttle("rooms/create")` — 5 req/min/IP на `POST /rooms`
- [ ] `Rack::Attack.throttle("api/token")` — 10 req/min/IP на `POST /api/rooms/:room_name/token`
- [ ] `Rack::Attack.throttle("api/rooms/destroy")` — 5 req/min/IP на `DELETE /api/rooms/:room_name` (в S01 endpoint публичный — throttle как минимальная защита)
- [ ] Превышение лимита → 429 Too Many Requests
- [ ] Тест: 6-й POST /rooms подряд → 429
- [ ] Тест: 11-й POST /api/rooms/:room_name/token подряд → 429
- [ ] Тест: 6-й DELETE /api/rooms/:room_name подряд → 429

---

## Заметки

- rack-attack использует Rails.cache по умолчанию. Убедиться что cache store настроен (Redis или memory_store для dev)
