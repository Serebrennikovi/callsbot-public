# CLAUDE.md — CallsBot

## Проект

CallsBot — standalone видеозвонки с AI-ассистентом и Telegram-ботом.

## Tech Stack

- Backend: Ruby on Rails 7.1
- Frontend: Hotwire (Turbo + Stimulus) + LiveKit JS SDK (esbuild)
- AI Agent: Python (livekit-agents + OpenAI Realtime)
- Database: PostgreSQL
- Jobs: Sidekiq + Redis
- Video: LiveKit (self-hosted на VPS)
- Bot: Telegram Bot API (webhook mode)

## Ключевые документы

- `docs/CLB-HANDOFF.md` — текущий статус, задачи, приоритеты
- `docs/CLB-architecture.md` — архитектура системы
- `docs/CLB-CHANGELOG.md` — журнал изменений

## Dev Environment

Вся разработка через Docker. НЕ устанавливать Ruby, PostgreSQL, Redis, Node.js локально.

```bash
docker compose up                                    # запуск всех сервисов
docker compose run --rm app bin/rails test           # Rails тесты
docker compose run --rm agent-test                   # Python agent тесты
docker compose run --rm app bin/rails db:migrate     # миграции
docker compose run --rm app bundle install           # установка gems
docker compose run --rm app npm install              # установка npm packages
```

## Правила

### Код
- Весь код пишем с нуля. Код из Bizdevim (remix-of-bizdevim) ЗАПРЕЩЁН к копированию
- Можно использовать LiveKit SDK (open-source) и стандартные gems/packages
- `reference/` — read-only папка с примерами кода, НЕ для продакшена

### Документация
- Префикс проекта: **CLB**
- Конвенции именования: `docs/4. guides/doc_conventions.md`
- Как писать спеки: `docs/4. guides/specifications_guide.md`
- Декомпозиция: `docs/4. guides/task_decomposition_guide.md`

### Git-коммиты
- Коммитить ТОЛЬКО по явной просьбе пользователя
- НЕ коммитить изменения только в документации

### Локализация
- Код и комментарии — на английском
- Документация — на русском (допускается)
- UI пока на английском
