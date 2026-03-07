# Задача: Api::SummariesController (POST /api/summaries)

**ID:** CLB-T023
**Спецификация:** docs/2. specifications/CLB-S03_ai_agent.md
**Статус:** done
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

---

## Code Review (2026-03-06, ручной придирчивый)

**Scope:** controller, model, job, migration, tests, routes, base_controller

### MEDIUM

**M1. Response body не соответствует спецификации**
- Файл: `app/controllers/api/summaries_controller.rb:14`
- Спека (`CLB-S03_ai_agent.md:659-662`) определяет response 201 как `{"id": 1, "status": "queued"}`
- Реализация возвращает `{"id": summary.id}` — поле `status` отсутствует
- Python-агент может зависеть от этого поля для логирования/retry-решений
- **Fix:** `render json: { id: summary.id, status: "queued" }, status: :created`

### LOW

**L1. Нет strong parameters**
- Файл: `app/controllers/api/summaries_controller.rb:21-22`
- Контроллер читает `params[:summary_text]`, `params[:transcript_text]` напрямую без `permit`
- Хоть массового присвоения нет (explicit assignment в блоке), это нарушение Rails-конвенции и затрудняет аудит
- **Fix:** Добавить private-метод `summary_params` с `params.permit(:room_name, :summary_text, :transcript_text)`

**L2. `find_by!` в rescue может бросить необработанный RecordNotFound**
- Файл: `app/controllers/api/summaries_controller.rb:24` (метод `find_or_create_summary`)
- Если между `RecordNotUnique` и `find_by!` запись удалится — `RecordNotFound` → 500
- Вероятность крайне мала, но это unhandled exception path
- **Fix:** Заменить `find_by!` на `find_by` + обработка nil, или добавить rescue `RecordNotFound`

**L3. Тест: отсутствует кейс без заголовка X-Internal-Secret**
- Файл: `test/controllers/api/summaries_controller_test.rb`
- Тестируется только неправильный секрет, но не отсутствие заголовка
- `request.headers["X-Internal-Secret"].to_s` при отсутствии → `""`, `present?` → false → 401. Работает, но не покрыто тестом

**L4. Тест: отсутствует кейс с пустым/missing `summary_text`**
- Файл: `test/controllers/api/summaries_controller_test.rb`
- `summary_text` has `validates :summary_text, presence: true` в модели
- POST без `summary_text` → `RecordInvalid` → 422, но этот путь не протестирован

**L5. ENV-мутация в тестах не thread-safe**
- Файл: `test/controllers/api/summaries_controller_test.rb:7-8, 14-19`
- `ENV["INTERNAL_SECRET"] = "test_internal_secret"` в setup/teardown
- При параллельном запуске тестов (minitest-parallel) — race condition
- **Fix:** Вынести в test_helper как фикстуру или использовать `stub_const`/mock

### INFO

**I1. AC чекбоксы не отмечены**
- Все `- [ ]` в Acceptance Criteria, хотя задача в статусе `done`
- Косметика, но нарушает трекинг

---

### Резюме

| Severity | Count |
|----------|-------|
| CRITICAL | 0 |
| HIGH     | 0 |
| MEDIUM   | 1 |
| LOW      | 5 |
| INFO     | 1 |

**Общая оценка:** Код качественный. Idempotency-паттерн, secure_compare auth, rescue RecordNotUnique — всё на месте. Единственная MEDIUM — расхождение response body со спецификацией.
