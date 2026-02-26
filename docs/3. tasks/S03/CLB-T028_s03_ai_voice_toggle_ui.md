# Задача: React — кнопка AI Voice toggle в CustomControlBar

**ID:** CLB-T028
**Спецификация:** [CLB-S03_ai_agent.md](../2.%20specifications/CLB-S03_ai_agent.md)
**Статус:** draft
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T007 (React island + CustomControlBar), CLB-T018 (host token + isHost prop + ai_enabled в token response)

---

## Описание

Добавить компонент `AiVoiceToggle` в `CustomControlBar` — кнопка для хоста (toggle AI speaking) и индикатор для гостей (AI Active). Общение с агентом через LiveKit data messages.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/components/AiVoiceToggle.jsx` | Создать |
| `app/javascript/components/CustomControlBar.jsx` | Изменить — добавить AiVoiceToggle |

---

## Acceptance Criteria

- [ ] Компонент `AiVoiceToggle` принимает prop `isHost`
- [ ] **Хост видит:** кнопку toggle (AI Off / AI On / pending "...")
- [ ] **Гости видят:** только индикатор "AI Active" (когда AI включён), без кнопки
- [ ] При нажатии → data message `{"type": "set_ai_speaking", "enabled": true/false}` (explicit, не toggle)
- [ ] Слушает data message `{"type": "ai_speaking_state", "enabled": true/false}` от агента
- [ ] При получении подтверждения → обновляет UI state
- [ ] Error handling: если `ai_speaking_state` содержит `error` → логировать в console
- [ ] Pending state: кнопка disabled пока ждём подтверждения от агента
- [ ] 5-секундный timeout: если подтверждение не получено → сброс pending, warn в console
- [ ] Если `aiEnabled` prop = false (приватный звонок без AI) → кнопка НЕ рендерится (ни для хоста, ни для гостей)
- [ ] `aiEnabled` prop flow: `POST /api/token` response `ai_enabled: true/false` → RoomApp state → VideoRoom → CustomControlBar → AiVoiceToggle
- [ ] `AiVoiceToggle` встроен в `CustomControlBar` рядом с Mic/Camera/Leave
- [ ] Использует `useRoomContext()` для доступа к room и `DataPacket_Kind.RELIABLE`

---

## Заметки

`isHost` prop flow: URL `?hs=` → POST /api/token → response `is_host: true` → RoomApp state → VideoRoom → CustomControlBar → AiVoiceToggle. Подробности в CLB-S02 спеке.

**ai_enabled:** POST /api/token response должен возвращать `ai_enabled` (из `room.ai_enabled`). Если `ai_enabled: false` — кнопка не рендерится, хост не видит зависающий UI при отсутствии агента.
