# Задача: Host Token + End for Everyone (frontend)

**ID:** CLB-T018
**Спецификация:** docs/2. specifications/CLB-S02_telegram_bot.md
**Статус:** draft
**Приоритет:** P0
**Размер:** M
**Зависит от:** CLB-T004, CLB-T007, CLB-T011

---

## Описание

Реализовать host-привилегии в видеокомнате: token API возвращает `roomAdmin` при наличии `host_secret`, DELETE /api/rooms проверяет host_secret для TG-комнат. На фронте — кнопка "End for Everyone" только для хоста.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/controllers/api/rooms_controller.rb` | Изменить — host_secret → roomAdmin, is_host в response; destroy проверяет host_secret |
| `app/javascript/components/RoomApp.jsx` | Изменить — передать hostSecret в handleJoin, isHost в state |
| `app/javascript/components/VideoRoom.jsx` | Изменить — передать isHost в CustomControlBar |
| `app/javascript/components/CustomControlBar.jsx` | Изменить — добавить "End for Everyone" кнопку |
| `app/javascript/entrypoints/room.js` | Изменить — читать `hs` из URL search params |
| `test/controllers/api/rooms_controller_test.rb` | Изменить — тесты host token, destroy auth |

---

## Acceptance Criteria

### Backend (API)

- [ ] `POST /api/rooms/:room_name/token` — если `host_secret` совпадает → roomAdmin: true в JWT
- [ ] Response включает `is_host: true/false`
- [ ] Response включает `ai_enabled: room.ai_enabled` (используется в S03 для AiVoiceToggle)
- [ ] `DELETE /api/rooms/:room_name` — если room.host_id present → проверяет host_secret
- [ ] Комнаты из S01 (без host_id) — destroy без проверки (MVP ограничение)

### Frontend

- [ ] `room.js` entrypoint читает `hs` из `window.location.search`
- [ ] `RoomApp` передаёт `hostSecret` в POST /api/token body
- [ ] `RoomApp` сохраняет `isHost` из response в state
- [ ] `CustomControlBar` показывает "End for Everyone" только если `isHost === true`
- [ ] "End for Everyone" вызывает `DELETE /api/rooms/${roomName}` с host_secret в body
- [ ] Гость видит только "Leave Room"

### Безопасность

- [ ] `host_secret` передаётся в POST body (не URL) при запросе token
- [ ] `host_secret` в `filter_parameters` (из T011)

---

## Заметки

- Зависит от S01 задач (T004 — API controller, T007 — React island)
- `isHost` flow: URL ?hs= → POST body → response is_host → React state → CustomControlBar
- Это "мост" между S01 (frontend) и S02 (TG bot с host concept)
- **DELETE body parsing:** Rails 7 парсит JSON body для DELETE-запросов, если клиент отправляет `Content-Type: application/json`. Убедиться, что frontend `fetch` для "End for Everyone" включает `headers: { "Content-Type": "application/json" }` — иначе `params[:host_secret]` будет nil. Это не API-only приложение, поэтому дополнительная настройка parameter parsers не требуется
