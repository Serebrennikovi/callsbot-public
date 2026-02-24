# Задача: DeliverSummaryJob — отправка саммари в Telegram

**ID:** CLB-T024
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T023 (SummariesController), CLB-T013 (TelegramBotService)

---

## Описание

Background job для отправки саммари звонка хосту в Telegram. Находит хоста комнаты через `room.host` (User), отправляет сообщение через `TelegramBotService`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/jobs/deliver_summary_job.rb` | Создать |
| `test/jobs/deliver_summary_job_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `DeliverSummaryJob` наследуется от `ApplicationJob`
- [ ] Принимает `summary_id` как аргумент
- [ ] Находит `CallSummary` → `Room` → `User` (host через `room.host`)
- [ ] Если у хоста есть `telegram_id` → отправить через `TelegramBotService`
- [ ] Формат сообщения:
  ```
  📝 Meeting Summary: {room.topic || "Call"}

  {summary_text}
  ```
- [ ] Если нет хоста или нет `telegram_id` → логировать, пропустить (не raise)
- [ ] Тесты: summary с хостом → TG message mock, без хоста → skip, без telegram_id → skip

---

## Заметки

Зависит от `TelegramBotService` из CLB-T013 (S02). Если S02 ещё не реализован — можно создать stub/mock для тестирования.
