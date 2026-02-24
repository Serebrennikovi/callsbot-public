# Задача: TelegramBotService

**ID:** CLB-T013
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T011, CLB-T014

---

## Описание

Реализовать `TelegramBotService` — обёртка над `telegram-bot-ruby` для отправки сообщений, inline-кнопок, typing action, edit_message. Включает хелперы для построения inline-клавиатур: join_button, ai_toggle_button, schedule_confirm_buttons, полная room keyboard.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/telegram_bot_service.rb` | Создать |
| `test/services/telegram_bot_service_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `send_message(chat_id:, text:, reply_markup:, parse_mode: "HTML")`
- [ ] `send_typing(chat_id:)` — sendChatAction с action: "typing"
- [ ] `answer_callback_query(callback_query_id:, text:)`
- [ ] `edit_message_text(chat_id:, message_id:, text:, reply_markup:, parse_mode:)`
- [ ] `edit_message_reply_markup(chat_id:, message_id:, reply_markup:)`
- [ ] `join_button(room_name, host_secret: nil)` — URL-кнопка, с ?hs= если host_secret
- [ ] `ai_toggle_button(room_name, ai_enabled:)` — callback-кнопка "🤖 Disable AI" / "🤖 Enable AI"
- [ ] `schedule_confirm_buttons` — inline keyboard ✅/✏️/❌
- [ ] `build_room_buttons(room, host_secret:)` — полная клавиатура: Join + Calendar + AI toggle
- [ ] Тесты: проверка формирования кнопок, URL с host_secret

---

## Заметки

- `Telegram::Bot::Client.new(ENV["TELEGRAM_BOT_TOKEN"])` — инициализация в конструкторе
- Кнопки бывают URL (Join Room, Google Calendar) и callback (schedule confirm, AI toggle)
- `build_room_buttons` используется в /call, /schedule confirm и SendReminderJob
- Зависимость от T014 обусловлена тем, что `build_room_buttons` вызывает `CalendarLinkService.google_calendar_url`. Цепочка: T011 → T014 → T013 → T015
