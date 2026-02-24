# Задача: CalendarLinkService + ParseScheduleService

**ID:** CLB-T014
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T011

---

## Описание

Реализовать два сервиса: `CalendarLinkService` — генерация Google Calendar deeplink URL, и `ParseScheduleService` — NLP-парсинг свободного текста /schedule через GPT-4o-mini.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/calendar_link_service.rb` | Создать |
| `app/services/parse_schedule_service.rb` | Создать |
| `Gemfile` | Изменить — добавить `ruby-openai ~> 7.0` |
| `test/services/calendar_link_service_test.rb` | Создать |
| `test/services/parse_schedule_service_test.rb` | Создать |

---

## Acceptance Criteria

### CalendarLinkService

- [ ] `CalendarLinkService.google_calendar_url(topic:, start_time:, duration_minutes: 60, join_url: nil)`
- [ ] URL format: `https://calendar.google.com/calendar/render?action=TEMPLATE&text=...&dates=.../...&details=...`
- [ ] Даты в UTC формате `YYYYMMDDTHHMMSSz`
- [ ] `join_url` включается в details если передан
- [ ] Тесты: корректный URL, правильные даты, с/без join_url

### ParseScheduleService

- [ ] `ParseScheduleService.new.parse(text, context: nil)` → Hash с `topic` и `scheduled_at` (ISO 8601)
- [ ] System prompt включает текущее время в Moscow timezone
- [ ] `context` — для повторного парса при редактировании (✏️ Edit)
- [ ] GPT-4o-mini, response_format: json_object, temperature: 0.1, request_timeout: 5
- [ ] При ошибке OpenAI (Faraday::Error, JSON::ParserError) → raises `ParseScheduleService::Error`
- [ ] Тесты (с mock OpenAI): парсинг "завтра в 10 стендап", error handling

---

## Заметки

- Google Calendar deeplink НЕ содержит host_secret в join_url (безопасность)
- ParseScheduleService стоимость ~$0.00003/запрос — пренебрежимо мало
- При OpenAI unavailable — бот говорит "try again in a minute" (обрабатывается в TelegramCommandHandler)
