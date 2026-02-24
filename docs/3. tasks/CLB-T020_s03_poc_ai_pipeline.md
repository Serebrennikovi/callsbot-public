# Задача: PoC — валидация AI pipeline

**ID:** CLB-T020
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** L
**Зависит от:** LiveKit dev-сервер + тестовая комната с аудио (можно без Rails — standalone LiveKit)

---

## Описание

Proof-of-Concept для валидации двухрежимного AI pipeline. Проверить, что Whisper STT через livekit-agents работает для транскрипции room audio, AgentSession (Realtime) можно динамически создавать/уничтожать, и STT-транскрипт можно инжектить в Realtime instructions. Результат PoC определяет финальную архитектуру agent.py.

---

## Файлы

| Файл | Действие |
|------|----------|
| `agent/poc_agent.py` | Создать — минимальный агент для тестирования |
| `agent/requirements.txt` | Создать — зависимости Python |
| `agent/.env.example` | Создать — шаблон переменных |

---

## Acceptance Criteria

- [ ] Whisper STT через `livekit-plugins-openai` подписан на аудио всех участников в комнате
- [ ] STT получает текстовые сегменты и определяет speaker (participant identity)
- [ ] Транскрипт накапливается в буфере (SttBuffer или аналог)
- [ ] AgentSession (Realtime) создаётся динамически в рамках одного entrypoint
- [ ] Текстовый контекст (STT-транскрипт) инжектится в Realtime instructions
- [ ] Realtime session корректно закрывается (graceful close)
- [ ] После закрытия Realtime — агент возвращается в STT-only mode
- [ ] Зафиксирован точный API livekit-agents для всех операций выше
- [ ] Результат PoC задокументирован: что работает, что нет, какие API использованы

---

## Exit Criteria (pass/fail)

### Must-have (без них архитектура невозможна, PoC = fail):

- [ ] **STT получает текст:** Whisper STT через livekit-agents/plugins получает текстовые сегменты из room audio
- [ ] **AgentSession (Realtime) создаётся динамически:** в рамках одного entrypoint можно запустить Realtime session по событию (data message)
- [ ] **Инжект контекста:** текстовый транскрипт передаётся в Realtime instructions и агент его "знает"

### Nice-to-have (можно обойти, не блокируют):

- [ ] **Speaker identification:** STT определяет кто говорит (fallback: все сегменты как "Unknown")
- [ ] **Graceful close Realtime:** session корректно закрывается с получением conversation_history (fallback: kill session, history не извлекается)
- [ ] **Return to STT-only:** после закрытия Realtime STT продолжает работать (fallback: перезапуск agent)

### Если must-have провалился:

Документировать что именно не работает, какие альтернативные API доступны. Возможные fallback:
1. Whisper STT напрямую (raw audio из LiveKit, без livekit-plugins)
2. AgentSession создаётся сразу с `modalities: ["text"]`, переключается на `["text", "audio"]`
3. Два отдельных процесса: STT-worker + Realtime-worker

---

## Заметки

Ключевые вопросы из спеки (секция PoC):
1. Как подписать Whisper STT на аудио всех участников (не через AgentSession)
2. Получает ли STT speaker identification (кто говорит)
3. Можно ли динамически создавать/уничтожать AgentSession (Realtime) в рамках одного entrypoint
4. Формат `conversation_history` — содержит ли STT-транскрипт или только Realtime turns

**БЛОКЕР:** Не начинать задачи T025–T027 (full agent implementation) без завершения PoC. Если PoC провалится — архитектура agent.py пересматривается.

**Можно запускать без Rails:** PoC не требует Rails-приложения. Достаточно dev-версии LiveKit (`livekit-server --dev`) и тестовой комнаты с аудио (через LiveKit Playground или два браузера). Проверка host/ai_enabled (Rails API) — не входит в PoC.
