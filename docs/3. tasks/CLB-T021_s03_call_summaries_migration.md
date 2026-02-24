# Задача: Миграция call_summaries + модель CallSummary

**ID:** CLB-T021
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T001 (Rails project + rooms table)

---

## Описание

Создать миграцию для таблицы `call_summaries` и модель `CallSummary` с валидациями. Таблица хранит саммари звонков (один на комнату) с unique constraint на `room_id` для idempotent upsert.

---

## Файлы

| Файл | Действие |
|------|----------|
| `db/migrate/xxx_create_call_summaries.rb` | Создать |
| `app/models/call_summary.rb` | Создать |
| `test/models/call_summary_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] Миграция создаёт таблицу `call_summaries` со всеми полями из спеки:
  - `room_id` (bigint, FK → rooms, not null)
  - `summary_text` (text, not null)
  - `transcript_text` (text, nullable)
  - timestamps
- [ ] Unique index на `room_id` (предотвращает дубликаты при retry)
- [ ] Модель `CallSummary`:
  - `belongs_to :room`
  - validates `room_id`: presence, uniqueness
  - validates `summary_text`: presence
- [ ] В модели `Room` добавлен `has_one :call_summary`
- [ ] Unit-тесты: валидации (presence, uniqueness), ассоциации

---

## Заметки

Unique constraint на `room_id` — ключевой для idempotent POST /api/summaries (агент может retry при сбоях сети).
