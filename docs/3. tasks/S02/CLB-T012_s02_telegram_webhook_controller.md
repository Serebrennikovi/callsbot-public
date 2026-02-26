# Задача: Telegram Webhook Controller

**ID:** CLB-T012
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011

---

## Описание

Реализовать `TelegramWebhooksController` — приём Telegram webhook, аутентификация по `X-Telegram-Bot-Api-Secret-Token`, idempotency по `update_id` в Redis, роутинг в `TelegramCommandHandler`. Добавить маршрут и rake-задачу для регистрации webhook.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/telegram_webhooks_controller.rb` | Создать |
| `config/routes.rb` | Изменить — добавить `post "/telegram/webhook"` |
| `lib/tasks/telegram.rake` | Создать — rake task `telegram:set_webhook` |
| `Gemfile` | Изменить — добавить `telegram-bot-ruby ~> 2.5` |
| `.env.example` | Изменить — добавить TELEGRAM_BOT_TOKEN, TELEGRAM_WEBHOOK_SECRET, APP_BASE_URL |
| `test/controllers/telegram_webhooks_controller_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `POST /telegram/webhook` принимает Telegram Update
- [ ] Проверка `X-Telegram-Bot-Api-Secret-Token` → 401 при несовпадении
- [ ] Idempotency: `SETNX tg_update:{update_id} 1 EX 60` в Redis. Повторный update → 200 OK, skip
- [ ] message → передаётся в `TelegramCommandHandler#handle`
- [ ] callback_query → передаётся в `TelegramCommandHandler#handle_callback`
- [ ] Всегда возвращает 200 OK (даже при ошибках обработки)
- [ ] `protect_from_forgery with: :null_session` (нет CSRF для webhook)
- [ ] Rake task `telegram:set_webhook` регистрирует webhook URL с secret_token
- [ ] Создать stub `TelegramCommandHandler` с no-op `handle` и `handle_callback` (реализация — в T015), чтобы контроллер компилировался и тесты роутинга проходили
- [ ] Тесты: валидный/невалидный secret, повторный update_id

---

## Заметки

- Контроллер тонкий — вся бизнес-логика в `TelegramCommandHandler`
- Telegram ретраит при non-200, поэтому всегда отвечаем 200
- TelegramCommandHandler полностью реализуется в T015 — здесь только stub
