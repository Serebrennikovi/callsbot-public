# Задача: Интеграционные тесты S03 (AI Agent flow)

**ID:** CLB-T029
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P1
**Размер:** M
**Зависит от:** CLB-T021–T028 (все задачи S03)

---

## Описание

Интеграционные тесты для всего flow S03: от POST саммари до отправки в Telegram, idempotency, проверка anonymous room skip, full flow agent → Rails → TG.

---

## Файлы

| Файл | Действие |
|------|----------|
| `test/integration/summaries_flow_test.rb` | Создать |
| `agent/tests/test_integration.py` | Создать |

---

## Acceptance Criteria

### Rails integration tests:
- [ ] Full flow: Agent POST /api/summaries → CallSummary created → DeliverSummaryJob enqueued → TG message sent (mock)
- [ ] Duplicate summary: POST twice with same room_name → only one CallSummary, one TG message
- [ ] Invalid secret: POST без секрета → 401, no records created
- [ ] Room not found: POST с несуществующим room_name → 404

### Python integration tests:
- [ ] Empty call: пустой SttBuffer → no summary POST (mock)
- [ ] Retry: Rails returns 500 → agent retries → success on 2nd attempt (mock)
- [ ] Anonymous room: check_room_info → has_host:false → agent не подключается (mock)
- [ ] Private room: check_room_info → ai_enabled:false → agent не подключается (mock)

### Ручное тестирование (checklist, не автоматизировано):
- [ ] Agent joins TG room — «CallsBot AI» видно в участниках
- [ ] Agent skips web room — агент НЕ появляется
- [ ] Host-only toggle — хост видит кнопку, гость — индикатор
- [ ] STT → Realtime context — агент знает контекст предыдущего разговора
- [ ] Summary delivery — саммари приходит в TG после завершения
- [ ] OpenAI down — отключить OPENAI_API_KEY → включить speaking → ошибка в UI (не crash)

---

## Заметки

Python integration tests используют mock для httpx и LiveKit. Полное end-to-end тестирование (реальный LiveKit + Realtime) — ручное.
