# Задача: Rate limiting (rack-attack)

**ID:** CLB-T009
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** done
**Дата завершения:** 2026-02-26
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

- [x] `Rack::Attack.throttle("rooms/create")` — 5 req/min/IP на `POST /rooms` (config/initializers/rack_attack.rb:28)
- [x] `Rack::Attack.throttle("api/token")` — 10 req/min/IP на `POST /api/rooms/:room_name/token` (config/initializers/rack_attack.rb:35)
- [x] `Rack::Attack.throttle("api/rooms/destroy")` — 5 req/min/IP на `DELETE /api/rooms/:room_name` (config/initializers/rack_attack.rb:42)
- [x] Превышение лимита → 429 Too Many Requests (rack-attack default behavior)
- [x] Тест: 6-й POST /rooms подряд → 429 (test/integration/rate_limiting_test.rb:38)
- [x] Тест: 11-й POST /api/rooms/:room_name/token подряд → 429 (test/integration/rate_limiting_test.rb:58)
- [x] Тест: 6-й DELETE /api/rooms/:room_name подряд → 429 (test/integration/rate_limiting_test.rb:85)

---

## Заметки

- rack-attack использует Rails.cache по умолчанию. Убедиться что cache store настроен (Redis или memory_store для dev)

---

## Реализация

### Файлы

**Созданные:**
- `config/initializers/rack_attack.rb` — конфигурация throttles
- `test/integration/rate_limiting_test.rb` — интеграционные тесты (5 tests)
- `test/fixtures/rooms.yml` — fixtures для тестов

**Изменённые:**
- `config/application.rb` — добавлен `config.middleware.use Rack::Attack`
- `test/test_helper.rb` — добавлена очистка Rack::Attack cache в setup (предотвращает test pollution)
- `test/controllers/rooms_controller_test.rb` — добавлена очистка cache в setup

### Конфигурация

В test environment rack-attack использует `:memory_store` вместо `:null_store` (null_store не сохраняет данные → throttling не работает в тестах).

### Тесты

- 5 integration tests (все прошли)
- Full test suite: 90 tests, 262 assertions, 0 failures, 0 errors

### SDK Verification

Rack::Attack gem version 6.7.x используется согласно Gemfile. API проверена по документации: https://github.com/rack/rack-attack
