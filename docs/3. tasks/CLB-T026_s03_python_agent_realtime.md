# Задача: Python Agent — Realtime mode + speaking toggle

**ID:** CLB-T026
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T025 (STT pipeline)

---

## Описание

Добавить в агент Realtime mode: приём data messages для toggle speaking (только от хоста), динамическое создание/уничтожение AgentSession (Realtime), инжект STT-транскрипта в instructions, подтверждение состояния всем участникам.

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/agent.py` | Изменить — добавить Realtime mode, data message handler |

---

## Acceptance Criteria

- [ ] Обработка data message `{"type": "set_ai_speaking", "enabled": true/false}`
- [ ] Проверка отправителя: `test-token` — только хост
- [ ] `enabled: true` + нет active session → создать AgentSession (Realtime)
- [ ] При создании Realtime session — инжект STT-транскрипта (max 20k chars) в instructions
- [ ] System prompt агента соответствует спеке (секция "System prompt агента")
- [ ] `enabled: false` + есть active session → graceful close Realtime session
- [ ] При закрытии Realtime session — `conversation_history` (ответы агента) извлекается и добавляется в `SttBuffer` (чтобы ответы агента попали в саммари)
- [ ] После close — STT продолжает работать (возврат в STT-only mode)
- [ ] Подтверждение состояния: data message `{"type": "ai_speaking_state", "enabled": true/false}` всем участникам
- [ ] Error handling: если Realtime session не создалась — data message `{"type": "ai_speaking_state", "enabled": false, "error": "AI unavailable, please try again later"}`
- [ ] Игнорирование невалидных data messages (не JSON, неизвестный type)
- [ ] Игнорирование data messages от не-хостов
- [ ] Тесты: enable от хоста → Realtime starts, disable → Realtime stops, enable от гостя → ignored, invalid JSON → ignored, Realtime error → error message sent

---

## Заметки

API для создания/уничтожения AgentSession определяется результатом PoC (T020). Explicit enable/disable (не toggle) предотвращает race condition при одновременных нажатиях.
