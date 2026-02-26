# Задача: TelegramCommandHandler — основные команды

**ID:** CLB-T015
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** L
**Зависит от:** CLB-T002, CLB-T011, CLB-T012, CLB-T013, CLB-T014

---

## Описание

Реализовать `TelegramCommandHandler` — роутинг команд бота (/start, /help, /call, /mycalls), обработка callback_query (toggle_ai), state machine роутинг для /schedule flow. Команда /schedule и её flow — в отдельной задаче T016.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/telegram_command_handler.rb` | Создать |
| `test/services/telegram_command_handler_test.rb` | Создать |

---

## Acceptance Criteria

### Роутинг

- [ ] `handle` — роутер: проверяет schedule state, затем команду
- [ ] `handle_callback(callback_query)` — роутер для callback_query
- [ ] Активный schedule flow + новая команда → flow прерывается (draft удаляется из Redis)
- [ ] `answer_callback_query` вызывается в `ensure` блоке (всегда снимает loading spinner)

### /start

- [ ] Находит или создаёт User по telegram_id
- [ ] Сохраняет telegram_username, name (из first_name), language_code
- [ ] Отправляет приветственное сообщение со списком команд

### /help

- [ ] Отправляет тот же текст, что /start (список команд)

### /call [topic]

- [ ] Находит или создаёт User
- [ ] Проверяет лимит активных комнат (≤ 3, иначе → "You have too many active rooms")
- [ ] Создаёт Room: room_name, host_id, host_secret (SecureRandom.alphanumeric(16)), topic, status: "active"
- [ ] Вызывает `LivekitService.new.create_room(room_name)` для создания LiveKit room
- [ ] При ошибке LiveKit → "Sorry, couldn't create room. Try again later." (begin/rescue, Room не сохраняется в БД)
- [ ] При ошибке DB save после create_room → `LivekitService.delete_room(room_name)` (compensation), сообщение "Sorry, couldn't create room. Try again later."
- [ ] Отправляет сообщение с inline-кнопками: Join Room (Host, с ?hs=), Google Calendar, 🤖 Disable AI
- [ ] Google Calendar deeplink БЕЗ host_secret в join_url

### /mycalls

- [ ] Показывает upcoming ScheduledCalls (scheduled_at > Time.current), отсортированные по дате
- [ ] Если нет звонков → "No upcoming calls. Use /schedule to plan one!"
- [ ] Включает "To cancel a call, use /cancel (coming soon)"

### toggle_ai callback

- [ ] Извлекает room_name из callback_data `toggle_ai_{room_name}`
- [ ] Проверяет права: `room.host&.telegram_id == callback_query.from.id` (только хост может переключать AI)
- [ ] toggle_ai для комнаты без host_id (S01-комнаты) → silent ignore (return)
- [ ] toggle_ai: nil-check для `callback_query.message` — Telegram не отдаёт message для сообщений старше 48 часов. Если nil → silent ignore (answer_callback_query с текстом "Message expired, create a new call")
- [ ] Переключает `room.ai_enabled`
- [ ] Обновляет inline keyboard через `edit_message_reply_markup`

### Прочее

- [ ] Неизвестные команды → friendly reply с предложением /help
- [ ] Все сообщения бота на английском

---

## Заметки

- /schedule flow вынесен в отдельную задачу T016 (state machine + парсинг + confirmation)
- Здесь реализуется каркас handle/handle_callback и простые команды
- /call создаёт LiveKit room сразу (в отличие от /schedule, где lazy creation)
- Зависимость от T002 (LivekitService) — /call вызывает `LivekitService.new.create_room`
