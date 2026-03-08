# Задача: Storybook инфраструктура для CLB

**ID:** CLB-T037
**Спецификация:** docs/2. specifications/CLB-S05_storybook_and_livekit_architecture.md
**Статус:** draft
**Приоритет:** P1
**Размер:** L
**Зависит от:** —

---

## Описание

Подключить Storybook как локальный инструмент разработки и ревью UI-компонентов видеокомнаты.  
Сделать базовую конфигурацию (Storybook 8.x + `@storybook/react-vite`), скрипты запуска/сборки, интеграцию Tailwind 4, запуск через Docker-контур проекта, и базовый mock-layer для LiveKit-зависимых stories.

---

## Файлы

| Файл | Действие |
|------|----------|
| `package.json` | Изменить — добавить `storybook`/`build-storybook` scripts |
| `.storybook/main.*` | Создать — базовая конфигурация Storybook |
| `.storybook/preview.*` | Создать — глобальные стили/декораторы |
| `.storybook/manager.*` | Создать/изменить при необходимости |
| `.storybook/mocks/livekit.*` | Создать — базовые моки `useRoomContext`, room events, `publishData` (или эквивалентная инфраструктура) |
| `.storybook/mocks/scenarios.*` | Создать — сценарные данные для LiveKit/network состояний |
| `docker-compose.yml` или `docker-compose.override.yml` | Изменить — запуск Storybook dev-server с пробросом порта |
| `README.md` или `docs/4. guides/*` | Обновить — как запускать Storybook в CLB |

---

## Acceptance Criteria

- [ ] Storybook успешно устанавливается и запускается в Docker-контуре проекта (`docker compose ... npm run storybook`).
- [ ] Добавлена команда `npm run build-storybook` и она выполняется без ошибок.
- [ ] Storybook не ломает существующие команды сборки (`npm run build`, `npm run build:dev`).
- [ ] В `.storybook/main.*` явно зафиксирован `@storybook/react-vite` и версия Storybook `8.x`.
- [ ] Глобальные стили компонентов подключаются в stories (без ручного импорта в каждой story) и зафиксирован единый способ их получения.
- [ ] Tailwind 4 утилитарные классы корректно рендерятся в Storybook.
- [ ] Добавлена базовая инфраструктура моков LiveKit, на которую могут опираться `AiVoiceToggle`/`CustomControlBar`/`VideoRoom` stories.
- [ ] Настроен доступ к Storybook dev-server из Docker (проброшен порт и проверен локальный доступ).
- [ ] Добавлена краткая инструкция по запуску/использованию Storybook в документацию проекта.
- [ ] `PROD-SMOKE-PLAYWRIGHT: N/A` (инфраструктурная dev-задача без изменения runtime-поведения продукта).

---

## Заметки

- Не менять production entrypoints ради Storybook.
- Любые compatibility-хаки должны быть локализованы в `.storybook/`.
