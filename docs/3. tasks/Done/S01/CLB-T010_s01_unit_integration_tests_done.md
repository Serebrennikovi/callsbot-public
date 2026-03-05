# Задача: E2E и интеграционные тесты

**ID:** CLB-T010
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** done
**Дата завершения:** 2026-02-26
**Приоритет:** P2
**Размер:** S
**Зависит от:** CLB-T001 — CLB-T009

---

## Описание

Написать интеграционные тесты, проверяющие сквозные сценарии S01 (happy path, error cases). Unit-тесты пишутся в рамках каждой задачи (T001–T009). Здесь — только E2E и финальная проверка `rails test`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `test/integration/full_flow_test.rb` | Создать — E2E сценарии |

---

## Acceptance Criteria

- [x] **Integration happy path:** create room → open join page → get token → verify response
- [x] **Integration room ended:** create → end → try join → 404
- [x] **Integration invalid name:** token с пустым name → 422
- [x] **Integration rate limiting:** 6-й POST /rooms подряд → 429
- [x] **Integration room cleanup:** create room → удалить на LiveKit → запустить RoomCleanupJob → DB status = ended
- [x] Финальная проверка: `rails test` — 0 failures, 0 errors (включая unit-тесты из T001–T009)

**Результат:** 98 tests, 327 assertions, 0 failures, 0 errors

---

## Заметки

- Unit-тесты каждого компонента уже созданы в соответствующих задачах:
  - Room model → T001
  - LivekitService → T002
  - RoomsController → T003
  - Api::RoomsController → T004
  - HealthController → T005
  - RoomCleanupJob → T008
  - Rate limiting → T009
- T010 НЕ дублирует эти тесты, а проверяет сквозное взаимодействие компонентов
