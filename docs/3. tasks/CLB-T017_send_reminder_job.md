# Задача: SendReminderJob

**ID:** CLB-T017
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011, CLB-T013 (мягко: CLB-T016 — для end-to-end тестирования нужны scheduled calls, созданные через /schedule flow)

---

## Описание

Реализовать `SendReminderJob` — Sidekiq job для отправки напоминаний за 10 минут до запланированного звонка. Настроить sidekiq-cron для запуска каждую минуту. Защита от race condition через `FOR UPDATE SKIP LOCKED`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/jobs/send_reminder_job.rb` | Создать |
| `config/initializers/sidekiq_cron.rb` | Создать / Изменить — добавить cron schedule |
| `test/jobs/send_reminder_job_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] Job выполняется каждую минуту (sidekiq-cron)
- [ ] Находит ScheduledCall: `reminder_sent: false` и `scheduled_at` в интервале `[Time.current, 10.minutes.from_now]`, только для комнат с `rooms.status = "active"` (joins(:room).where(rooms: { status: "active" })). Не отправлять напоминание для уже завершённых комнат
- [ ] Атомарная блокировка: `FOR UPDATE SKIP LOCKED` → `pluck(:id)` (lock + includes несовместимы — отдельные шаги)
- [ ] Загрузка записей по IDs с `includes(:room, :user)` — отдельным запросом после pluck
- [ ] Для каждого ID: отправляет напоминание через TelegramBotService
- [ ] `reminder_sent = true` выставляется только после успешной отправки TG-сообщения (не до). При ошибке Telegram API — запись остаётся `reminder_sent: false`, будет повторно обработана на следующем цикле
- [ ] Сообщение: "⏰ Reminder: {topic} starts in 10 minutes!"
- [ ] Inline-кнопки: Join Room (Host, с ?hs=), Google Calendar, 🤖 Disable/Enable AI (актуальное состояние)
- [ ] Race condition: два воркера одновременно → второй не отправляет дубликат
- [ ] Тесты: напоминание отправлено, дубликат не отправлен, scheduled_at в прошлом — пропущен, комната со статусом "ended" — напоминание не отправлено

---

## Заметки

- Room DB record уже создан при /schedule confirmation — job только отправляет напоминание
- LiveKit room создаётся лениво при первом join, не в этом job
- `includes(:room, :user)` для N+1 prevention — вызывается **после** `pluck(:id)`, не вместе с `lock`
- Sidekiq server config (`config/initializers/sidekiq.rb`) должен быть настроен в S01/T001 или T008. Если нет — настроить здесь
