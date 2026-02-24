# Задача: LivekitService — обёртка над LiveKit SDK

**ID:** CLB-T002
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** done
**Приоритет:** P0
**Размер:** S
**Зависит от:** CLB-T001

---

## Описание

Реализовать сервисный класс `LivekitService` — обёртку над `livekit-server-sdk-ruby`. Методы: `create_room`, `generate_token`, `delete_room`, `list_rooms`. Токены генерируются с правами `canPublish`, `canSubscribe`, `canPublishData`, и опционально `roomAdmin`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/services/livekit_service.rb` | Создать |
| `test/services/livekit_service_test.rb` | Создать (unit-тесты с mock) |

---

## Acceptance Criteria

- [x] `LivekitService.new` инициализируется с ENV-переменными (LIVEKIT_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET)
- [x] `create_room(room_name, empty_timeout: 300)` — создаёт комнату на LiveKit (idempotent)
- [x] `generate_token(room_name, identity, name, room_admin: false)` — возвращает JWT с правами roomJoin, canPublish, canSubscribe, canPublishData; roomAdmin по параметру
- [x] `delete_room(room_name)` — удаляет комнату на LiveKit
- [x] `list_rooms` — возвращает список комнат
- [x] Unit-тесты с мокированным LiveKit SDK: create_room, generate_token, delete_room вызываются корректно

---

## Заметки

- `canPublishData: true` нужен для data messages (S03 — toggle AI speaking)
- `room_admin: false` по умолчанию. В S02 хост получает `room_admin: true`
