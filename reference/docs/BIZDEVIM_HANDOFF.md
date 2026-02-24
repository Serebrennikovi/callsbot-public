# Передача работы: [Название проекта]

<!--
ШАБЛОН HANDOFF-ДОКУМЕНТА
Этот документ — точка входа для любого, кто начинает работу над проектом.
Заполняйте секции по мере развития проекта.
-->

**Дата:** 2026-02-04
**Статус:** 🟡 S09 Testing
**Архитектура:** см. [ARCHITECTURE.md](ARCHITECTURE.md)
**История:** см. [CHANGELOG.md](CHANGELOG.md)
**Последнее обновление:** 2026-02-04 — T103 done (ICP from file: parse-icp-file), S10 complete

---

## Критически важно

<!--
Секция для важных предупреждений, которые нельзя пропустить.
Примеры:
- READ-ONLY папки, которые нельзя менять
- Секреты и credentials, которые нужно получить
- Ограничения доступа
- Известные критические баги
-->

| Что | Статус | Пояснение |
|-----|--------|-----------|
| [Пример: папка legacy/] | [READ-ONLY / DEPRECATED / etc.] | [Почему это важно] |

---

## Документация

### Структура папок

<!--
Опишите структуру вашего проекта/документации.
Адаптируйте под свою структуру.
-->

| Папка | Назначение |
|-------|------------|
| `1. business requirements/` | Бизнес-требования от стейкхолдеров |
| `2. specifications/` | Технические спецификации (спеки) |
| `3. tasks/` | Задачи на выполнение |
| `4. guides/` | Гайды и инструкции |
| `5. unsorted/` | Несортированные материалы |
| `6. backlog/` | Отложенные задачи |

### Ключевые документы

<!--
Список важных документов с кратким описанием.
Добавляйте по мере создания.
-->

| Документ | Описание |
|----------|----------|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Архитектура системы, технологии, схемы |
| [HANDOFF.md](HANDOFF.md) | Этот документ — точка входа |
| [CHANGELOG.md](CHANGELOG.md) | Журнал всех изменений |
| [README.md](../README.md) | Обзор проекта, quick start |

---

## Сделано

| Спека | Результат |
|-------|-----------|
| [S01: Документирование архитектуры](2.%20specifications/S01_architecture_documentation_done.md) | [ARCHITECTURE.md](ARCHITECTURE.md) создан — 10 секций, 9 задач выполнено → [Done/](3.%20tasks/Done/S01_architecture_done/) |
| [S02: README-документация модулей](2.%20specifications/S02_readme_documentation_done.md) | 9 README-файлов создано, ARCHITECTURE.md обновлён ссылками, 12 задач выполнено (вкл. T043 sync) → [Done/](3.%20tasks/Done/S02_readme_documentation_done/) |
| [S03: Demo Ready](2.%20specifications/S03_demo_ready.md) | 14 задач выполнено (T021-T045), остальные в backlog → [Done/](3.%20tasks/Done/S03_demo_ready_done/) |
| [S04: Zoom DevApp v2 — Phase 1](2.%20specifications/S04_zoom_devapp_v2.md) | Core (T054-T056) done, T060 Debug archived → [Done/](3.%20tasks/Done/S04_zoom_devapp_v2_done/) |
| [S08: LiveKit Calls](2.%20specifications/S08_livekit_calls.md) | MVP complete + T093: T080-T084, T093 done, видеозвонки + admin re-join + presence → [Done/](3.%20tasks/Done/S08_livekit_calls_done/) |
| [S09: LiveKit AI Agent](2.%20specifications/S09_livekit_ai_agent.md) | T085, T086 superseded; T094, T096, T087, T089, T091, T088 done → [Done/](3.%20tasks/Done/S09_livekit_ai_agent_done/) |
| [S10: ICP Scanner](2.%20specifications/S10_icp_scanner_done.md) | 6 задач (T098-T103) done: ICP profiles CRUD, devapp card, icp-scan EF, results UI, Bizzy capability, parse-icp-file → [Done/](3.%20tasks/Done/S10_icp_scanner_done/) |

---

## Текущая работа

> **S05 suspended:** Zoom V2 Stabilization приостановлена в пользу LiveKit.

### 🟡 S09: LiveKit AI Agent — Testing

> **Архитектура:** Серверный Python agent на EC2, не браузерный.
> **Подробности:** [2026-01-31_livekit_agent_migration.md](5.%20unsorted/2026-01-31_livekit_agent_migration.md)

#### Phase 1: Infrastructure + Delegation ✅ Complete

| Задача | Описание | Приоритет | Статус |
|--------|----------|-----------|--------|
| ~~[T094](3.%20tasks/Done/S09_livekit_ai_agent_done/T094_s09_agent_infrastructure_done.md)~~ | Agent Infrastructure: Python agent + dispatch + hook | P0 | `done` |
| ~~[T096](3.%20tasks/S09_livekit_ai_agent/T096_s09_bizzy_delegation.md)~~ | Bizzy Delegation Protocol: capabilities + function tools | P1 | `done` |
| ~~[T086](3.%20tasks/Done/S09_livekit_ai_agent_superseded/T086_s09_tools_web_superseded.md)~~ | Tools: Web — **superseded by T096** | P1 | `superseded` |

#### Phase 2: Core Tools (после T096)

| Задача | Описание | Приоритет | Статус |
|--------|----------|-----------|--------|
| ~~[T087](3.%20tasks/Done/S09_livekit_ai_agent_done/T087_s09_tools_chat_done.md)~~ | Tools: Chat (get_chat_history) | P1 | `done` |
| ~~[T089](3.%20tasks/Done/S09_livekit_ai_agent_done/T089_s09_tools_utility_done.md)~~ | Tools: Utility (create_reminder, end_call) | P1 | `done` |

#### Phase 3: UI (после T094) ✅ Complete

| Задача | Описание | Приоритет | Статус |
|--------|----------|-----------|--------|
| ~~[T091](3.%20tasks/Done/S09_livekit_ai_agent_done/T091_s09_ai_ui_done.md)~~ | AI UI: LiveKitAIControls, Add AI button, статусы | P1 | `done` |

#### Phase 4: Extended (после Phase 2-3)

| Задача | Описание | Приоритет | Статус |
|--------|----------|-----------|--------|
| ~~[T088](3.%20tasks/Done/S09_livekit_ai_agent_done/T088_s09_tools_user_done.md)~~ | Tools: User (get_user_info) | P2 | `done` |
| [T090](3.%20tasks/S09_livekit_ai_agent/T090_s09_tools_advanced.md) | Tools: Advanced (learn_phrase) | P3 | `draft` |
| [T092](6.%20backlog/T092_s09_simli_avatar.md) | Simli Avatar (требует пересмотра архитектуры) | P3 | `backlog` |

> **Порядок:** T094 ✅ → T096 ✅ → T087 ✅ → T089 ✅ → T091 ✅ → T088 ✅ → T090.

#### 🟡 Текущее тестирование (2026-02-03)

**Тест-гайд:** [S09_livekit_ai_agent_test_guide.md](5.%20unsorted/S09_livekit_ai_agent_test_guide.md)

**Статус:** 6/10 пофикшены, 3 требуют ретеста, 1 частично

| Баг | Описание | Severity | Статус |
|-----|----------|----------|--------|
| ~~BUG-001~~ | ~~Кнопка Add AI не появляется~~ | ~~Medium~~ | ✅ FIXED |
| ~~BUG-002~~ | ~~Toast не исчезает~~ | ~~Medium~~ | ✅ FIXED |
| ~~BUG-003~~ | ~~Call summary автоотправка~~ | ~~Medium~~ | ✅ FIXED |
| BUG-004 | Chat history не работает | High | 🔄 NEEDS RETEST |
| BUG-005 | Create reminder не работает | High | 🔄 NEEDS RETEST |
| ~~BUG-006~~ | ~~End call не выходит~~ | ~~Medium~~ | ✅ FIXED |
| BUG-007 | AI не различает говорящих | Medium | 🔄 NEEDS RETEST |
| ~~BUG-008~~ | ~~Disconnect кнопка~~ | ~~High~~ | ✅ FIXED |
| BUG-009 | Turn detection нестабильно | Medium | ⚠️ MOSTLY WORKS |
| BUG-010 | Аватарка агента | Medium | ⚠️ PARTIAL (имя ок, аватар нет) |
| **BUG-011** | **Screen share не работает (регрессия)** | **High** | 🔴 REGRESSION |

**Приоритет на ретест:**
1. **BUG-004** (Chat history) — фикс задеплоен, нужно проверить
2. **BUG-005** (Create reminder) — фикс задеплоен, нужно проверить
3. **BUG-007** (Speaker detection) — требует исследования

---

### ✅ S08: LiveKit Calls — DONE

MVP complete + T093 + T095: видеозвонки, admin re-join, presence, screen share, шапка в звонке → [Done/S08_livekit_calls_done/](3.%20tasks/Done/S08_livekit_calls_done/)

---

### Backlog (S03 + S09 + misc)

| Задача | Описание | Статус |
|--------|----------|--------|
| [T092](6.%20backlog/T092_s09_simli_avatar.md) | S09: Simli Avatar (требует пересмотра после server migration) | `backlog` |
| [T053](6.%20backlog/T053_s03_zoom_ui_feedback_denis.md) | Zoom UI: кнопки на мобильном [Z09] | `backlog` |
| [T037](6.%20backlog/T037_s03_cloudflare_stability.md) | Cloudflare Calls (reconnect, heartbeat) [CF01] | `backlog` |
| [T038](6.%20backlog/T038_s03_cloudflare_ai.md) | AI интеграция в Cloudflare Calls [CF02] | `backlog` |
| [T028](6.%20backlog/T028_s03_zoom_ai.md) | AI на Zoom [Z03] | `backlog` |
| [T025](6.%20backlog/T025_s03_chat_performance.md) | Чаты (Рахим, low priority) [M01] | `backlog` |
| [T048](6.%20backlog/T048_s03_zoom_stale_meetings_cleanup.md) | Zoom: залипшие митинги [ZOOM02] | `backlog` |
| [T049](6.%20backlog/T049_edge_function_retry.md) | Retry + Realtime fallback [EF01] | `backlog` |
| TBD | Удалить boot diagnostics [CLEANUP01] | `backlog` |

---

## Запуск

### Prerequisites

- **Docker Desktop** — [Download](https://www.docker.com/products/docker-desktop/)
- **Node.js 18+** — [Download](https://nodejs.org/)
- **Supabase CLI** — `brew install supabase/tap/supabase`

### Quick Start

```bash
# 1. Install dependencies
npm install

# 2. Start local Supabase (Docker must be running)
supabase start

# 3. Configure environment
cp .env.example .env.local
# Edit .env.local with values from `supabase start` output

# 4. Start the app
npm run dev
```

**Доступ после запуска:**
- Frontend: http://localhost:8080
- Supabase API: http://localhost:54321
- Supabase Studio: http://localhost:54323
- Inbucket (email): http://localhost:54324

**Подробнее:** [Local Development Guide](4.%20guides/local_development.md)

---

## Credentials & Secrets

<!--
НЕ храните секреты в этом файле!
Укажите, где их взять и как настроить.
-->

| Сервис | Где взять | Куда положить |
|--------|-----------|---------------|
| [Database] | [AWS Secrets Manager / Vault / спросить у X] | `.env` → `DATABASE_URL` |
| [API Keys] | [Описание] | [Описание] |

---

## Правила для AI-агента

<!--
Инструкции для Claude/GPT при работе с проектом.
Адаптируйте под свои процессы.
-->

### Выбор следующей задачи

1. Проверить секцию "Текущая работа" в этом документе
2. Приоритеты сверху вниз
3. Пропускать задачи со статусом `done` и зачёркнутые (~~задачи~~)
4. Выбрать первую задачу со статусом `draft` или `in_progress`
5. Если задач нет — сообщить, что HANDOFF нужно обновить

### Завершение задачи

1. Выполнить все критерии приёмки из задачи
2. Обновить статус в этом документе (draft → done)
3. Добавить запись в [CHANGELOG.md](CHANGELOG.md)
4. При изменении архитектуры — обновить [ARCHITECTURE.md](ARCHITECTURE.md)

### Работа с кодом

- [Какие папки рабочие, какие read-only]
- [Стиль кода, линтеры, форматтеры]
- [Процесс коммитов и PR]

### Логирование

> **КРИТИЧЕСКИ ВАЖНО:** CloudWatch показывает только WARN и выше!

При добавлении диагностических логов **ВСЕГДА использовать `prodLogWarn`**, а не `prodLog('INFO', ...)`.

```typescript
// ❌ НЕ ДЕЛАТЬ — не появится в CloudWatch
prodLog('INFO', 'Component', 'Something happened', { data });

// ✅ ДЕЛАТЬ — появится в CloudWatch
prodLogWarn('Component', 'Something happened', { data });
```

Функции логирования:
- `prodLog('INFO', ...)` — **НЕ появляется** в CloudWatch (только локально)
- `prodLogWarn(...)` — появляется в CloudWatch как WARN
- `prodLogError(...)` — появляется в CloudWatch как ERROR

### Git-коммиты

> **КРИТИЧЕСКИ ВАЖНО:** Соблюдать строго!

1. **НЕ коммитить изменения только в документации** — если изменились только `.md` файлы, НЕ делать коммит
2. **Коммитить ТОЛЬКО по явной просьбе пользователя** — никаких автономных коммитов
3. **Коммитить когда есть изменения в коде** — `.ts`, `.tsx`, `.css`, `.json` (не документация)

---

## Контакты

<!--
Кто отвечает за что. Кому писать с вопросами.
-->

| Роль | Контакт | Зона ответственности |
|------|---------|---------------------|
| [Founder] | [@username / email] | [Бизнес-требования, приоритеты] |
| [Tech Lead] | [@username] | [Архитектура, code review] |

---

## Контекст проекта

<!--
Краткое описание для тех, кто видит проект впервые.
-->

**[Название]** — [Одно предложение о том, что делает продукт]

**Tech Stack:**
- Frontend: [React / Vue / etc.]
- Backend: [Node.js / Python / etc.]
- Database: [PostgreSQL / MongoDB / etc.]
- Infrastructure: [AWS / GCP / etc.]

**Ссылки:**
- Production: [URL]
- Staging: [URL]
- Design: [Figma URL]
- Repo: [GitHub URL]

---

_Последнее обновление: 2026-02-04 (T103 done — ICP from file, S10 complete)_
