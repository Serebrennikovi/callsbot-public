# Задача: Python Agent — STT pipeline (Whisper)

**ID:** CLB-T025
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T020 (PoC — определяет API)

---

## Описание

Реализовать основу Python-агента: подключение к LiveKit, auto-register mode, проверка хоста через Rails API, Whisper STT pipeline для транскрипции аудио всех участников. Это базовый слой, на котором строятся Realtime mode (T026) и summary (T027).

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/agent.py` | Создать — entrypoint, WorkerOptions, STT pipeline |
| `agent/stt_buffer.py` | Создать — SttBuffer (накопление транскрипта) |
| `agent/api_client.py` | Создать — `check_room_info()` (проверка хоста и ai_enabled) |
| `agent/requirements.txt` | Создать/обновить |
| `agent/.env.example` | Создать/обновить |

---

## Acceptance Criteria

- [ ] `agent.py`: entrypoint с `WorkerOptions`, agent name `"callsbot-ai"`
- [ ] Auto-subscribe `AUDIO_ONLY`
- [ ] Проверка хоста через `check_room_info()` (GET /api/rooms/:room_name/info)
- [ ] Если нет хоста (`has_host: false`) или `ai_enabled: false` → агент отключается
- [ ] Whisper STT подписан на аудио всех участников (паттерн из PoC)
- [ ] STT-сегменты с speaker identity записываются в `SttBuffer`
- [ ] `SttBuffer`: append, get_transcript (с max_chars усечением), is_empty
- [ ] `check_room_info()`: retry 3 раза с exponential backoff (1s, 2s)
- [ ] Агент запускается через `python -m agent dev` (livekit-agents CLI)
- [ ] Все ENV переменные документированы в `.env.example`
- [ ] Unit-тесты для `SttBuffer` (append, get_transcript, truncation, is_empty)
- [ ] Unit-тесты для `check_room_info` (mock httpx: success, failure, retry)

---

## Заметки

API для STT-подписки определяется результатом PoC (T020). Не начинать без завершённого PoC.

`agent/poc_agent.py` (из T020) может быть удалён после реализации T025 — его код переходит в `agent/agent.py`.

Systemd unit (`infra/callsbot-agent.service`) и `agent/README.md` — вынесены в задачу «Deploy на VPS» (секция HANDOFF).
