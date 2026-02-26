# Задача: /schedule flow — state machine + NLP + подтверждение

**ID:** CLB-T016
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** L
**Зависит от:** CLB-T015

---

## Описание

Реализовать полный flow команды /schedule в TelegramCommandHandler: state machine в Redis, NLP-парсинг через ParseScheduleService, подтверждение inline-кнопками, текстовые правки, text replies вместо кнопок. Создание Room и ScheduledCall при подтверждении.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/telegram_command_handler.rb` | Изменить — добавить /schedule flow |
| `test/services/telegram_command_handler_schedule_test.rb` | Создать |

---

## Acceptance Criteria

### State Machine (Redis)

- [ ] Ключ: `schedule_flow:{user_telegram_id}`, TTL 30 минут
- [ ] Состояния: `awaiting_text`, `awaiting_confirm`, `awaiting_edit`, (nil)
- [ ] `get_schedule_state`, `set_schedule_state`, `clear_schedule_state` — private methods

### /schedule \<text\>

- [ ] Без текста → "Describe the call — topic and time. Example: `friday 10am design review`" → state = `awaiting_text`
- [ ] С текстом → sendChatAction("typing") → ParseScheduleService.parse(text)
- [ ] OpenAI error → "Sorry, couldn't process your request. Please try again in a minute."
- [ ] LLM не смог распарсить (date или topic is null/empty) → просит конкретно недостающее: "I couldn't determine the [topic/time]. Please include both topic and time."
- [ ] Parsed → валидация даты (future, max 30 days). Invalid → "Date must be in the future (max 30 days ahead)."
- [ ] Valid → confirmation message с inline-кнопками ✅/✏️/❌ → state = `awaiting_confirm`

### Confirmation (✅)

- [ ] **Re-validate `scheduled_at > Time.current`** перед созданием — время могло уйти в прошлое. Если прошло → "This time has already passed. Please try /schedule again." (state cleared)
- [ ] Генерирует room_name = `room_#{SecureRandom.alphanumeric(12)}`
- [ ] Генерирует host_secret = `SecureRandom.alphanumeric(16)`
- [ ] Создание Room + ScheduledCall обёрнуто в `ActiveRecord::Base.transaction` (атомарно — если ScheduledCall не сохранится, Room тоже откатывается)
- [ ] Создаёт Room в БД (НЕ LiveKit room — lazy creation)
- [ ] Создаёт ScheduledCall (room_id привязан сразу)
- [ ] При ошибке внутри transaction → rollback, "Sorry, something went wrong. Try again." (begin/rescue, state не очищается — пользователь может повторить ✅ без orphan Room)
- [ ] Отправляет подтверждение с inline-кнопками: Join Room (Host), Google Calendar, 🤖 Disable AI
- [ ] Google Calendar deeplink БЕЗ host_secret
- [ ] Очищает schedule state из Redis

### Edit (✏️)

- [ ] Bot: "What should I change? Send the correction as text."
- [ ] State → `awaiting_edit`
- [ ] Пользователь отправляет текст → re-parse с context предыдущего парса → новое подтверждение

### Cancel (❌)

- [ ] Удаляет draft из Redis, отвечает "Cancelled."

### Text replies вместо кнопок

- [ ] "yes" / "ok" / "confirm" / "да" / "ок" → эквивалент ✅ (case-insensitive: `.strip.downcase`)
- [ ] "no" / "cancel" / "нет" / "отмена" → эквивалент ❌ (case-insensitive: `.strip.downcase`)
- [ ] Любой другой текст → treated as correction → re-parse

### Confirmation message format

```
📅 Got it:

Topic: Design review
When: Fri, Feb 28, 2026, 15:30 MSK
```

---

## Заметки

- Любая TG-команда (/start, /call и т.д.) прерывает активный flow
- Room DB-запись создаётся сразу, LiveKit room — лениво при первом join (через S01 token endpoint)
- Это самая сложная задача S02 — state machine + NLP + inline buttons
