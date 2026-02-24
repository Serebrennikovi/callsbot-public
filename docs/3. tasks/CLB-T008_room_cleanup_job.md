# Задача: RoomCleanupJob — синхронизация LiveKit ↔ DB

**ID:** CLB-T008
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** draft
**Приоритет:** P1
**Размер:** M
**Зависит от:** CLB-T001, CLB-T002

---

## Описание

Реализовать `RoomCleanupJob` — периодическую задачу (каждые 5 минут), которая синхронизирует состояние комнат между LiveKit и DB. Комнаты, удалённые на LiveKit по empty_timeout, помечаются как ended в DB.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/jobs/room_cleanup_job.rb` | Создать |
| `config/initializers/sidekiq.rb` | Создать/обновить — настройка Sidekiq + cron |
| `config/sidekiq_cron.yml` или инициализатор | Создать — расписание каждые 5 минут |
| `test/jobs/room_cleanup_job_test.rb` | Создать |

---

## Acceptance Criteria

- [ ] `RoomCleanupJob` выполняется каждые 5 минут (sidekiq-cron)
- [ ] Находит все Room со статусом `active` и `created_at < 10.minutes.ago`
- [ ] Для каждой оставшейся: проверяет существование на LiveKit через `LivekitService.list_rooms`
- [ ] Если комната не существует на LiveKit → обновляет `status = "ended"`, `ended_at = Time.current`
- [ ] Если комната существует на LiveKit → не трогает
- [ ] Тесты: active room без LiveKit → ended; active room с LiveKit → без изменений; fresh room (< 10 min) → пропускается
- [ ] sidekiq-cron config создан, job зарегистрирован в расписании (каждые 5 минут)

---

## Заметки

- Фильтр `10.minutes.ago` — чуть больше empty_timeout (300 сек), чтобы не проверять только что созданные комнаты
- Шаг 2 из спеки (фильтр по `scheduled_calls` через LEFT JOIN) **пропущен**: таблицы `scheduled_calls` нет в S01 scope. Добавляется в S02
- В будущем (v2) polling можно заменить на LiveKit webhook `room_finished`
