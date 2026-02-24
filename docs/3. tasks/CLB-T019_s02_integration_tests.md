# Задача: Интеграционные тесты S02

**ID:** CLB-T019
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011–CLB-T018

---

## Описание

Написать интеграционные тесты для полных flow Telegram-бота: /start → /call, /schedule happy path, /schedule с правкой, host token, reminder job, idempotency webhook, rate limit комнат.

---

## Файлы

| Файл | Действие |
|------|----------|
| `test/integration/telegram_bot_test.rb` | Создать |
| `test/integration/host_token_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `/start → /call` — webhook → create user → create room → verify response with link and inline buttons
- [ ] `/schedule happy path` — webhook → parse → confirm → ScheduledCall created, Room created in DB (not LiveKit)
- [ ] `/schedule с правкой` — parse → confirm view → ✏️ → re-parse → new confirmation
- [ ] `Host token` — /call → open link with ?hs= → verify roomAdmin in JWT token
- [ ] `Reminder` — create ScheduledCall → run SendReminderJob → reminder message sent via TG
- [ ] `Idempotency` — send same webhook twice → only one room created
- [ ] `Rate limit rooms` — create 3 rooms → 4th → error "too many active rooms"
- [ ] `toggle_ai` — callback_query → room.ai_enabled toggled → inline keyboard updated
- [ ] `Text replies` — "yes" → confirm, "cancel" → cancel schedule flow
- [ ] `End for Everyone` — host clicks button → DELETE /api/rooms with host_secret → room ended for all participants
- [ ] `End for Everyone (guest)` — guest tries DELETE without host_secret → 403 Forbidden
- [ ] `OpenAI failure` — /schedule при timeout/error OpenAI → "Sorry, couldn't process your request. Please try again in a minute." (mock Faraday::TimeoutError)
- [ ] `Reminder skips ended room` — ScheduledCall для комнаты со статусом "ended" → напоминание не отправлено
- [ ] `Schedule flow TTL expiry` — начать /schedule → подождать (или вручную удалить Redis key) → отправить текст → бот НЕ обрабатывает как часть flow (state = nil)
- [ ] `toggle_ai expired message` — callback_query с `callback_query.message = nil` (сообщение старше 48ч) → silent ignore с ответом "Message expired"
- [ ] Все тесты проходят: `rails test test/integration/`

---

## Заметки

- Mock OpenAI API для ParseScheduleService (WebMock / VCR)
- Mock Telegram Bot API для отправки сообщений
- Redis должен быть доступен для тестов (idempotency, schedule state)
- Это финальная задача S02 — запускается после всех остальных
