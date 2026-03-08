# Задача: Stories для базовых UI-компонентов комнаты

**ID:** CLB-T038
**Спецификация:** docs/2. specifications/CLB-S05_storybook_and_livekit_architecture.md
**Статус:** draft
**Приоритет:** P1
**Размер:** M
**Зависит от:** CLB-T037

---

## Описание

Добавить stories для базовых компонентов UI, которые не требуют LiveKit context: формы, ошибки и диалог leave-flow.  
Покрыть как минимум happy-path и edge/error-состояния для каждого компонента.

---

## Файлы

| Файл | Действие |
|------|----------|
| `app/javascript/components/GuestJoinForm.stories.*` | Создать |
| `app/javascript/components/ErrorDisplay.stories.*` | Создать |
| `app/javascript/components/LeaveActionDialog.stories.*` | Создать |

---

## Acceptance Criteria

- [ ] Добавлены stories для `GuestJoinForm`, `ErrorDisplay`, `LeaveActionDialog`.
- [ ] Для каждого компонента есть минимум 2 состояния: позитивное и негативное/edge.
- [ ] Stories рендерятся в Storybook без подключения к реальному LiveKit.
- [ ] Общие фикстуры/моки не попадают в production bundle.
- [ ] Изменения в runtime-коде компонентов отсутствуют или минимальны и обоснованы.
- [ ] Если runtime-код UI изменён, выполнен `PROD-SMOKE-PLAYWRIGHT` с артефактами (`home`, `flow-start`, `flow-active`, `result.json`, commit SHA). Если runtime не менялся: `PROD-SMOKE-PLAYWRIGHT: N/A`.

---

## Заметки

- Предпочтительно держать stories рядом с компонентами.
- Проверить доступность: интерактивные элементы и тексты ошибок читаемы в Storybook.
