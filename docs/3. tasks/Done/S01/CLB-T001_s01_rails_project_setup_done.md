# Задача: Rails-проект и инфраструктура (Docker)

**ID:** CLB-T001
**Спецификация:** docs/2. specifications/CLB-S01_video_room_by_link.md
**Статус:** done
**Приоритет:** P0
**Размер:** L
**Зависит от:** —

---

## Описание

Настроить Rails-приложение с Docker-средой разработки (PostgreSQL, Redis, app). Проект уже создан через `rails new` — нужно настроить Docker, зависимости (Gemfile, package.json), environment variables через dotenv, Redis connection. Создать миграцию таблицы `rooms` и модель с валидациями.

**ВАЖНО:** Вся разработка и тестирование ведётся через Docker. НЕ устанавливать Ruby, PostgreSQL, Redis, Node.js локально.

---

## Docker-среда

Проект уже содержит:
- `docker-compose.yml` — dev-среда (app, postgres, redis, sidekiq)
- `Dockerfile.dev` — dev-контейнер (Ruby 3.2 + Node.js 20)
- `Dockerfile` — production (не трогать)

Все команды выполнять через Docker:
```bash
# Запуск среды
docker compose up -d postgres redis
docker compose run --rm app bundle install
docker compose run --rm app npm install
docker compose run --rm app bin/rails db:create db:migrate

# Запуск тестов
docker compose run --rm -e RAILS_ENV=test app bin/rails db:create db:migrate
docker compose run --rm -e RAILS_ENV=test app bin/rails test

# Запуск всего
docker compose up
```

---

## Файлы

| Файл | Действие |
|------|----------|
| `Gemfile` | Добавить `livekit-server-sdk`, `dotenv-rails`, `rack-attack`, `sidekiq`, `sidekiq-cron` |
| `package.json` | Базовая конфигурация (esbuild scripts для application.js) |
| `.env.example` | Создать с LIVEKIT_URL, LIVEKIT_WS_URL, LIVEKIT_API_KEY, LIVEKIT_API_SECRET, REDIS_URL |
| `.env` | Создать из `.env.example` с dev-значениями (если не существует) |
| `config/initializers/redis.rb` | Создать Redis connection |
| `db/migrate/xxx_create_rooms.rb` | Создать миграцию rooms |
| `app/models/room.rb` | Модель с валидациями (room_name presence/uniqueness, status inclusion) |
| `test/models/room_test.rb` | Создать — unit-тесты модели Room |

---

## Acceptance Criteria

- [x] Gemfile: `livekit-server-sdk ~> 0.9`, `dotenv-rails`, `rack-attack ~> 6.7`, `sidekiq`, `sidekiq-cron`
- [x] esbuild конфигурация: `--format=iife`, один entrypoint (application.js). Entrypoint room.js добавляется в T006
- [x] `.env.example` со всеми переменными окружения
- [x] Redis initializer (ConnectionPool)
- [x] Миграция `rooms`: room_name (string, unique, not null, index), status (string, default: "active"), topic (string, nullable), ended_at (datetime, nullable), timestamps
- [x] Модель Room: валидации room_name (presence, uniqueness), status (inclusion: active/ended)
- [x] `docker compose run --rm app bin/rails db:create db:migrate` проходит без ошибок
- [x] Модель Room: тесты валидаций проходят (`docker compose run --rm -e RAILS_ENV=test app bin/rails test test/models/room_test.rb`)
- [x] `docker compose up` запускает app + postgres + redis + sidekiq
- [x] Sidekiq подключается к Redis без ошибок (видно в логах `docker compose logs sidekiq`)

---

## Заметки

- `--format=iife` (не `esm`) — для совместимости с Rails asset pipeline (`<script>` без `type="module"`)
- Frontend-зависимости (react, livekit-client, @livekit/components-*) устанавливаются в T006, не здесь
- Таблица `users` НЕ создаётся в S01 — будет в S02
- `sidekiq` и `sidekiq-cron` добавлены в Gemfile для CLB-T008 (RoomCleanupJob)
- Проект уже создан через `rails new`, НЕ запускать `rails new` повторно
- Docker-среда (docker-compose.yml, Dockerfile.dev) уже настроена — использовать как есть
