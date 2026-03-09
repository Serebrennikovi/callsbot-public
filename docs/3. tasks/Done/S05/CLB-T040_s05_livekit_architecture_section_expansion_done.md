# Задача: Расширить секцию LiveKit в архитектуре CLB

**ID:** CLB-T040
**Спецификация:** docs/2. specifications/CLB-S05_storybook_and_livekit_architecture.md
**Статус:** done
**Приоритет:** P2
**Размер:** S
**Зависит от:** —

---

## Описание

Добавить в архитектурный документ отдельную подробную секцию `LiveKit в CallsBot`, которая объясняет текущую реализацию и её границы.  
Синхронизировать формулировки и ссылки с `CLB-S01`, `CLB-S02`, `CLB-S03` и `sdk_reference.md`.

---

## Файлы

| Файл | Действие |
|------|----------|
| `docs/CLB-architecture.md` | Изменить — добавить/расширить секцию `LiveKit в CallsBot` |
| `docs/CLB-HANDOFF.md` | Изменить — добавить ссылку на S05 и/или новую секцию (при необходимости) |
| `docs/CLB-CHANGELOG.md` | Изменить — зафиксировать изменение документации |

---

## Acceptance Criteria

- [ ] В `CLB-architecture.md` добавлена отдельная секция `LiveKit в CallsBot`.
- [ ] Секция описывает: роль LiveKit, lifecycle комнаты, token/role model, realtime events, интеграцию с AI-агентом, operational notes.
- [ ] Формулировки соответствуют фактическому поведению текущего кода (без speculative описаний).
- [ ] В рамках консолидации добавлен короткий список изменённых старых LiveKit-фрагментов: что удалено как дубль, что заменено ссылкой на новую секцию, что оставлено с обоснованием.
- [ ] Добавлены явные ссылки на `CLB-S01`, `CLB-S02`, `CLB-S03`, `sdk_reference.md`.
- [ ] Обновления отражены в `CLB-CHANGELOG.md` и при необходимости в `CLB-HANDOFF.md`.
- [ ] `PROD-SMOKE-PLAYWRIGHT: N/A` (документационная задача без изменения runtime-поведения продукта).

---

## Code Review #1 (2026-03-09, chat)

Придирчивый кодревью содержимого секции `LiveKit в CallsBot` в `CLB-architecture.md` (v4.3) и связанных изменений в `Ключевые модули`, `CLB-CHANGELOG.md`, `CLB-HANDOFF.md`.

Метод: cross-reference каждого утверждения в документации с фактическим кодом (`app/`, `agent/`, `app/javascript/components/`).

### MEDIUM (3)

**M1. HANDOFF не обновлён — AC #6 fail**
- `CLB-HANDOFF.md:123` — T040 всё ещё в статусе `draft`, должен быть ✅ + дата
- `CLB-HANDOFF.md:7` — "Последнее обновление" всё ещё "2026-03-08 — CLB-T039", должно быть 2026-03-09 — CLB-T040
- Task file не перенесён в `Done/S05/` и не переименован с суффиксом `_done.md` (конвенция проекта, HANDOFF:258)
- **Итог**: задача формально не закрыта по конвенциям проекта

**M2. HealthController TTL: документация "60s" vs код 5s**
- `CLB-architecture.md:305` — написано "60s TTL cache"
- `app/controllers/health_controller.rb:29` — `CACHE_TTL = 5.seconds`
- Фактическая ошибка в секции "Ключевые модули". Формально вне scope новой секции "LiveKit в CallsBot", но T040 проводил консолидацию в том же документе и мог заметить
- **Итог**: некорректная документация вводит в заблуждение о поведении кэширования health check

**M3. TelegramCommandHandler обходит singleton LivekitService**
- `app/services/telegram_command_handler.rb:92,109` — `LivekitService.new.create_room(...)` и `LivekitService.new.delete_room(...)`
- Все остальные вызовы в кодовой базе (`RoomsController`, `Api::RoomsController`, `RoomCleanupJob`, `HealthController`) используют `LivekitService.instance`
- `CLB-architecture.md:311` описывает LivekitService как "Thread-safe singleton (Mutex)"
- Фактически TelegramCommandHandler обходит thread-safe singleton — создаёт новые экземпляры без connection reuse
- **Итог**: код-баг, обнаружен при ревью документации. Не ошибка T040, но рассогласование между описанием и реальностью

### LOW (4)

**L1. Не упоминается `empty_timeout: 300` в секции LiveKit**
- `rooms_controller.rb:16`, `telegram_command_handler.rb:92` — `create_room(room_name, empty_timeout: 300)`
- 5-минутный auto-destroy пустой LiveKit-комнаты — ключевой операционный параметр lifecycle, но не описан ни в подразделе "Lifecycle комнаты", ни в "Operational notes"
- **Итог**: полезная деталь для дебага "почему комната исчезла из LiveKit"

**L2. Operational notes: не упоминаются Faraday timeouts**
- `LivekitService` настроен с `open_timeout: 3s, read_timeout: 5s`
- При таймауте пользователь получает 503 "Video service temporarily unavailable"
- Полезно для диагностики, но есть в комментариях к коду

**L3. `roomName` не URL-encoded в DELETE fetch**
- `CustomControlBar.jsx:111` — `` `/api/rooms/${roomName}` `` без `encodeURIComponent`
- Пре-существующая проблема (зафиксирована в T036 CR2), не ошибка T040
- Практический риск минимален: roomName генерируется как UUID-like строка

**L4. CLB-S05 не указан в ссылках секции LiveKit**
- Строка 132: ссылки на CLB-S01, S02, S03, sdk_reference — CLB-S05 (которой принадлежит T040) отсутствует
- В общей таблице "Связанные документы" (строка 442) S05 уже есть
- AC не требует ссылку на S05 — опциональное улучшение

### Итог

| Severity | Count | Blocking? |
|----------|-------|-----------|
| CRITICAL | 0 | — |
| HIGH | 0 | — |
| MEDIUM | 3 | M1 блокирует закрытие задачи (AC #6) |
| LOW | 4 | Нет |

**Вердикт**: содержание секции "LiveKit в CallsBot" **качественное** — все 20 проверенных утверждений фактически корректны относительно кода, спекулятивных описаний нет, консолидация дублей выполнена корректно, ссылки рабочие.

Блокирующая проблема одна: M1 (HANDOFF/task file не финализированы по конвенциям). M2 и M3 — pre-existing issues, обнаруженные при ревью.

---

## Заметки

- Фокус на инженерной ясности: как система работает сейчас, а не roadmap.
