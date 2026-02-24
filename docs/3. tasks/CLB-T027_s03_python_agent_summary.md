# Задача: Python Agent — генерация саммари + api_client (POST)

**ID:** CLB-T027
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T025 (STT pipeline), CLB-T023 (SummariesController)

---

## Описание

Реализовать генерацию саммари при завершении звонка (shutdown callback): собрать полный транскрипт из SttBuffer, сгенерировать summary через GPT-4o (Chat Completions), отправить в Rails API через POST /api/summaries с retry.

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/summary.py` | Создать — `generate_summary()` через OpenAI Chat API |
| `agent/api_client.py` | Изменить — добавить `post_summary()` с retry |
| `agent/agent.py` | Изменить — добавить shutdown callback |

---

## Acceptance Criteria

- [ ] `generate_summary(transcript)` — вызов GPT-4o Chat Completions
- [ ] System prompt для саммари из спеки (язык auto-detect, ключевые темы, решения, action items)
- [ ] Пустой транскрипт → return None (не вызывать GPT)
- [ ] `max_tokens=1500`, `temperature=0.3` (1500 для покрытия кириллицы/CJK где больше токенов на слово)
- [ ] Использует `openai >= 1.0` API (`client.chat.completions.create`)
- [ ] `post_summary()` — POST /api/summaries с `X-Internal-Secret` header
- [ ] Отправляет `room_name`, `summary_text`, `transcript_text`
- [ ] Application-level retry: 3 попытки, exponential backoff (1s, 2s, 4s)
- [ ] Retry на connection errors И 5xx responses
- [ ] Shutdown callback в agent.py:
  - Если Realtime session ещё активна — вызывает `stop_realtime()` (извлекает conversation_history в SttBuffer)
  - Собирает полный транскрипт из SttBuffer (без усечения), включая Realtime history (ответы агента)
  - Если транскрипт не пустой → generate_summary → post_summary
  - Укладывается в 60-секундный shutdown timeout
- [ ] Unit-тесты: `generate_summary` (mock OpenAI: normal → text, empty → None)
- [ ] Unit-тесты: `post_summary` (mock httpx: success, retry при 500, 401)

---

## Заметки

Для саммари используется полный транскрипт (без усечения) — GPT-4o поддерживает 128k контекст. Усечение до 20k chars — только для Realtime injection (T026).
