# Ревью спецификаций CLB-S01, S02, S03

**Дата:** 2026-02-24
**Ревьюер:** Claude (Opus 4.6)
**Статус:** ~~Требует решений перед декомпозицией~~ → **Решения приняты, спеки обновлены до v3.0** (см. ревью v3 ниже)

---

## Источники ревью

| Источник | Путь / ссылка |
|----------|---------------|
| CLB-S01 | `docs/2. specifications/CLB-S01_video_room_by_link.md` |
| CLB-S02 | `docs/2. specifications/CLB-S02_telegram_bot.md` |
| CLB-S03 | `docs/2. specifications/CLB-S03_ai_agent.md` |
| Архитектура | `docs/CLB-architecture.md` |
| SDK Reference | `docs/5. unsorted/sdk_reference.md` |
| Specifications Guide | Из проекта Vibecoding_Gleb: `docs/4. guides/specifications_guide.md` |
| Task Decomposition Guide | `docs/4. guides/task_decomposition_guide.md` |
| Reference-код Bizdevim | `reference/livekit-frontend/` (17 файлов, ~1500 строк) |
| Merge Plan Bizdevim | `/Users/is/remix-of-bizdevim/docs/5. unsorted/livekit_merge_plan.md` |
| LiveKit Components React | https://docs.livekit.io/reference/components/react/ |
| LiveKit JS SDK | https://docs.livekit.io/references/client-sdks/ |
| LiveKit Agents Python | https://docs.livekit.io/agents/ |
| LiveKit Adaptive Streaming | https://docs.livekit.io/transport/media/subscribe/ |

---

## Общая оценка

Спеки написаны грамотно, структура читаемая, scope чёткий. Видно, что автор знакомился с SDK и reference-кодом. Но при въедливом ревью обнаруживается ряд проблем — от противоречий между документами до архитектурных дыр, которые всплывут при реализации.

**Вердикт: взлетит, но требует правок перед декомпозицией.**

---

## CLB-S01: Видеокомната по ссылке

### Что хорошо

- Чёткий scope с явными границами ("не входит")
- API endpoints расписаны с request/response
- LivekitService код корректен по SDK reference (`docs/5. unsorted/sdk_reference.md`)
- Состояния UI перечислены (join, connecting, connected, error, ended)

### Критическая проблема: фронтенд занижен в 3-5 раз

#### Что LiveKit даёт из коробки на сервере (работает со ЛЮБЫМ фреймворком)

- **Simulcast** — 3 слоя качества (LOW/MEDIUM/HIGH), автопереключение
- **Adaptive stream** — подстраивает качество под размер `<video>` элемента
- **Dynacast** — пауза видеослоёв, на которые никто не подписан
- **Reconnection** — ICE restart + full reconnect с exponential backoff
- **SFU routing** — мультиучастник без peer-to-peer

Источник: https://docs.livekit.io/transport/media/subscribe/

Это всё работает независимо от фреймворка. Со Stimulus тоже. Тут проблем нет.

#### Что LiveKit даёт через `@livekit/components-react` (только React)

| Компонент | Что делает | Есть в спеке S01? |
|-----------|-----------|-------------------|
| `<LiveKitRoom>` | Подключение, реконнект, error handling, onDisconnected | Нет — руками |
| `<GridLayout>` | Адаптивная видеосетка (1/2/3/4+ участников — разные layouts) | Нет — руками |
| `<FocusLayout>` | Screen share / pinned speaker layout | Нет |
| `<RoomAudioRenderer>` | Рендер аудио всех участников | Нет — руками |
| `useTrackToggle` | Mic/camera toggle с правильным state management | Нет — руками |
| `useDisconnectButton` | Leave с корректным cleanup | Нет — руками |
| `useConnectionState` | Состояние подключения (connecting/reconnecting/connected) | Нет — руками |
| `@livekit/components-styles` | Полная CSS-тема (тёмная, адаптивная) | Нет — руками |
| Media permissions prompt | Запрос прав на камеру/микрофон | Нет — вообще не упомянут |

Источник: https://docs.livekit.io/reference/components/react/

**Ванильного JS-аналога этих компонентов не существует.** LiveKit осознанно не делает Web Components — только React.

#### Что показывает reference-код

Reference из Bizdevim (`reference/livekit-frontend/`) — **17 файлов, ~1500 строк**, и это **С использованием** `@livekit/components-react`:

| Файл | Строк | Что делает |
|------|-------|-----------|
| `components/LiveKitFullScreen.tsx` | 444 | Lifecycle подключения, media permissions, reconnection overlay, адаптивные view modes (mobile/tablet/desktop), error states |
| `components/LiveKitControls.tsx` | 312 | Mic, camera, screen share, leave, AI agent dispatch с состояниями |
| `components/CustomVideoLayout.tsx` | 127 | Переключение Grid ↔ Focus при screen share, auto-pin |
| `pages/JoinCallPage.tsx` | 154 | Auth/guest routing, token fetch, error handling |
| `styles/livekit.css` | 122 | Mobile responsive, iOS safe areas, landscape mode |
| `components/GuestJoinForm.tsx` | 62 | Guest name input |
| `components/ConnectionError.tsx` | ~80 | Типизированные error states (connection_failed, room_ended, disconnected, reconnecting) |
| `components/PermissionDenied.tsx` | ~60 | UI для отказа в правах на камеру/микрофон |
| `hooks/useMediaPermissions.ts` | ~80 | Проверка и запрос camera/microphone permissions |
| `hooks/useLiveKitAgentAI.ts` | ~150 | AI agent dispatch/disconnect через server |

Всё это реализовано **поверх** готовых React-компонентов LiveKit.

#### Что предлагает спека CLB-S01

3 файла:
- `room_manager.js` — обёртка над `livekit-client`
- `video_room_controller.js` — Stimulus controller
- `guest_join_controller.js` — Stimulus controller

Не упомянуты критические вещи:
- **Media permissions** — без запроса прав на камеру/микрофон видео не включится
- **Адаптивная сетка** — 1 участник = fullscreen, 2 = side-by-side, 3 = 2+1, 4+ = grid. Это нетривиальный CSS/JS
- **Audio rendering** — аудио-треки других участников нужно `track.attach()` к DOM-элементам, иначе их не будет слышно
- **Reconnection UI** — overlay "Reconnecting..." при потере сети
- **Landscape mode** — reference-код имеет отдельные CSS-правила для landscape на мобильных

#### Архитектурное решение: Stimulus vs React

| Вариант | Трудоёмкость | Результат |
|---------|-------------|-----------|
| **A. React-остров для видеокомнаты** | Средняя | Rails views + вставка React-компонента только для room page. `react-rails` или standalone mount в `<div id="react-root">`. Получаем GridLayout, Controls, Permissions из коробки |
| **B. Stimulus + livekit-client (как в спеке)** | Высокая | Всё руками. Grid layout, permissions, reconnection, audio rendering. ~1500+ строк вместо ~300 |
| **C. LiveKit Meet (open source)** | Низкая | Отдельный деплой LiveKit Meet, iframe или отдельная страница. Минимум кастома, но теряете контроль |

Reference Bizdevim — вариант A (React внутри SPA). Работает, проверен на проде.

**Требуется решение перед декомпозицией.**

---

### Другие проблемы S01

#### P1. Противоречие: `telegram_id` nullable vs not null

- S01: `telegram_id: nullable` (пока нет TG-бота)
- `CLB-architecture.md`: `telegram_id: bigint (unique, not null)`
- S02: делает `telegram_id NOT NULL`

Если в S01 создать таблицу с nullable, в S02 придётся ALTER COLUMN — а если появились users без telegram_id, миграция упадёт.

**Вопрос:** Зачем таблица `users` в S01? В S01 нет аутентификации, гости вводят имя — User-записи не создаются. `users` нужна только в S02 при /start. Предложение: вынести `users` в S02.

#### P2. `host_id` — сломанная концепция хоста

`rooms.host_id` ссылается на `users`, но в S01 нет механизма создания user-записей. Комната создаётся через web-форму без логина. Кто host? Как `DELETE /rooms/:room_name` проверяет, что вызывающий — хост?

#### P3. Нет авторизации на DELETE

Любой, кто знает `room_name`, может удалить комнату.

#### P4. POST /rooms без rate limiting

Публичная HTML-форма для создания комнат. Бот может наспамить тысячи комнат на LiveKit-сервере. SDK reference (`docs/5. unsorted/sdk_reference.md`, секция "Rate limiting") упоминает 10 req/min/IP из reference-кода, но спека игнорирует.

#### P5. `join_token` — призрак из архитектуры

`CLB-architecture.md` содержит поле `rooms.join_token: string (unique)`. Ни одна из трёх спек его не использует. Мёртвое поле — убрать из архитектуры или описать использование.

---

## CLB-S02: Telegram-бот

### Что хорошо

- Все команды расписаны с примерами ответов
- Webhook-безопасность через `secret_token` — корректно по Telegram Bot API
- Разделение на `TelegramBotService` / `TelegramCommandHandler` — чистая архитектура
- `SendReminderJob` с логикой "за 10 минут" — конкретно
- Код `TelegramBotService` корректен по SDK reference (`docs/5. unsorted/sdk_reference.md`, секция 3)

### Проблемы

#### P6. `/schedule` — парсинг невозможен

Формат: `/schedule Team standup 2026-02-25 10:00`

Как отличить topic от datetime? "Team standup" — два слова, потом дата. А если topic = "2026 Planning Session"? Парсер увидит "2026" и решит, что это начало даты.

**Варианты решения:**
- Дата первой: `/schedule 2026-02-25 10:00 Team standup`
- Кавычки: `/schedule "Team standup" 2026-02-25 10:00`
- Пошаговый диалог: `/schedule` → бот спрашивает topic → спрашивает дату

**Требуется решение.**

#### P7. Таймзоны полностью отсутствуют

`/schedule 2026-02-25 10:00` — какой часовой пояс? UTC? Серверный? Telegram API **не** передаёт таймзону пользователя.

**Варианты:**
- Спрашивать при `/start` (`/timezone MSK`)
- Дефолт UTC с предупреждением
- Хранить `timezone` в `users` таблице

Без решения этого вопроса `/schedule` **неработоспособна**.

#### P8. SendReminderJob — race condition

Job бежит каждую минуту через sidekiq-cron. Два Sidekiq-воркера могут одновременно:
1. Прочитать `reminder_sent = false`
2. Оба отправить напоминание

**Решение:** `UPDATE scheduled_calls SET reminder_sent = true WHERE id = ? AND reminder_sent = false` (optimistic locking) или `with_advisory_lock`.

#### P9. `scheduled_calls.started` — когда устанавливается?

Поле `started: boolean` описано, `SendReminderJob` проверяет `started = false`, но нигде в спеке не написано, когда оно становится `true`. При отправке напоминания? При первом join? Undefined behaviour.

#### P10. `/call` — хост-токен генерируется, но теряется

Спека: "Сгенерировать host-токен (roomAdmin: true)".

Но этот токен **нигде не отправляется пользователю**. Пользователь получает ссылку `https://callsbot.com/rooms/{room_name}`, открывает в браузере, вводит имя — и получает обычный guest-токен через `POST /api/rooms/:room_name/token`.

Хостовые привилегии (`roomAdmin`) пропадают.

**Вопрос:** Как хост получает admin-привилегии в комнате? Варианты:
- Ссылка с host_token в query param: `/rooms/{name}?host_token=xyz`
- Отдельный endpoint для хоста: `POST /api/rooms/:room_name/host_token` (с проверкой telegram_id)
- Хранить host_token в БД и проверять при запросе

#### P11. `callback_query` упомянут, но не определён

Webhook controller обрабатывает `callback_query`, но все inline-кнопки в спеке — URL-кнопки (`url: "https://..."` — см. `TelegramBotService.join_button`). URL-кнопки **не** генерируют `callback_query` (это поведение Telegram Bot API). Код обработки callback_query — мёртвый.

#### P12. Нет лимита на активные комнаты

Пользователь может бесконечно делать `/call`, создавая десятки комнат. Каждая живёт 5 минут (`empty_timeout: 300`). Нет защиты от абьюза.

---

## CLB-S03: AI-агент в звонке

### Что хорошо

- Чёткое разделение Python agent / Rails API
- `X-Internal-Secret` для внутренней авторизации
- Disclaimer про нестабильный API `livekit-agents` ("уточнить перед реализацией") — честно и правильно
- Структура `agent.py` в целом соответствует документации LiveKit Agents (https://docs.livekit.io/agents/)

### Проблемы

#### P13. `openai.ChatCompletion.acreate` — устаревший API

Код `generate_summary`:
```python
response = await openai.ChatCompletion.acreate(
    model="gpt-4o",
    messages=[...]
)
```

Этого метода нет в Python SDK `openai >= 1.0` (релиз: ноябрь 2023). Правильно:
```python
client = openai.AsyncOpenAI()
response = await client.chat.completions.create(
    model="gpt-4o",
    messages=[...]
)
```

Источник: https://github.com/openai/openai-python/blob/main/MIGRATION.md

#### P14. Механизм получения истории разговора — не описан

Спека показывает `# conversation history from session` как комментарий. Но **как** достать историю из `AgentSession`?

SDK reference (`docs/5. unsorted/sdk_reference.md`, секция 4) описывает два механизма:
- `@ctx.on("shutdown")` — **не предоставляет историю** (спека использует этот)
- `@ctx.on_session_close()` с `report.conversation_history` — **предоставляет историю**

Спека использует первый, а нужен второй:
```python
@session.on("close")
async def on_session_end(report):
    conversation = report.conversation_history
    summary = await generate_summary(conversation)
    await post_summary(ctx.room.name, summary)
```

#### P15. Агент подключается ко ВСЕМ комнатам

Auto-register mode = агент join'ится в каждый звонок. Пользователь создал приватный 1-на-1 — и туда прилетает AI.

Reference-код Bizdevim использует **ручной dispatch** (кнопка "Add AI" → `dispatch-agent` edge function → агент подключается). Это видно в:
- `reference/livekit-frontend/components/LiveKitControls.tsx` — кнопка AI toggle (строки 153-165)
- `reference/livekit-frontend/hooks/useLiveKitAgentAI.ts` — dispatch через server API
- `reference/livekit-edge-functions/dispatch-agent/index.ts` — серверный dispatch

**Вопрос:** auto-register vs manual dispatch? Для MVP auto-register проще, но раздражает пользователей.

#### P16. Мульти-участники — агент слышит только первого

SDK reference: "По умолчанию агент привязывается к первому подключившемуся участнику".

В групповом звонке из 5 человек агент слышит **только одного**. Нужна конфигурация `room_io`:
```python
# Подписка на всех участников
session.start(ctx.room, participant=None)  # или аналог
```

Источник: https://docs.livekit.io/agents/logic/sessions/

#### P17. Нет retry для POST /api/summaries

Если Rails лежит когда агент заканчивает — саммари теряется навсегда. Нет retry, нет локального сохранения.

**Минимальное решение:** `httpx` retry с exponential backoff:
```python
transport = httpx.AsyncHTTPTransport(retries=3)
async with httpx.AsyncClient(transport=transport) as client:
    await client.post(...)
```

#### P18. Стоимость OpenAI Realtime API не упомянута

OpenAI Realtime API: ~$0.06/мин аудио.
- 30-минутный звонок ≈ $1.80
- Плюс GPT-4o на саммари ≈ $0.10
- 10 звонков/день ≈ $20/день ≈ $600/мес

Это нигде не упомянуто. Должно быть в секции "Риски и ограничения".

#### P19. 60-секундный cleanup timeout

SDK reference: shutdown callback имеет 60 секунд на завершение. Если GPT-4o генерирует саммари из длинного разговора — может не уложиться. Нужен timeout-aware подход.

---

## Кросс-спековые проблемы

### K1. Модель users — противоречия

| Документ | telegram_id | Когда создаётся user |
|----------|-------------|---------------------|
| S01 | nullable | При создании комнаты (но нет auth!) |
| S02 | NOT NULL | При /start в Telegram |
| Архитектура | NOT NULL | Не определено |

**Предложение:** Убрать `users` и `host_id` из S01. Комнаты в S01 — полностью анонимные. `users` создаётся только в S02 при `/start`.

### K2. Концепция "хост" не работает сквозно

| Спека | Кто хост | Как проверяется |
|-------|---------|----------------|
| S01 | Кто создал через web-форму | Никак — нет сессии |
| S02 | Кто сделал /call | По telegram_id в User |
| S03 | Room.host → User | Через host_id в rooms |

В S01 host_id записывается в Room, но без auth невозможно привязать хоста. В S02 host_id привязывается к telegram user — но при открытии ссылки в браузере связь теряется (см. P10).

### K3. `join_token` в архитектуре — нигде не используется

`CLB-architecture.md` → `rooms.join_token: string (unique)` — ни одна спека не упоминает это поле. Удалить из архитектуры или определить использование.

### K4. Цепочка зависимостей

```
S01 (Rails + LiveKit + UI) → S02 (TG Bot) → S03 (AI Agent)
```

S01 без S02 = нет пользователей, нет хоста, DELETE не защищён. De facto S01 — это demo-режим с анонимными комнатами. Это нормально для MVP, но надо явно это зафиксировать в спеке.

### K5. Нет спеки на deploy

HANDOFF упоминает "Deploy на VPS (P1)", но нет ни спеки, ни задачи. LiveKit self-hosted — отдельная работа:
- Установка LiveKit server
- TURN/STUN конфигурация (порты 7880, 7881-7892, 3478)
- Caddy reverse proxy (HTTP + WebSocket)
- DNS: `calls.callsbot.com`
- systemd юниты для LiveKit, Rails, Sidekiq, Python agent
- SSL через Caddy auto HTTPS

Reference: в Bizdevim это уже настроено на EC2 (`/Users/is/remix-of-bizdevim/docs/5. unsorted/livekit_merge_plan.md`, секция "External Infrastructure").

### K6. Нет observability

Specifications Guide требует: "Observability: логируем всё важное". Ни одна спека не упоминает логирование, метрики, error tracking.

Reference-код Bizdevim интенсивно использует `prodLogWarn` / `prodLogError` для каждого события LiveKit (см. `reference/livekit-frontend/components/LiveKitFullScreen.tsx`, строки 93-98, 128-142).

### K7. Домен — неконсистентен

- Архитектура: `calls.cb.com → :7880 (ws)`
- Остальные доки: `calls.callsbot.com`
- ENV: `LIVEKIT_WS_URL=wss://calls.callsbot.com`

---

## Соответствие specifications_guide

| Секция (по гайду) | S01 | S02 | S03 |
|--------------------|-----|-----|-----|
| Заголовок (ID, статус, версия, дата) | OK | OK | OK |
| Цель (1-2 абзаца) | OK | OK | OK |
| Scope (входит/не входит) | OK | OK | OK |
| Архитектура и структура | OK | OK | OK |
| Модели данных / БД | OK | OK | OK |
| API Endpoints | OK | OK | OK |
| Авторизация и безопасность | Слабо (P2-P4) | OK | OK |
| **Логика и алгоритмы** | **Нет** | Частично | **Нет** |
| Acceptance Criteria | OK | OK | OK |
| **Тест-план** | **Нет** | **Нет** | **Нет** |
| **Зависимости и порядок** | Частично | Частично | Частично |
| **Риски и ограничения** | **Нет** | **Нет** | **Нет** |

Ни одна спека не содержит **тест-план** и **риски и ограничения**. Это обязательные секции по гайду.

---

## Решения, которые нужно принять перед декомпозицией

### Решение 1: Stimulus vs React для видеокомнаты

| Вариант | Плюсы | Минусы |
|---------|-------|--------|
| **A. React-остров** | GridLayout, Controls, Permissions из коробки. ~300 строк кастома | Два фреймворка. Нужен `react-rails` или standalone mount |
| **B. Stimulus + livekit-client** | Чистый Rails-стек. Нет зависимости от React | ~1500+ строк руками. Grid, permissions, reconnection, audio — всё ручное |
| **C. LiveKit Meet (iframe)** | Минимум работы. Готовый UI | Потеря контроля. Отдельный деплой. Сложно кастомизировать |

Reference Bizdevim = вариант A. Работает на проде.

### Решение 2: Модель users — в S01 или в S02?

| Вариант | Плюсы | Минусы |
|---------|-------|--------|
| **Users в S01** | host_id работает сразу | Нет auth → host_id бессмысленен. telegram_id nullable → миграция в S02 |
| **Users в S02** (рекомендуется) | Чистая модель: user = telegram user. Нет nullable полей | S01 — полностью анонимный. Нет хоста. Нет DELETE protection |

### Решение 3: Формат /schedule

| Вариант | Плюсы | Минусы |
|---------|-------|--------|
| **Дата первой** (`/schedule 2026-02-25 10:00 topic...`) | Однозначный парсинг | Менее интуитивно |
| **Пошаговый диалог** (`/schedule` → бот спрашивает) | Интуитивно. Валидация на каждом шаге | Больше кода. Нужен state machine |
| **Кавычки** (`/schedule "topic" date time`) | Гибко | Пользователи забудут кавычки |

### Решение 4: Таймзоны

| Вариант | Плюсы | Минусы |
|---------|-------|--------|
| **Спрашивать при /start** | Точно | Дополнительный шаг для пользователя |
| **UTC с предупреждением** | Просто | Неудобно: "10:00 UTC" непривычно |
| **Команда /timezone** | Гибко | Пользователь может забыть настроить |

### Решение 5: AI agent — auto-register vs manual dispatch

| Вариант | Плюсы | Минусы |
|---------|-------|--------|
| **Auto-register (как в спеке)** | Просто. Агент всегда в комнате | Навязчиво. Прилетает в приватные звонки |
| **Manual dispatch (как в Bizdevim)** | Opt-in. Хост решает | Нужен dispatch endpoint. Нужна кнопка в UI |
| **Флаг при создании** (`/call --ai`) | Компромисс | Усложняет /call |

---

## Приоритет исправлений

| # | Проблема | Критичность | Влияние |
|---|---------|-------------|---------|
| 1 | Решение Stimulus vs React | **Блокер** | Определяет объём S01 в 3-5 раз |
| 2 | Users в S01 vs S02 | **Высокая** | Влияет на миграции и host-логику |
| 3 | `/schedule` парсинг | **Высокая** | /schedule не реализуема без решения |
| 4 | Таймзоны | **Высокая** | /schedule не работоспособна без решения |
| 5 | Host token flow | **Средняя** | Хост не получает admin-привилегий |
| 6 | Код agent.py (P13, P14) | **Средняя** | Устаревший API, неправильный механизм |
| 7 | Race condition в SendReminderJob | **Средняя** | Дубликаты напоминаний |
| 8 | Rate limiting | **Средняя** | Абьюз создания комнат |
| 9 | Media permissions | **Средняя** | Камера не включится без запроса |
| 10 | Тест-план, риски | **Низкая** | Формальное несоответствие гайду |

---

_Ревью v2 проведено 2026-02-24. ~~После принятия решений по пунктам 1-5 — обновить спеки и провести повторное ревью перед декомпозицией.~~_

---

## Ревью v3 (2026-02-24, после обновления спек)

**Ревьюер:** Claude (Opus 4.6)
**Статус:** Спеки обновлены до v3.0. Все критические решения приняты.

### Решения, принятые в v3

| # | Решение v2 | Что сделано в v3 |
|---|-----------|-----------------|
| 1 | Stimulus vs React | **React-остров** (было принято в v2, подтверждено) |
| 2 | Users в S01 vs S02 | **Users в S02** (было принято в v2, подтверждено) |
| 3 | Формат /schedule | **NLP через GPT-4o-mini** (свободный текст, было принято в v2) |
| 4 | Таймзоны | **Хардкод Moscow** (Europe/Moscow, было принято в v2) |
| 5 | AI agent: auto-register vs manual dispatch | **Auto-register, но только комнаты с host_id** (новое в v3) |

### Новые решения v3

| # | Проблема | Решение |
|---|---------|---------|
| 6 | Scheduled room умирает до начала (empty_timeout 300 < 10 мин) | Room создаётся сразу при подтверждении /schedule. empty_timeout=1800 |
| 7 | Email invite с placeholder URL | Room создаётся сразу → .ics содержит реальную ссылку |
| 8 | AI agent: стоимость при speaking OFF | **Двухрежимный pipeline:** Whisper STT (дёшево) при speaking OFF, Realtime только при speaking ON. 3-4x экономия |
| 9 | AI toggle: кто управляет | **Только хост** (roomAdmin). Explicit enable/disable вместо toggle |
| 10 | AI agent в анонимных комнатах | Агент проверяет host через API. Без хоста — не подключается |
| 11 | Дубликаты саммари при retry | Unique constraint на room_id в call_summaries. find_or_create_by |
| 12 | Redis.current deprecated | ConnectionPool::Wrapper для Redis |
| 13 | Webhook idempotency | Дедупликация по update_id в Redis |
| 14 | LiveKit ↔ DB lifecycle desync | RoomCleanupJob каждые 5 мин |
| 15 | CSRF на API endpoints | protect_from_forgery with: :null_session |
| 16 | State machine diagram ≠ code | Диаграмма исправлена (убрано лишнее состояние connecting) |
| 17 | PoC для AI pipeline | Обязательный PoC перед реализацией S03 |

### Что осталось открытым

| # | Вопрос | Статус |
|---|--------|--------|
| K5 | Deploy спека | По-прежнему нет. Отдельная работа |
| K6 | Observability | Упомянуто в рисках, но нет детальной спеки. Отдельная задача |
| PoC | Двухрежимный AI pipeline | Не проверен. Блокер для S03 |

### Соответствие specifications_guide (v3)

| Секция | S01 | S02 | S03 |
|--------|-----|-----|-----|
| Заголовок, цель, scope | OK | OK | OK |
| Архитектура и структура | OK | OK | OK |
| Модели данных / БД | OK | OK | OK |
| API Endpoints | OK | OK | OK |
| Авторизация и безопасность | OK | OK | OK |
| Acceptance Criteria | OK | OK | OK |
| Тест-план | OK | OK | OK |
| Риски и ограничения | OK | OK | OK |
| Зависимости и порядок | OK | OK | OK |
| Observability | Упомянуто | Упомянуто | Упомянуто |

**Вердикт v3: спеки готовы к декомпозиции. S01 и S02 — можно декомпозировать сразу. S03 — после PoC.**

---

## Ревью v3.3 (2026-02-24, четвёртое ревью)

**Ревьюер:** Claude (Opus 4.6)
**Статус:** Спеки обновлены до v3.3. Новые баги исправлены, scope упрощён.

### Что исправлено в v3.3

| # | Проблема | Что сделано |
|---|---------|------------|
| BUG-1 | `roomName` не передавался в VideoRoom | Добавлен prop в вызов из RoomApp |
| BUG-2 | Race condition в handleLeave (auto-end) | "End for Everyone" убран из S01. Только "Leave Room" (disconnect). Комнаты завершаются по empty_timeout + RoomCleanupJob |
| BUG-3 | NLP fallback предлагал формат, но парсер всё равно вызывал OpenAI | Fallback теперь: "try again in a minute" (не предлагает формат) |
| BUG-4 | Email invite перетирал /schedule flow | Email invites полностью убраны (только Google Calendar deeplink) |
| P-lang | Микс русского и английского в ответах бота | Все сообщения на English |
| P-health | /health в AC, но без описания в API | Добавлена спецификация GET /health endpoint |
| P-room-js | room.js не подключался на странице комнаты | Добавлен `javascript_include_tag "room"` в show.html.erb |
| P-esbuild | Некорректное обоснование IIFE (Safari <15) | Убрано упоминание Safari <15 |
| P-host-secret | host_secret утекал в Rails logs | Добавлен в `filter_parameters` |
| P-ensure | answer_callback_query не вызывался при exception | Добавлен ensure блок |
| P-date | Дата валидировалась после подтверждения | Валидация после NLP parse, до показа confirmation |
| P-pseudocode | agent.py содержал 40% TODO | Помечен как pseudocode, финальная версия после PoC |
| P-retry | check_room_info без retry | Добавлен retry (3 попытки) с exponential backoff |
| P-error | start_realtime без error handling | Добавлен try/except, error отправляется в UI |
| P-isHost | isHost не прокидывался через React chain | Описан полный data flow: URL ?hs= → token API → React state → props |
| Scope | Email .ics invites | Убраны (Resend, icalendar, ActionMailer, awaiting_emails state). Только Google Calendar deeplink |
| Scope | "End for Everyone" в S01 | Перенесён в S02 (только хост). S01 — все участники равны |

**Вердикт v3.3: спеки готовы к декомпозиции.**
