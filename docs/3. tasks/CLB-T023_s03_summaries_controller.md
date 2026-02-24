# Задача: Api::SummariesController (POST /api/summaries)

**ID:** CLB-T023
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T021 (call_summaries migration), CLB-T022 (internal auth pattern)

---

## Описание

Создать `Api::SummariesController` с единственным action `create` — приём саммари от Python-агента. Idempotent: `find_or_create_by(room_id:)` с unique constraint. При создании новой записи — enqueue `DeliverSummaryJob`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/summaries_controller.rb` | Создать |
| `config/routes.rb` | Изменить — добавить route |
| `test/controllers/api/summaries_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `POST /api/summaries` — JSON endpoint
- [ ] Аутентификация: `X-Internal-Secret` header == `ENV["INTERNAL_SECRET"]`
- [ ] Без валидного секрета → 401 `{"error": "Unauthorized"}`
- [ ] Request body: `room_name`, `summary_text`, `transcript_text`
- [ ] Поиск Room по `room_name` → 404 если не найден
- [ ] Idempotent upsert:
  ```ruby
  summary = CallSummary.find_or_create_by!(room_id: room.id) do |s|
    s.summary_text = params[:summary_text]
    s.transcript_text = params[:transcript_text]
  end
  rescue ActiveRecord::RecordNotUnique
    summary = CallSummary.find_by!(room_id: room.id)
  ```
- [ ] Если новая запись (`summary.previously_new_record?`) → `DeliverSummaryJob.perform_later(summary.id)` → 201
- [ ] Если уже существовала → 200 (без повторного enqueue)
- [ ] `protect_from_forgery with: :null_session` (API controller)
- [ ] Тесты: valid POST → 201, duplicate → 200, invalid secret → 401, room not found → 404, enqueue проверка

---

## Заметки

Python-агент шлёт POST с retry (до 3 попыток). Unique constraint + `find_or_create_by` гарантируют, что при retry не создаются дубликаты и job не enqueue'ится повторно.

**Internal auth:** Переиспользовать `authenticate_internal!` из T022 (reusable method для проверки `X-Internal-Secret`).
