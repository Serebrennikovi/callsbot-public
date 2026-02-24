# Architecture: bizdevim

> Документ описывает архитектуру фронтенд-приложения bizdevim.
> **Статус:** final
> **Последнее обновление:** 2026-02-03 (LiveKit AI agent — практики по conversationId/GPT membership)

---

## Содержание

0. [Диаграмма системы](#диаграмма-системы)
1. [UI Kit](#ui-kit)
2. [Messaging](#messaging)
3. [Calls / WebRTC](#calls--webrtc)
4. [Devapps](#devapps)
5. [Social Features](#social-features)
6. [State Management](#state-management)
7. [Routing & Pages](#routing--pages)
8. [Utils & Integrations](#utils--integrations)
9. [Development Infrastructure](#development-infrastructure)
10. [Deployment (Lovable)](#deployment-lovable)
11. [Ключевые файлы](#ключевые-файлы)
12. [Tech Debt](#tech-debt--known-issues)
13. [Code Standards](#code-standards)

---

## Code Standards

> **КРИТИЧЕСКИ ВАЖНО:** Эти правила обязательны для всего кода.

### 🚫 Запрещено

| Что | Почему | Как правильно |
|-----|--------|---------------|
| **Захардкоженные строки UI** | Нарушает i18n, невозможно перевести | Использовать `t('key')` из `useLanguage()` |
| **Русский текст в коде** | Ломает UX для англоязычных пользователей | Все строки через `src/translations/` |
| **Смешение языков** | Непрофессионально, баги на проде | Один язык — английский в коде, переводы в translations |
| **Коммиты без кода** | Засоряет историю, шум в git log | Коммитить только при изменениях в коде (`.ts`, `.tsx`, etc.) |
| **Автономные коммиты** | Пользователь должен контролировать git | Коммитить ТОЛЬКО по явной просьбе пользователя |

### ✅ Локализация (i18n)

**Структура:**
```
src/translations/
├── en.ts  ← английский (базовый)
├── ru.ts  ← русский
├── de.ts, es.ts, fr.ts
└── index.ts
```

**Использование в компонентах:**
```typescript
import { useLanguage } from '@/contexts/LanguageContext';

const MyComponent = () => {
  const { t } = useLanguage();
  return <span>{t('connection_restoring')}</span>;
};
```

**Использование в хуках (без React context):**
```typescript
import { getTranslation } from '@/utils/i18n';

// Читает язык из localStorage
const text = getTranslation('connection_restoring');
```

**Добавление новых ключей:**
1. Добавить в `src/translations/en.ts` (обязательно)
2. Добавить в `src/translations/ru.ts` (обязательно)
3. Остальные языки (de, es, fr) — batch-перевод отдельной задачей
4. Использовать `t('new_key')` в коде

### ✅ Devapps: добавление нового типа

При добавлении нового `NativeDevappType` (например, `zoom_v2`):

**1. Обновить `src/types/devapp.ts`:**
```typescript
export type NativeDevappType =
  | 'zoom'
  | 'zoom_v2'  // ← добавить новый тип
  | ...
```

**2. Обновить `DEVAPP_META` в `src/components/devapp/DevappHeader.tsx`:**
```typescript
const DEVAPP_META: Record<NativeDevappType | 'external', DevappMeta> = {
  zoom_v2: { icon: Video, label: 'Zoom V2', color: 'text-blue-500' }, // ← ОБЯЗАТЕЛЬНО
  ...
};
```

> ⚠️ **Если забыть `DEVAPP_META`** — TypeScript не поймает ошибку, но UI сломается (иконка не отобразится).

**3. Добавить wiring в `src/components/devapp/Devapp.tsx`:**
```typescript
case 'zoom_v2':
  return <ZoomDevappCard {...commonProps} data={content.data as ZoomDevappData} />;
```

### ✅ Supabase: JSON в devapp_content

При вставке JSON-объекта в колонку `devapp_content` (JSONB):

```typescript
// ❌ НЕ РАБОТАЕТ — Supabase может неправильно сериализовать
devapp_content: { topic, joinUrl, meetingNumber }

// ✅ ПРАВИЛЬНО — явная сериализация
devapp_content: JSON.parse(JSON.stringify({ topic, joinUrl, meetingNumber }))
```

> Без `JSON.parse(JSON.stringify())` Supabase может сохранить `undefined` как строку или потерять вложенные объекты.

---

## Диаграмма системы

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           BIZDEVIM FRONTEND                                  │
│                    React 18 + TypeScript + Vite + Tailwind                  │
│                         shadcn/ui + Radix UI + TanStack Query               │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
        ┌─────────────────────────────┼─────────────────────────────┐
        │                             │                             │
        ▼                             ▼                             ▼
┌───────────────────┐    ┌───────────────────┐    ┌───────────────────┐
│   UI Components   │    │   State Layer     │    │   Data Layer      │
│                   │    │                   │    │                   │
│ • shadcn/ui (40+) │    │ • 11 Contexts     │    │ • TanStack Query  │
│ • Radix primitives│    │ • 114 Hook files  │    │ • Supabase SDK    │
│ • Custom business │    │ • Local storage   │    │ • Edge Functions  │
└───────────────────┘    └───────────────────┘    └─────────┬─────────┘
                                                            │
                         ┌──────────────────────────────────┼──────────────────────────────────┐
                         │                                  │                                  │
                         ▼                                  ▼                                  ▼
              ┌─────────────────────┐          ┌─────────────────────┐          ┌─────────────────────┐
              │      SUPABASE       │          │      REALTIME       │          │   EXTERNAL APIs     │
              │                     │          │                     │          │                     │
              │ • Auth              │          │ • postgres_changes  │          │ • OpenAI (GPT, RT)  │
              │ • PostgreSQL        │          │ • Broadcast         │          │ • Cloudflare Calls  │
              │ • Storage (S3)      │          │ • Presence          │          │ • Zoom SDK / LiveKit │
              │ • Edge Functions    │          │                     │          │ • Perplexity Search │
              └─────────────────────┘          └─────────────────────┘          │ • Firecrawl         │
                                                                                └─────────────────────┘

┌───────────────────────────────────────────────────────────────────────────────────────┐
│                                   FEATURE MODULES                                      │
├─────────────────┬─────────────────┬─────────────────┬─────────────────┬───────────────┤
│    MESSAGING    │      CALLS      │     DEVAPPS     │      FEED       │    PROFILE    │
│                 │                 │                 │                 │               │
│ • Threads       │ • P2P WebRTC    │ • 15 native     │ • Infinite      │ • 10 Tabs     │
│ • Real-time     │ • Zoom / LiveKit │ • Browser       │   scroll        │ • Connections │
│ • Voice msgs    │ • AI voice bot  │ • External      │ • AI generation │ • Analytics   │
│ • AI bots       │ • Screen share  │ • Iframe/Reader │ • Social actions│ • Edit mode   │
└─────────────────┴─────────────────┴─────────────────┴─────────────────┴───────────────┘
```

---

## UI Kit

### Технологический стек

| Слой | Технология |
|------|------------|
| Компоненты | **shadcn/ui** (копии в `src/components/ui/`) |
| Headless UI | **Radix UI** (`@radix-ui/react-*`) |
| Стили | **Tailwind CSS** + **CVA** (class-variance-authority) |
| Иконки | **Lucide React** |
| Утилиты | `cn()` — `clsx` + `tailwind-merge` |

### Компоненты по категориям

#### Элементы ввода и формы
- `Button` — кнопки с вариантами (default, destructive, outline, ghost, link)
- `Input`, `Textarea` — текстовые поля
- `Checkbox`, `RadioGroup`, `Switch` — переключатели
- `Select`, `Slider` — выбор значений
- `Form` — обёртка для react-hook-form
- `InputOTP` — ввод одноразовых паролей
- `Calendar` — календарь (react-day-picker)

#### Отображение данных
- `Card` — карточки (Header, Content, Footer)
- `Table` — таблицы
- `Badge` — значки/бирки
- `Avatar` — аватары с оптимизацией изображений
- `Progress` — индикатор прогресса
- `Skeleton` — заглушки загрузки

#### Обратная связь
- `Toast`, `Sonner` — уведомления
- `Alert`, `AlertDialog` — предупреждения

#### Навигация и структура
- `Tabs` — вкладки
- `Accordion`, `Collapsible` — раскрывающиеся секции
- `Breadcrumb` — хлебные крошки
- `NavigationMenu`, `Menubar` — меню
- `Sidebar` — боковая панель (адаптивная, с персистентностью)
- `Pagination` — пагинация

#### Модальные окна и оверлеи
- `Dialog` — модальные окна
- `Sheet`, `Drawer` — выезжающие панели
- `Popover`, `Tooltip`, `HoverCard` — всплывающие элементы
- `DropdownMenu`, `ContextMenu` — выпадающие меню

#### Специализированные
- `Chart` — графики (обёртка над Recharts)
- `Carousel` — карусель (Embla Carousel)
- `FilePreviewDialog` — просмотр медиа (изображения, PDF, видео, аудио)

### Архитектурные паттерны

1. **Compound Components** — компоненты разделены на части (`Dialog` → `DialogTrigger`, `DialogContent`, `DialogHeader`)
2. **ForwardRef** — все компоненты поддерживают ref для доступа к DOM
3. **Polymorphism (`asChild`)** — использование `Slot` из Radix для рендера дочерних элементов
4. **CVA Variants** — декларативное описание вариантов стилей
5. **Data Attributes** — стилизация состояний через `data-[state=open]`

### Сложные компоненты

| Компонент | Сложность | Причина |
|-----------|-----------|---------|
| `FilePreviewDialog` | Высокая | Мультиформатный просмотр, зум, pinch-to-zoom, водяные знаки (Canvas API), Web Share API |
| `Sidebar` | Средняя | Context + Cookies для состояния, адаптивность, горячие клавиши |
| `Chart` | Средняя | Динамическая инъекция стилей, темизация light/dark |
| `Carousel` | Средняя | Интеграция Embla, плагины, управление клавиатурой |

### Кастомные бизнес-компоненты в ui/

> Эти компоненты содержат бизнес-логику и могут быть вынесены в отдельную папку.

- `ApiProviderBadge` — индикатор AI-провайдера (OpenAI, Anthropic, etc.)
- `BackendStatusIndicator` — статус бэкенда (online/offline/degraded)
- `OnlineIndicator` — статус пользователя онлайн
- `VerifiedBadge` — значок верификации
- `ProviderBalanceDisplay` — отображение баланса провайдера

---

## Messaging

### Иерархия компонентов

```
RealMessagesView (контроллер, подписки)
├── ThreadsList (список чатов)
└── MessageThread (активный диалог)
    ├── MessageList (лента сообщений)
    │   ├── DateSeparator (разделитель по датам)
    │   ├── MemoizedMessage (оптимизированная обёртка)
    │   │   └── Message (единица сообщения)
    │   │       ├── MessageFilePreview / VoiceMessagePlayer / CallMessage
    │   │       ├── MessageReactions
    │   │       └── ReplyIndicator
    │   └── TypingIndicator
    └── MessageInput (ввод)
```

### Real-time

| Механизм | Использование |
|----------|--------------|
| **Supabase postgres_changes** | `INSERT` в messages, `UPDATE` в conversation_participants (read receipts) |
| **Supabase Broadcast** | Эфемерные события (`message_deleted`) |
| **React Query optimistic updates** | Мгновенное обновление кэша при событиях из сокета |

### Функциональность

**Базовые:** текст, emoji, markdown (`FloatingFormatToolbar`), reply, forward, edit, delete

**Медиа:** файлы (Drag & Drop), галерея, видео, PDF, голосовые сообщения (запись + визуализация волны)

**Звонки:** аудио/видео, интеграция с Zoom (`CallMessage`)

**AI & Боты:**
- Интеграция с AI (Bizzy, ChatGPT, Gemini)
- Генерация ответов (`AIReplySuggestions`)
- Стриминг (`StreamingBotMessage`)
- Быстрые действия (`BotQuickActions`)

**Дополнительно:** отложенные сообщения, закреплённые сообщения, поиск по чату, подарки

### State Management

| Слой | Технология | Примеры |
|------|------------|---------|
| Server state | React Query | `useConversations`, `useMessages` |
| Global client | Context API | `AuthContext`, `PendingUploadsContext`, `PendingDeletesContext` |
| Local | useState/useRef | UI-логика, drag-n-drop, редактирование |

### Оптимизации

- **Memoization:** `React.memo` + кастомный `areMemoizedMessagePropsEqual`
- **Scroll anchor:** привязка к DOM-элементу (не к пикселям) при восстановлении позиции
- **Optimistic UI:** мгновенное отображение pending-сообщений и загрузок
- **Lazy loading:** оптимизированные URL изображений (`getOptimizedImageUrl`)

### Ключевые файлы

| Файл | Сложность | Назначение |
|------|-----------|------------|
| `MessageInput.tsx` | Высокая | Ввод текста, paste, D&D, голос, AI, слэш-команды, планирование |
| `MessageList.tsx` | Высокая | Лента, скроллинг, группировка, pending/streaming сообщения |
| `Message.tsx` | Средняя | Рендер сообщения, контекстное меню, реакции, редактирование |
| `RealMessagesView.tsx` | Высокая | Контроллер, Supabase-подписки, диплинки |

### Tech Debt (Messaging)

- [ ] `MessageInput` — перегружен логикой, разбить на хуки (`useMessageAttachments`, `useVoiceRecording`)
- [ ] Prop drilling — много пробрасываемых колбэков, рассмотреть `MessageActionsContext`
- [ ] Scroll logic — хрупкая, завязана на `useLayoutEffect` и DOM

---

## Calls / WebRTC

### Технологический стек

| Режим | Технология | Архитектура |
|-------|------------|-------------|
| **1-на-1** | Native WebRTC | P2P (Mesh) |
| **Групповые** | Cloudflare Calls | SFU (Selective Forwarding Unit) |
| **Zoom (v1/v2)** | Zoom Meeting SDK for Web | Embedded Client |
| **LiveKit (Zoom v4.0)** | LiveKit Server + `@livekit/components-react` | SFU (self-hosted) |
| **AI во звонках** | LiveKit Agents + OpenAI Realtime API | Server-side Voice Agent |

---

## LiveKit Calls (Zoom v4.0)

**Назначение:** замена Zoom Meeting SDK для новых видеозвонков с полным контролем UI. Реализовано как devapp
типа `livekit` (в UI помечено как "Zoom v4.0").

### Архитектура и потоки (S08)

```
[ThreadActions "Zoom v4.0"]
        │
        ├── livekit-room (auth) → roomName + token + shareUrl
        │        └── LiveKitDevappCard (devapp_content, без токена)
        │                └── auto-join → LiveKitFullScreen
        │
[Devapp Card Join] ── livekit-token (auth) ──► LiveKitFullScreen

[Share Link] /call/:roomName
        ├── auth user → livekit-token → LiveKitFullScreen
        └── guest     → livekit-join  → LiveKitFullScreen
```

### Edge Functions (LiveKit Calls)

- `livekit-room` (auth) — создание комнаты, токен хоста, `shareUrl`, запись host в `livekit_rooms`
- `livekit-token` (auth) — токен для участника; host получает `roomAdmin`
- `livekit-join` (public) — guest join, rate limit (best-effort), `identity=guest_*`
- `livekit-room-status` (auth) — статус комнаты + `participantCount` (polling карточки)
- `livekit-end-room` (auth, host-only) — удаление комнаты + `ended_at`

### Edge Functions (LiveKit scope, полный список)

| Function | Auth | Назначение |
|----------|------|------------|
| `livekit-room` | JWT | Создание комнаты + токен хоста + `shareUrl` |
| `livekit-token` | JWT | Токен участника (host получает `roomAdmin`) |
| `livekit-join` | Public | Guest join, rate limit, `identity=guest_*` |
| `livekit-room-status` | JWT | Статус комнаты + `participantCount` |
| `livekit-end-room` | JWT (host) | Завершение комнаты |
| `dispatch-agent` | JWT (host) | Диспетчеризация AI агента |
| `get-chat-history` | Internal/JWT | История чата (agent + клиент) |
| `create-reminder` | Internal | Создание напоминаний (agent) |
| `learn-phrase` | Internal | Обучение фраз (advanced) |
| `perplexity-search` | Public | Web search (`web_search`) |
| `summarize-url` | Public | URL read (`url_read`), Firecrawl + fallback |
| `generate-youtube-summary` | Public | YouTube summary (`youtube_summary`) |
| `simli-session` | Public | Simli avatar session (backlog) |
| `icp-scan` | JWT | Vision + enrichment + scoring компаний по ICP-профилям |
| `parse-icp-file` | JWT | Извлечение ICP-критериев из документа (PDF/DOCX/TXT) через LLM |

### Frontend модуль

```
src/features/livekit/
├── components/
│   ├── LiveKitDevappCard.tsx   # Карточка звонка + polling статуса
│   ├── LiveKitFullScreen.tsx   # Fullscreen/popup, view modes, error UI
│   ├── LiveKitControls.tsx     # Mute/Camera/ScreenShare/Leave + AI кнопка
│   ├── CustomVideoLayout.tsx   # Screen share fix (TrackPublished events)
│   ├── PermissionDenied.tsx    # UI для разрешений
│   └── ConnectionError.tsx     # UI ошибок/ре-коннекта
├── pages/JoinCallPage.tsx      # /call/:roomName (public)
├── hooks/useMediaPermissions.ts
├── api/livekit.ts              # Edge Functions client
└── styles/livekit.css
```

### Данные

- `LiveKitDevappData` в `devapp_content` (токены **не** сохраняются)
- `livekit_rooms` — `room_name`, `host_id`, `devapp_id`, `ended_at`
- `identity = userId` для auth юзеров (важно для tools `get_user_info`)

---

## LiveKit AI Agent Infrastructure

### Архитектура

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         FRONTEND (Lovable)                                   │
│                                                                              │
│  LiveKitFullScreen.tsx + LiveKitControls.tsx                                 │
│  ├── useLiveKitAgentAI() → dispatch-agent Edge Function                     │
│  ├── host-only "Add AI" / "Remove AI"                                       │
│  └── AI статус: dispatching / connected / speaking                          │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ WebSocket (LiveKit Protocol)
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                       LIVEKIT SERVER                                         │
│                    wss://calls.bizdevim.com                                  │
│                                                                              │
│  • Room management                                                           │
│  • Audio/Video routing (SFU)                                                │
│  • Agent dispatch via RoomService API                                       │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ Agent Worker Connection
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                    EC2: bizdevim-coder (34.236.54.6)                        │
│                                                                              │
│  /home/ubuntu/bizzy-agent/                                                   │
│  ├── agent.py          # LiveKit agent (identity: bizzy-ai, display name: GPT) │
│  ├── capabilities.py   # Bizzy capabilities registry                         │
│  ├── delegation.py     # Edge Function caller                               │
│  └── .env              # Secrets (LiveKit, OpenAI, Supabase, Internal)      │
│                                                                              │
│  systemd: bizzy-agent.service                                               │
│  Logs: sudo journalctl -u bizzy-agent -f                                    │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ HTTP (x-bizzy-internal-secret)
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                    SUPABASE EDGE FUNCTIONS                                   │
│                                                                              │
│  • dispatch-agent      - Dispatch AI agent to room                           │
│  • perplexity-search   - Web search (Perplexity API)                         │
│  • summarize-url       - URL reading (Firecrawl)                             │
│  • generate-youtube-summary - YouTube summaries                              │
│  • get-chat-history    - Chat context for voice calls                        │
│  • create-reminder     - Scheduled messages                                  │
│  • send-chat-message   - Send message to chat (agent → chat)                │
│  • learn-phrase        - Bot phrase learning (advanced)                      │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Компоненты

#### 1. LiveKit Server

**URL:** `wss://calls.bizdevim.com`

Hosted LiveKit server для:
- Room management (создание/удаление комнат)
- Audio/Video SFU (маршрутизация медиа)
- Agent dispatch (отправка агентов в комнаты)

#### 2. GPT AI Agent (EC2)

**Сервер:** `bizdevim-coder` (34.236.54.6, us-east-1)

**Identity:** `bizzy-ai` (display name: **GPT**)

**Технологии:**
- Python 3.10 + `livekit-agents`
- `livekit-plugins-openai` (Realtime) + `livekit-plugins-silero` (VAD)
- httpx для Edge Functions + Supabase REST (profiles)

**Файловая структура:**
```
/home/ubuntu/bizzy-agent/
├── agent.py           # Главный файл агента
├── capabilities.py    # Реестр capabilities (sync с Lovable)
├── delegation.py      # HTTP-клиент для Edge Functions
├── requirements.txt   # Python dependencies
├── .env               # Секреты
├── venv/              # Virtual environment
└── systemd/           # Service files
```

**Systemd сервис:**
```bash
# Статус
sudo systemctl status bizzy-agent

# Логи
sudo journalctl -u bizzy-agent -f

# Перезапуск
sudo systemctl restart bizzy-agent
```

#### 3. dispatch-agent (Edge Function)

Edge Function для вызова агента в комнату:
- Проверяет JWT и что user — host (`livekit_rooms`)
- Формирует metadata: `userId`, `roomName`, `conversationId?`, `botProfileId?`, `dispatchedAt`
- Добавляет GPT (AI agent) в `conversation_participants` (ID `00000000-0000-0000-0000-000000000001`) при наличии `conversationId`
- Вызывает `AgentDispatchClient.createDispatch(...)`

#### Практики (S09 / LiveKit AI Agent)

- **`conversationId` обязателен** для chat tools (summary/history/reminder). Если отсутствует — показываем toast и пытаемся восстановить/создать 1:1 переписку.
- **GPT (system user) должен быть участником чата** (`conversation_participants`, id `00000000-0000-0000-0000-000000000001`), иначе `send-chat-message`/`get-chat-history` вернут 403.
- **DB trigger `prevent_duplicate_conversations`** должен ограничивать только 1:1 **людей** и **не** блокировать добавление ботов или участников в групповые чаты.
- **Auto-summary**: при завершении звонка агент пишет итог в чат через `send-chat-message`.

#### 4. Agent Tools (Function Tools)

| Tool | Описание | Edge Function |
|------|----------|---------------|
| `web_search` | Поиск в интернете | `perplexity-search` |
| `url_read` | Чтение URL | `summarize-url` |
| `youtube_summary` | Суммаризация YouTube | `generate-youtube-summary` |
| `get_chat_history` | История чата участников | `get-chat-history` |
| `create_reminder` | Создание напоминаний | `create-reminder` |
| `send_chat_message` | Отправка сообщения в чат | `send-chat-message` |
| `get_user_info` | Профили участников | Supabase REST (profiles) |
| `learn_phrase` / `confirm_learned_phrase` | Обучение фраз | `learn-phrase` |
| `end_call` | Выход из звонка | (локальный) |

**Legacy:** браузерные хуки `useLiveKitAI` и `useLiveKitAudioMixer` оставлены как fallback,
но основная интеграция — серверный agent через `useLiveKitAgentAI`.

### Аутентификация Agent → Edge Functions

```
Agent (EC2)
    │
    ├── Authorization: Bearer <SUPABASE_ANON_KEY>  ← публичный ключ
    └── x-bizzy-internal-secret: <SECRET>          ← внутренний секрет
    │
    ▼
Edge Function (Supabase)
    │
    ├── Проверяет x-bizzy-internal-secret
    └── Использует SERVICE_ROLE_KEY внутри
```

**ВАЖНО:** Агент использует **ANON KEY** (публичный), НЕ service role key!

### Environment Variables (EC2)

```bash
# LiveKit
LIVEKIT_URL=wss://calls.bizdevim.com
LIVEKIT_API_KEY=APIkey...
LIVEKIT_API_SECRET=...

# OpenAI (для Realtime API)
OPENAI_API_KEY=sk-proj-...

# Supabase (для Edge Functions)
SUPABASE_URL=https://xmqputhtpcebebyxjaxi.supabase.co
SUPABASE_ANON_KEY=eyJ...  # PUBLIC anon key

# Internal auth
BIZZY_INTERNAL_SECRET=...  # Должен совпадать с Supabase secrets
```

### Секреты (LiveKit / S09) — только названия

**Supabase Edge Functions (LiveKit scope):**
- `LIVEKIT_URL`
- `LIVEKIT_API_KEY`
- `LIVEKIT_API_SECRET`
- `APP_BASE_URL`
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `SUPABASE_SERVICE_ROLE_KEY`
- `BIZZY_INTERNAL_SECRET`
- `PERPLEXITY_API_KEY`
- `FIRECRAWL_API_KEY`
- `LOVABLE_API_KEY`
- `YOUTUBE_API_KEY` (опционально)
- `SIMLI_API_KEY` (опционально, backlog)

**EC2 (bizzy-agent):**
- `LIVEKIT_URL`
- `LIVEKIT_API_KEY`
- `LIVEKIT_API_SECRET`
- `OPENAI_API_KEY`
- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`
- `BIZZY_INTERNAL_SECRET`

**Frontend (public env):**
- `VITE_SUPABASE_URL`
- `VITE_SUPABASE_ANON_KEY`

**Internal auth header:**
- `x-bizzy-internal-secret` (для `get-chat-history`, `create-reminder`, `learn-phrase`)

### Настройки внешних сервисов (LiveKit)

**LiveKit Server (EC2):**
- DNS: `calls.bizdevim.com`
- Nginx reverse proxy 443 → 7880 (WebSocket upgrade)
- TLS: Let's Encrypt
- Порты SG: `443/tcp`, `7880/tcp`, `7881/tcp`, `7882-7892/udp`, `3478/udp`
- TURN включен в `livekit.yaml` (без отдельного coturn)
- `emptyTimeout` комнаты: 300s

**OpenAI Realtime (agent):**
- `OPENAI_API_KEY`
- `livekit-plugins-openai` (voice `alloy`)

**Perplexity:**
- `PERPLEXITY_API_KEY`
- Модель `sonar`

**Firecrawl:**
- `FIRECRAWL_API_KEY` (scrape → markdown)

**Lovable AI Gateway:**
- `LOVABLE_API_KEY`
- Endpoint `https://ai.gateway.lovable.dev/v1/chat/completions`
- Модель `google/gemini-2.5-flash`

**YouTube Data API (опционально):**
- `YOUTUBE_API_KEY`

**Simli (backlog):**
- `SIMLI_API_KEY`
- Edge Function `simli-session` (session token + ICE)

### Деплой агента

```bash
# Локально (синхронизация кода)
cd bizzy-agent
rsync -avz --exclude '__pycache__' --exclude '.env' --exclude 'venv' \
  -e "ssh -i ~/.ssh/bizdevim-dev-key.pem" \
  ./ ubuntu@34.236.54.6:~/bizzy-agent/

# На сервере (перезапуск)
ssh -i ~/.ssh/bizdevim-dev-key.pem ubuntu@34.236.54.6
sudo systemctl restart bizzy-agent
```

### Capabilities Sync

**Источник (Lovable):** `supabase/functions/_shared/bizzyCapabilities.ts`
**Копия (EC2):** `bizzy-agent/capabilities.py`

При добавлении новых capabilities:
1. Обновить `bizzyCapabilities.ts` в Lovable
2. Синхронизировать `capabilities.py` на EC2
3. Добавить handler в `SUPPORTED_HANDLERS` в `delegation.py`
4. Перезапустить агента

### Ключевые файлы

| Файл | Расположение | Назначение |
|------|--------------|------------|
| `agent.py` | EC2 | Главный агент, tools, OpenAI Realtime |
| `delegation.py` | EC2 | HTTP-клиент для Edge Functions |
| `capabilities.py` | EC2 | Реестр capabilities (sync) |
| `dispatch-agent` | Supabase | Edge Function для вызова агента |
| `useLiveKitAgentAI.ts` | Lovable | Hook: dispatch/disconnect/state |
| `LiveKitControls.tsx` | Lovable | UI контролы + AI кнопка/статусы |
| `bizzyCapabilities.ts` | Lovable | Источник capabilities |

### Сигнализация

- **Транспорт:** Supabase Realtime (WebSockets через postgres_changes)
- **Таблицы:** `calls` (статусы), `call_signals` (SDP/ICE)
- **Payload:** JSON (SDP offer/answer, ICE candidates, кастомные сигналы)
- **Реализация:** [useCallSignaling.ts](src/hooks/useCallSignaling.ts)

### Режимы звонков

**1-на-1 (P2P):**
- Полная поддержка аудио/видео
- Переключение камеры (mobile), выбор устройств
- Реализация: `useWebRTC.ts`

**Групповые звонки (SFU):**
- Архитектура "звезда" через Cloudflare
- Edge Function `cloudflare-calls` для оркестрации
- UI: `GroupCallVideoGrid.tsx` (Grid / Spotlight режимы)
- **СТАТУС: ВРЕМЕННО ОТКЛЮЧЕНЫ** (закомментированы в `ActiveCallView.tsx`)

**LiveKit (Zoom v4.0):**
- Devapp-based звонки через LiveKit Server (SFU)
- UI: `LiveKitFullScreen.tsx` + `LiveKitControls.tsx`
- `/call/:roomName` — публичный роут для guest join

**Zoom Meeting:**
- Встраивание Zoom в DOM (`#zmmtg-root`)
- AI-ассистент поверх Zoom (захват аудио вкладки)

### Zoom Dev App интеграция

**Авторизация:**
- SDK App Type (JWT/Signature)
- Подпись генерируется на бэкенде (Edge Function `zoom-sdk-signature`)

**Используемые API:**
- `@zoom/meetingsdk/embedded`
- `client.init()`, `client.join()`, `client.leaveMeeting()`

**Проблемы:**
- CSS-хаки (`!important`), ручное удаление DOM элементов
- Эмуляция кликов по кнопкам Zoom DOM (хрупко)
- Авто-ретраи для "meeting not found" (костыль)

### Управление медиа

| Действие | P2P | Zoom |
|----------|-----|------|
| Mute | `track.enabled = false` | Эмуляция клика по DOM / SDK fallback |
| Выбор устройств | `useAudioDevices.ts` + `setSinkId` | Ограничено |
| AI Audio | Микширование микрофон + AI в один трек | Захват системного аудио |

### Ключевые файлы

| Файл | Сложность | Назначение |
|------|-----------|------------|
| `ActiveCallView.tsx` | Очень высокая | "God Object" — P2P, Zoom, AI, Simli, все UI панели |
| `ZoomMeetingEmbed.tsx` | Высокая | Обёртка над Zoom SDK, борьба с lifecycle |
| `useWebRTC.ts` | Высокая | RTCPeerConnection, ICE buffering, renegotiation |
| `useGroupCall.ts` | Средняя | Cloudflare SFU логика |
| `useCallSignaling.ts` | Средняя | Supabase Realtime сигнализация |

### Проблемы групповых звонков (почему отключены)

1. **Рассинхронизация состояния** — локальный WebRTC, SFU сессия и Supabase могут разойтись
2. **Нет reconnect логики** — в `onConnectionStateChange` только `console.warn`
3. **"Зомби-участники"** — при обрыве сети участник может остаться в сессии

### Tech Debt (Calls)

- [ ] **Монолитный ActiveCallView** — смешивает Zoom и WebRTC, трудно добавить новых провайдеров
- [ ] **Сигнализация через БД** — INSERT в Supabase для SDP/ICE не масштабируется
- [ ] **Зависимость от DOM Zoom** — сломается при обновлении SDK
- [ ] **Нет State Machine** — состояние размазано между Context, хуками и компонентами
- [ ] **Групповые звонки** — требуют reconnect логики и синхронизации состояний

---

## Devapps

### Концепция

**Devapps** (Developer Apps) — мини-приложения, встраиваемые в сообщения чата. Позволяют расширять функциональность мессенджера без выхода из контекста разговора.

### Типы Devapps

| Тип | Категория | Описание |
|-----|-----------|----------|
| **Native** (15 шт) | Встроенные | React-компоненты, полный контроль |
| **External** | Iframe | Сторонние приложения через iframe |

### Native Devapps

| Devapp | Иконка | Назначение |
|--------|--------|------------|
| `payment` | 💳 | Приём платежей |
| `booking` | 📅 | Бронирование встреч |
| `form` | 📝 | Кастомные формы |
| `quiz` | 🎯 | Опросы и тесты |
| `shop` | 🛒 | Мини-магазин |
| `vote` | 🗳️ | Голосования |
| `calculator` | 🧮 | Калькуляторы |
| `timer` | ⏱️ | Таймеры и countdown |
| `zoom` | 📹 | Zoom-встречи (v1 legacy) |
| `zoom_v2` | 📹 | Zoom Meeting SDK v2 |
| `livekit` | 📹 | LiveKit calls (Zoom v4.0) |
| `group_call` | 📞 | Групповые звонки (Cloudflare) |
| `group_call_invite` | 📲 | Приглашения в звонок |
| `gmail` | ✉️ | Gmail интеграция |
| `browser` | 🌐 | **Bizdevium Browser** |

**LiveKit (Zoom v4.0)** реализован как devapp `livekit` и использует отдельный модуль
`src/features/livekit/` (см. раздел **LiveKit Calls**).

### Bizdevium Browser

**Новый devapp** для просмотра веб-страниц прямо в чате.

**Архитектура: Iframe-first**
1. Проверка `check-iframe-allowed` — можно ли встроить сайт в iframe
2. Если да → показываем iframe с sandbox
3. Если нет → fallback UI с кнопкой "Open in new tab"

**Компоненты:**

| Файл | Назначение |
|------|------------|
| [BrowserRenderer.tsx](src/components/devapp/native/BrowserRenderer.tsx) | Основной рендерер (423 строки) |
| [BrowserUrlDialog.tsx](src/components/devapp/dialogs/BrowserUrlDialog.tsx) | Диалог ввода URL |

**Функциональность:**
- URL-бар с навигацией (Back, Forward, Refresh)
- История посещений
- Автоопределение блокировки iframe
- Timeout fallback (8 сек)
- Copy Link, Open Original

**Edge Functions:**
- `check-iframe-allowed` — проверка X-Frame-Options и CSP
- `browser-fetch` — серверный fetch для заблокированных сайтов

**Типы данных (`BrowserDevappData`):**
```typescript
interface BrowserDevappData {
  currentUrl: string;
  currentTitle?: string;
  iframeAllowed?: boolean;
  iframeBlockReason?: string;
  history: BrowserHistoryEntry[];
  historyIndex: number;
  isLoading: boolean;
}
```

### External Devapps

Сторонние приложения через iframe с permission-моделью:

| Permission | Описание |
|------------|----------|
| `user_info` | Доступ к имени и аватару |
| `send_message` | Отправка сообщений |
| `read_messages` | Чтение сообщений |
| `payments` | Платёжные операции |
| `storage` | Хранение данных |

**Bridge Protocol:** PostMessage API между родителем и iframe.

### Ключевые файлы

| Файл | Сложность | Назначение |
|------|-----------|------------|
| [devapp.ts](src/types/devapp.ts) | Средняя | Типы всех Devapps (400+ строк) |
| [Devapp.tsx](src/components/devapp/Devapp.tsx) | Средняя | Роутер рендереров по типу |
| [useDevapp.ts](src/components/devapp/hooks/useDevapp.ts) | Средняя | Хук управления состоянием |
| [BrowserRenderer.tsx](src/components/devapp/native/BrowserRenderer.tsx) | Высокая | Iframe-first browser |

### Tech Debt (Devapps)

- [ ] **Отсутствует Reader Mode** — для заблокированных сайтов нужен Firecrawl fallback
- [ ] **Нет кэширования** — каждый переход делает новый запрос
- [ ] **Security review** — sandbox permissions требуют аудита

---

## Social Features

### Профиль пользователя

**Оркестратор:** `ProfileContent.tsx` — динамический рендеринг по активной вкладке.

**Header (`ProfileHeader.tsx`):**
- Cover image (градиенты, загрузка, AI-генерация)
- Avatar с crop-функционалом
- Идентичность: Name, Role, Company, Location, Website, Verified Badge
- Действия: Edit, Connect/Disconnect, Message, Bot Settings

**Вкладки профиля (10 шт):**

| Таб | Компонент | Описание |
|-----|-----------|----------|
| Posts | `PostsView` | Лента постов пользователя |
| About | `AboutView` | Bio (Markdown), skills, interests |
| Experience | `ExperienceView` | Опыт работы, Lovable-проекты |
| Social | `SocialView` | Привязанные соцсети |
| Connections | `ConnectionsView` | Управление связями |
| Communities | `CommunitiesView` | Членство в группах |
| Events | `EventsView` | Зарегистрированные события |
| Articles | `ArticlesView` | Длинный контент |
| Calls | `CallsHistoryView` | История звонков (приватно) |
| Analytics | `AnalyticsView` | Статистика профиля (приватно) |

### Лента постов (Feed)

**Оркестратор:** `PostsContainer.tsx`

**Data Fetching:**
- React Query (`useInfiniteQuery`) для кэширования
- Infinite scroll через `IntersectionObserver`
- Пагинация: 10 постов на страницу (range queries)
- Realtime: Supabase postgres_changes на таблицу `posts`

**Фильтрация:**
- **Server-side (tabs):** following, liked, saved, mentions
- **Client-side:** search, tags (⚠️ потенциальный bottleneck)

**View Modes:** List, Card, Gallery

### Типы контента

| Тип | Описание |
|-----|----------|
| **Standard Post** | Текст с Markdown и @mentions |
| **Images** | Одиночные или галерея (`PostMediaGallery`), AI metadata |
| **Videos** | Нативные загрузки в Supabase Storage |
| **Embeds** | YouTube через `VideoEmbed` |
| **Link Previews** | OpenGraph карточки (`LinkPreviewDisplay`) |
| **Sponsored** | Рекламные посты (`SponsoredBadge`) |
| **Demo** | Демо-контент для неавторизованных |

### Социальные действия

| Действие | Реализация |
|----------|------------|
| **Like** | Optimistic UI через `usePostInteractions` |
| **Comment** | Навигация на `/comments/:id` |
| **Repost** | Internal (в свою ленту) + External (X, LinkedIn, FB, Telegram, Email) |
| **Save** | Bookmarks через `usePostSave` |
| **Moderation** | Report, Hide, Delete (для авторов) |

### AI-генерация контента

**Расположение:** `src/components/feed/post-input/`

**Core Hook:** `useAIGeneration.ts`

| Функция | Описание |
|---------|----------|
| `generateContent` | Генерация текста по выбранным тегам |
| `fineTuneContent` | Рерайт/улучшение текста |
| `generateImage` | Создание изображений из промпта или текста поста |

**AI-провайдеры (`AIModelSelector.tsx`):**
- **Текст:** Claude Sonnet, Gemini Flash/Pro, GPT-5 Mini/Nano
- **Изображения:** Gemini Image, GPT Image, DALL-E 3

### Ключевые файлы

| Файл | Сложность | Назначение |
|------|-----------|------------|
| `PostsContainer.tsx` | Высокая | Infinite scroll, realtime, 9 типов фильтров |
| `usePostInput.ts` | Высокая | Composition root для создания постов (7+ хуков) |
| `ConnectionsView.tsx` | Средняя | Логика связей, Sent/Received/Recommendations |
| `aiGenerator.ts` | Средняя | Сервисный слой для Edge Functions AI |

### Tech Debt (Social Features)

- [ ] **Client-side search** — перенести фильтрацию на сервер для масштабируемости
- [ ] **usePostInput "God Hook"** — рассмотреть `PostInputContext` для декомпозиции
- [ ] **Виртуализация ленты** — добавить `react-window` при росте данных

---

## State Management

### Архитектурный подход

Гибридная модель:
- **Client State** — React Context + useState/useReducer
- **Server State** — TanStack Query (React Query)
- **Внешние state managers** (Redux, Zustand, Jotai) — не используются

### React Contexts

| Context | Назначение |
|---------|------------|
| `AuthContext` | Сессия Supabase Auth, профиль пользователя, кэширование в sessionStorage |
| `CallContext` | Оркестратор звонков: WebRTC, сигнализация, медиа-стримы, переключение на Zoom |
| `BizzyChatContext` | AI-ассистент Bizzy: стриминг ответов, история сообщений |
| `BotCallContext` | Голосовые звонки с AI (OpenAI Realtime API): транскрипция, аудио-потоки |
| `OnlineStatusContext` | Онлайн-статус пользователей, поллинг + realtime, кэш в localStorage |
| `PendingUploadsContext` | Очередь загрузки файлов: прогресс, отмена |
| `PendingDeletesContext` | "Отложенное удаление" сообщений: анимации, возможность отмены |
| `ScheduledMessagesContext` | Отложенные сообщения: CRUD, синхронизация |
| `AssistantContext` | Onboarding-подсказки, всплывающие советы |
| `LanguageContext` | Локализация (i18n) |
| `DevappMockupContext` | Плавающие окна Devapps |

### Кастомные хуки (114 файлов)

#### Realtime Communications
- **Core:** `useCall`, `useWebRTC`, `useCallSignaling`
- **Media:** `useAudioDevices`, `useVideoFilters`, `useVoiceEffects`, `useFaceMasks`, `useScreenShare`, `useSystemAudioCapture`
- **Monitoring:** `useCallQualityMonitor`, `useConnectionQuality`, `useIceRestart`
- **Zoom:** `useZoomCall`, `useZoomMeetings`, `useZoomAudioDevices`

#### AI & Bots
- **Voice:** `useCallAI`, `useBotCall`, `useZoomAIAssistant`
- **Chat:** `useBotChat`, `useBotAssist`, `useAIReplyGenerator`
- **Management:** `useMyBots`, `useBotSettings`, `useBotPermissions`

#### Data & Messaging
- **Messages:** `useMessagesTabs`, `useMessageRealtime`, `useMessageActions`, `useMessageDraft`
- **Conversations:** `useConversations`, `useConversationFiles`
- **Social:** `usePostManagement`, `usePostInteractions`, `useFeedTabs`

#### User & System
- **User:** `useAuth`, `useUserRole`, `useUserSettings`, `useUserDevices`
- **System:** `useBackendHealth`, `useNetworkStatus`, `useOnlineStatus`

### Data Fetching (TanStack Query)

| Паттерн | Использование |
|---------|---------------|
| `useQuery` | Профили, сообщения, настройки, списки |
| `useMutation` | Отправка сообщений, обновление данных |
| **Optimistic Updates** | Мгновенный UI до ответа сервера (`useSendMessage`, `useMessageActions`) |
| **Direct Supabase** | Realtime-сценарии, сложная логика — с синхронизацией в кэш Query |
| **Edge Functions** | AI-операции, Zoom API (`supabase.functions.invoke`) |

### Кэширование (многоуровневое)

| Слой | Технология | Примеры |
|------|------------|---------|
| In-Memory | React Query Cache | Сообщения, списки чатов. Ключи: `['messages', conversationId]` |
| Persisted | sessionStorage | Профиль (`bizdevim_profile_cache`) — мгновенная загрузка |
| Persisted | localStorage | Черновики сообщений (`useMessageDraft`), черновики постов (`useDraftPost`), настройки языка, онлайн-статус |
| Realtime Sync | Supabase WebSocket | Инвалидация/обновление кэша при событиях (`useMessageRealtime`) |

**Draft Backup Strategy (`useDraftPost`):**
- Instant backup в localStorage при каждом изменении
- Синхронизация с сервером (Supabase `post_drafts`)
- При конфликте — выбирается более свежий по timestamp
- Работает офлайн (localStorage-only для неавторизованных)

### Ключевые хуки

| Хук | Сложность | Назначение |
|-----|-----------|------------|
| `useCall` (в CallContext) | Очень высокая | Оркестратор звонков: сигнализация, WebRTC, ICE, качество сети, P2P↔Zoom |
| `useCallAI` | Высокая | OpenAI Realtime API: отдельный RTCPeerConnection, DataChannel, микширование аудио через Web Audio API |
| `useConversations` | Средняя/Высокая | Агрегация для сайдбара: сообщения, счётчики, статусы, звонки. Оптимизация N+1 |
| `useWebRTC` | Средняя | Абстракция над RTCPeerConnection: lifecycle, Offer/Answer, треки |
| `useAuth` | Средняя | Аутентификация: кэширование профиля, таймауты, восстановление сессии |

### Tech Debt (State Management)

- [ ] `CallContext` — монолитный, рассмотреть разбиение на слайсы или XState
- [ ] Дублирование логики кэширования — унифицировать подход sessionStorage/localStorage

---

## Routing & Pages

### Технологический стек

| Компонент | Технология |
|-----------|------------|
| Роутер | **React Router v6** (`BrowserRouter`, `Routes`, `Route`) |
| Навигация | `useNavigate`, `useLocation`, `Navigate` |
| Auth Guards | Компоненты-обёртки (HOC) |

### Группы роутов

#### Публичные (Landing & Marketing)
- `/` — Главная страница
- `/features`, `/usecases` — Маркетинговые страницы
- `/install` — Установка PWA
- `/gift`, `/gift/:slug` — Подарочные подписки
- `/networking`, `/portals`, `/matrix` — Витрины функций
- `/linkedin-vs-bizdevim`, `/x-vs-bizdevim` — Страницы сравнения

#### Приватные (User Area)
- `/feed` — Лента новостей
- `/messages` — Мессенджер
- `/profile` — Профиль текущего пользователя
- `/settings` — Настройки
- `/upgrade`, `/subscription` — Управление подпиской
- `/verify` — Верификация аккаунта
- `/start-project` — Визард создания проекта
- `/:username/post/:slug` — Детальная страница поста

#### Административные
- `/admin` — Дашборд администратора
- `/admin/users` — Управление пользователями
- `/admin/email-campaigns` — Рассылки
- `/backlog` — Бэклог разработки
- `/moderator` — Панель модерации

#### Ресурсы и документация
- `/help` — Центр помощи
- `/wiki` — Вики для разработчиков
- `/developers` — API, SDK
- `/blog`, `/roadmap` — Блог и дорожная карта
- `/bbb` — BizBot Builder

#### Служебные
- `/auth/callback` — OAuth редиректы
- `/embed/map` — Встраиваемая карта
- `/:username` — Catch-all для профилей (в конце списка роутов)
- `*` — 404 (NotFound)

### Auth Guards

| Компонент | Проверка | Использование |
|-----------|----------|---------------|
| `ProtectedRoute` | `user` из `useAuth` | Feed, Profile, Messages, Settings |
| `AdminRoute` | `isAdmin` из `useUserRole` | `/admin`, `/backlog` |
| `ModeratorRoute` | `isAdmin \|\| isModerator` | `/moderator` |

Все guards показывают спиннер во время загрузки и редиректят на `/` при отсутствии доступа.

### Layouts

- **Архитектура:** Плоский список роутов в `App.tsx`, без nested routes
- **Подход:** Компонентный — страницы оборачиваются в `<Layout>` (содержит `Navbar` + `Footer`) или используют `Navbar`/`Footer` напрямую
- **Пример:** `Wiki.tsx` использует `<Layout>`, `Feed.tsx` рендерит `<Navbar>` вручную

### Навигация

| Платформа | Компонент | Описание |
|-----------|-----------|----------|
| Desktop | `NavDesktopMenu` | Горизонтальное меню + дропдаун профиля |
| Mobile | `NavMobile` | Гамбургер-меню с выезжающей панелью |
| Внутри страниц | `Tabs` | Переключение контекста без перезагрузки |

**Breadcrumbs:** Не реализованы глобально, навигация плоская.

### Сложные страницы

| Страница | Сложность | Причина |
|----------|-----------|---------|
| `Profile.tsx` (`/:username`) | Высокая | Логика "свой/чужой" профиль, редактирование, динамические табы, посты, SEO |
| `Messages.tsx` | Высокая | Supabase Realtime, Demo/Real режимы, черновики, List/Kanban/Spreadsheet |
| `UniversalPortalDemo.tsx` | Высокая | Движок рендеринга по конфигурации `PortalConfig` |
| `Admin.tsx` | Высокая | Мониторинг, управление ролями, аудит, статистика Cloudflare |
| `Feed.tsx` | Средняя | Бесконечная лента, создание постов, фильтрация, кастомные табы |

### Ключевые файлы

| Файл | Назначение |
|------|------------|
| [App.tsx](src/App.tsx) | Определение всех роутов |
| [ProtectedRoute.tsx](src/components/auth/ProtectedRoute.tsx) | Auth guard для приватных страниц |
| [AdminRoute.tsx](src/components/auth/AdminRoute.tsx) | Auth guard для админки |
| [Layout.tsx](src/components/Layout.tsx) | Общий layout (Navbar + Footer) |
| [Navbar.tsx](src/components/Navbar.tsx) | Главная навигация |

### Tech Debt (Routing)

- [ ] Плоская структура роутов — при росте приложения рассмотреть nested routes для layouts
- [ ] Catch-all `/:username` в конце — потенциальные конфликты с новыми роутами
- [ ] Отсутствие breadcrumbs — затрудняет навигацию в глубоких разделах

---

## Utils & Integrations

### Организация API-клиента

**Единый HTTP-клиент отсутствует.** Всё взаимодействие с бэкендом — через SDK:

| Транспорт | Использование |
|-----------|---------------|
| **Supabase Client** | `supabase.from('table').select(...)` — основной паттерн |
| **Edge Functions** | `supabase.functions.invoke('function-name')` — AI, Zoom API |
| **WebRTC DataChannel** | OpenAI Realtime API — голосовой бот |
| **Cloudflare SFU** | Групповые видеозвонки |

### Внешние интеграции

| Сервис | Использование |
|--------|---------------|
| **Supabase** | Auth, Database, Storage, Realtime, Edge Functions |
| **OpenAI** | Realtime API (WebRTC) для голосового бота, Chat Completions для генерации |
| **Cloudflare Calls** | SFU для групповых звонков |
| **Zoom SDK** | Встраивание Zoom-конференций в приложение |
| **Recall.ai** | Meeting bots для Zoom — транскрипция, участники, запись (альтернатива захвату аудио) |
| **AWS CloudWatch** | Production logging — ошибки и performance metrics (`/bizdevim-remix/prod`) |
| **Google Maps** | Визуализация карт (`src/utils/googleMaps/`) |
| **Hugging Face** | Client-side AI — удаление фона (`@huggingface/transformers`) |
| **Perplexity** | Web search для Bizzy AI (актуальная информация из интернета) |
| **Firecrawl** | URL reading — парсинг и суммаризация веб-страниц |
| **Видео-платформы** | YouTube, Vimeo, Dailymotion, Loom (парсинг и эмбеды) |

### Bizzy AI Capabilities

**Bizzy** — центральный AI-ассистент платформы ("Bots Mother"). Все боты могут делегировать ей свои запросы.

**Capabilities Registry:** `supabase/functions/_shared/bizzyCapabilities.ts`

| Capability | Handler | Описание |
|------------|---------|----------|
| `web_search` | `perplexity-search` | Поиск актуальной информации (погода, новости, курсы) |
| `url_read` | `summarize-url` | Чтение и суммаризация веб-страниц через Firecrawl |
| `gmail_search` | `search-gmail` | Поиск по Gmail (требует OAuth) |
| `drive_search` | `search-drive` | Поиск в Google Drive (требует OAuth) |
| `create_reminder` | `create-reminder` | Создание напоминаний |
| `image_generation` | `generate-image` | Генерация изображений |
| `youtube_summary` | `generate-youtube-summary` | Суммаризация YouTube видео |
| `icp_scan` | `icp-scan` | Сканирование фото логотипов компаний против ICP-профилей |
| `parse_icp_file` | `parse-icp-file` | Извлечение ICP-критериев из документа (PDF, DOCX, TXT) |

**Delegation Protocol:**
```
[DELEGATE_TO_BIZZY:capability_key:user_request]
```

Боты автоматически делегируют запросы Bizzy, если не могут выполнить их самостоятельно.

### Утилиты по категориям

#### Форматирование и отображение
- **Текст:** `markdownFormatter.tsx`, `messageFormatter.tsx` (mentions, ссылки), `textTruncate.ts`, `transliteration.ts`
- **Даты/числа:** `dateFormatter.ts`, `timeFormatter.ts` (relative time), `numberFormatter.ts` (1.5K, 1M)
- **Посты:** `postFormatter.tsx`, `postUrlUtils.ts` (слаги)

#### Медиа и файлы
- **Аудио/видео:** `audioRecorder.ts` (Web Audio API), `waveformGenerator.ts`, `videoUtils.ts`, `webrtc.ts`
- **Изображения:** `imageOptimization.ts` (Supabase transforms), `backgroundRemoval.ts` (client-side AI), `coverImageUpload.ts`
- **Файлы:** `fileUpload.ts`, `fileTypeIcons.tsx`, `sanitizeFileName.ts`

#### Валидация и хелперы
- `validation.ts` (UUID), `mentionUtils.tsx` (@mentions), `hashtagUtils.ts`, `url.ts` (нормализация)

#### Системные и браузерные
- **Детекция:** `browserDetection.ts`, `deviceDetection.ts`, `parseUserAgent.ts`
- **Метрики:** `networkMetrics.ts` (fetch interceptor), `performanceMetrics.ts` (FPS, память), `storageMetrics.ts`
- **Хранение:** `offlineStorage.ts` (localStorage sync), `draftStorage.ts`

#### AI и логика
- `aiUtils.ts` — обёртки для генерации контента
- `RealtimeBotCall.ts` — голосовой AI-ассистент
- `realtimeToolHandlers.ts` — инструменты AI (поиск, напоминания)

### TypeScript типы

**Двухуровневая организация:**

| Уровень | Расположение | Описание |
|---------|--------------|----------|
| **Domain Types** | `src/types/` | Бизнес-сущности: `user.ts`, `post.ts`, `message.ts`, `call.ts`, `devapp.ts` |
| **Database Types** | `src/integrations/supabase/types.ts` | Схема БД: `Row`, `Insert`, `Update`, Enums, Views |

**Code Generation:** Да, `supabase gen types` автоматически генерирует типы из PostgreSQL схемы.

### Ключевые файлы

| Файл | Сложность | Назначение |
|------|-----------|------------|
| `src/integrations/supabase/client.ts` | Низкая | Инициализация Supabase клиента |
| `src/integrations/supabase/types.ts` | — | Автогенерируемые типы БД |
| `src/utils/RealtimeBotCall.ts` | Высокая | Класс голосового AI: WebRTC, DataChannel, аудио |
| `src/utils/realtimeToolHandlers.ts` | Средняя | Инструменты для AI: поиск, история, напоминания |
| `src/utils/backgroundRemoval.ts` | Средняя | Client-side AI через Hugging Face |
| `src/utils/networkMetrics.ts` | Средняя | Перехват fetch для метрик |

### Tech Debt (Utils & Integrations)

- [ ] **High Coupling с Supabase** — замена бэкенда потребует значительного рефакторинга
- [ ] **Fat Utilities** — `realtimeToolHandlers.ts`, `analytics.ts` содержат бизнес-логику, рассмотреть вынос в hooks/services
- [ ] **Type Guards** — отсутствуют для сложных union types (`DevappData`), риск runtime ошибок
- [ ] **Service Layer** — рассмотреть создание `services/` для инкапсуляции Supabase вызовов

---

## Development Infrastructure

### MCP Servers

Локальные MCP-серверы (Model Context Protocol) для AI-assisted разработки и тестирования.

**Расположение:** `mcp-servers/` (в `.gitignore`, не деплоится в Lovable)

#### Реализованные серверы

| Server | Назначение | Статус |
|--------|------------|--------|
| `playwright` | Браузерная автоматизация и E2E тесты | ✅ Работает |
| `cloudwatch-logs` | Чтение логов из CloudWatch `/bizdevim-remix/prod` | ✅ Работает |

**Playwright MCP** использует встроенный MCP-сервер из `@anthropic-ai/claude-code` (через `npx playwright mcp`).

**CloudWatch Logs MCP** — кастомный сервер на Node.js + AWS SDK.

### CloudWatch Logs MCP

**Расположение:** `mcp-servers/cloudwatch-logs/`

**Доступные tools:**

| Tool | Описание | Пример использования |
|------|----------|---------------------|
| `get_logs` | Последние N записей | "покажи последние 50 логов" |
| `get_errors` | Фильтр по ERROR/WARN | "какие ошибки за последний час?" |
| `get_by_user` | Фильтр по user_id | "что делал user X?" |

**Конфигурация:** `.mcp.json` (в `.gitignore`)

**Использование:**

```bash
# Playwright
Claude: "открой bizdev-flows.lovable.app и залогинься тест-юзером"
> Открывает браузер, логинится, возвращает скриншот

# CloudWatch
Claude: "покажи последние ошибки"
> Вызывает get_errors, возвращает логи с анализом
```

**Установка:**
```bash
cd mcp-servers/cloudwatch-logs && npm install && npm run build
```

### Test Users

Тестовые аккаунты для автоматизации (с password auth):

| User | Email | ID | Назначение |
|------|-------|-----|------------|
| `test-user-5` | test5@bizdevim.dev | `9a060452-...` | Основной тестовый |
| `test-user-3` | test3@bizdevim.dev | `ecf8bce8-e224-45c7-852d-4a4136507028` | Групповые звонки |
| `test-user-4` | test4@bizdevim.dev | `c647a578-c234-4869-9a9f-1c0c9a09c4a3` | Групповые звонки |

**Пароль для всех:** `test123!`

#### Как логиниться через Playwright

**ВАЖНО:** UI приложения использует только OAuth. Тестовые юзеры логинятся через Supabase API напрямую.

**Скрипт для Playwright** (`mcp-servers/playwright/zoom-test.cjs`):

```javascript
const { chromium } = require('playwright');

(async () => {
  const browser = await chromium.launch({ headless: false });
  const page = await browser.newPage();

  await page.goto('http://localhost:8081');
  await page.waitForTimeout(4000); // Ждём инициализацию приложения

  // Логин через существующий Supabase клиент приложения
  const result = await page.evaluate(async () => {
    const module = await import('/src/integrations/supabase/client.ts');
    const { data, error } = await module.supabase.auth.signInWithPassword({
      email: 'test5@bizdevim.dev',
      password: 'test123!'
    });
    return error ? { error: error.message } : { success: true, userId: data.user?.id };
  });

  console.log('Login:', result);
  if (result.success) await page.reload();

  // Браузер остаётся открытым
  await new Promise(() => {});
})();
```

**Запуск:**
```bash
cd mcp-servers/playwright
node zoom-test.cjs
```

**Почему так:**
- `import('/src/integrations/supabase/client.ts')` — использует уже сконфигурированный Supabase клиент приложения
- Нельзя создавать новый `createClient()` — будет ошибка Invalid API key
- После логина нужен `page.reload()` чтобы React подхватил сессию

**Demo Scenario:** `mcp-servers/playwright/scenarios/demo.js` — проходит все ключевые фичи (Feed, Profile, Messages, Chat, Zoom), генерирует логи для CloudWatch.

### Boot Diagnostics

> **Временный инструмент** — может быть удалён после стабилизации SW логики.

**Endpoint:** `https://xmqputhtpcebebyxjaxi.supabase.co/functions/v1/boot-diagnostics`

**Назначение:** Диагностика Service Worker и версий на клиенте. Помогает отлаживать проблемы с кэшированием в preview/sandbox окружениях Lovable.

**Данные:**

| Поле | Описание |
|------|----------|
| `hostname` | Домен, с которого пришёл запрос |
| `swController` | URL активного SW (`null` = отключён) |
| `clientBuildTime` | Версия клиента (из `version.json`) |
| `serverBuildTime` | Версия на сервере |
| `mismatch` | `true` если версии не совпадают |

**Использование:**

```bash
# Получить последние 50 записей
curl "https://xmqputhtpcebebyxjaxi.supabase.co/functions/v1/boot-diagnostics"

# Парсинг с jq
curl -s "..." | jq -r '.data[] | "\(.data.hostname) | SW: \(.data.swController // "null")"'
```

**Таблица:** `boot_diagnostics` (Supabase)

**Связанные файлы:**
- `src/utils/bootDiagnostics.ts` — клиентский код сбора данных
- `supabase/functions/boot-diagnostics/index.ts` — Edge Function

### Deployment (Lovable)

**Хостинг:** Проект деплоится через **Lovable** (lovable.dev).

**Процесс деплоя:**
1. Закоммитить и запушить изменения в `main`
2. Пользователь нажимает Publish в Lovable

**Для Claude Code:**
> **СЧИТАТЬ КОД ЗАДЕПЛОЕННЫМ.** Не спрашивать пользователя про Publish — он сам знает когда деплоить.
> Если код в `main` — считать что он на проде.

---

## Ключевые файлы

> Сводная таблица самых сложных/больших файлов проекта

| Файл | Размер | Сложность | Модуль | Причина сложности |
|------|--------|-----------|--------|-------------------|
| [CallContext.tsx](src/contexts/CallContext.tsx) | 84 KB | Очень высокая | Calls | P2P + Zoom + AI + сигнализация + медиа |
| [MessageInput.tsx](src/components/message-thread/MessageInput.tsx) | 56 KB | Высокая | Messaging | Ввод, paste, D&D, голос, AI, scheduling |
| [MessageList.tsx](src/components/message-thread/MessageList.tsx) | 32 KB | Высокая | Messaging | Infinite scroll, realtime, pending msgs |
| [PostsContainer.tsx](src/components/feed/PostsContainer.tsx) | 26 KB | Высокая | Feed | Infinite scroll, realtime, 9 filter types |
| [useConversations.ts](src/hooks/useConversations.ts) | 19 KB | Средняя | Messaging | Агрегация данных для sidebar, N+1 opt |
| [Profile.tsx](src/pages/Profile.tsx) | 18 KB | Высокая | Social | Own/other logic, tabs, SEO, edit mode |
| [ActiveCallView.tsx](src/components/calls/ActiveCallView.tsx) | 15 KB | Очень высокая | Calls | God Object — P2P, Zoom, AI, Simli, UI |
| [App.tsx](src/App.tsx) | 15 KB | Средняя | Routing | 50+ роутов, guards, providers |
| [useWebRTC.ts](src/hooks/useWebRTC.ts) | 13 KB | Высокая | Calls | RTCPeerConnection, ICE, renegotiation |

---

## Tech Debt / Known Issues

### Критичные (требуют декомпозиции)

- [ ] **CallContext.tsx (84 KB)** — монолитный "God Context", смешивает P2P и Zoom. Рассмотреть разбиение на слайсы или XState
- [ ] **MessageInput.tsx (56 KB)** — перегружен логикой. Разбить на хуки: `useMessageAttachments`, `useVoiceRecording`, `useAIAssist`
- [ ] **ActiveCallView.tsx** — God Object, трудно добавить новых провайдеров звонков

### Средние (архитектурные улучшения)

- [ ] **Client-side search в Feed** — перенести фильтрацию на сервер для масштабируемости
- [ ] **usePostInput "God Hook"** — рассмотреть `PostInputContext` для декомпозиции
- [ ] **Prop drilling в Messaging** — много пробрасываемых колбэков, рассмотреть `MessageActionsContext`
- [ ] **Scroll logic в MessageList** — хрупкая, завязана на `useLayoutEffect` и DOM

### Инфраструктурные

- [ ] **High Coupling с Supabase** — замена бэкенда потребует значительного рефакторинга
- [ ] **Service Layer отсутствует** — рассмотреть создание `services/` для инкапсуляции Supabase вызовов
- [ ] **Type Guards** — отсутствуют для сложных union types (`DevappData`)
- [ ] **Сигнализация через БД** — INSERT в Supabase для SDP/ICE не масштабируется
- [ ] **Групповые звонки отключены** — требуют reconnect логики и синхронизации состояний

### UI/UX

- [ ] **FilePreviewDialog** — слишком много ответственности, вынести в хуки
- [ ] **Бизнес-компоненты в ui/** — перенести в `components/domain/`
- [ ] **Отсутствие breadcrumbs** — затрудняет навигацию
- [ ] **Виртуализация ленты** — добавить `react-window` при росте данных

### Pages (God Pages)

- [ ] **Messages.tsx** — смешивает layout, routing (mobile/desktop), auth state, data fetching, realtime subscriptions и UI rendering. Вынести data fetching в `useThreads`, layout в `ChatLayout`
- [ ] **Profile.tsx** — смешивает fetching, "own profile" permissions, tabs state, SEO tags и sub-views. Вынести в `useProfileData(username)`, SEO — в wrapper
- [ ] **Portals.tsx** — содержит hardcoded массив на 27 элементов с описаниями, иконками, features. Вынести в `data/portalDefinitions.ts` или CMS
- [ ] **DevappPage.tsx** — будет расти при добавлении новых Devapp типов. Создать `DevappRegistry` для маппинга type → Component

### Utils (Fragmentation & God Files)

- [ ] **realtimeToolHandlers.ts (Extra Large)** — содержит логику ВСЕХ AI tools. Высокая связанность. Рефакторинг: Command Pattern, интерфейс `AITool`, отдельные файлы в `lib/ai-tools/`
- [ ] **URL Logic Fragmentation** — логика URL размазана по `url.ts`, `postUrlUtils.ts`, `profileUrl.ts`, `videoUtils.ts`, `embedUtils.ts`, `messageFormatter.tsx`. Риск рассинхронизации regex. Консолидировать в `utils/url/` или `UrlService`
- [ ] **Media Upload Split** — `fileUpload.ts` и `uploadWithProgress.ts` дублируют функционал. Объединить в `MediaService`
- [ ] **devappSharing.ts** — генерация slug без проверки коллизий в БД. Перенести на backend (Postgres function или Edge Function)

### Contexts & Hooks

- [ ] **PendingUploadsContext (886 строк)** — бизнес-логика загрузки смешана с UI-логикой countdown. Разделить responsibilities
- [ ] **Storage Logic Fragmentation** — прямые `localStorage` вызовы размазаны по хукам (`useDraftPost`, `useMessagesTabs`, `usePostInteractions`). Консолидировать в `useLocalStorage` или расширить `draftStorage`
- [ ] **useShareDevapp** — нет валидации permissions перед генерацией share-ссылки. Добавить проверку прав
- [ ] **useMessageRealtime** — сложная логика optimistic updates. Вынести cache update logic в отдельный reducer/utility

---

## Связанные документы

| Документ | Описание |
|----------|----------|
| [HANDOFF.md](HANDOFF.md) | Текущий статус, следующие шаги |
| [CHANGELOG.md](CHANGELOG.md) | История изменений |
| [S01_architecture_documentation.md](2.%20specifications/S01_architecture_documentation.md) | Спецификация документирования |

### README-документация модулей

| Модуль | README | Описание |
|--------|--------|----------|
| Hooks | [README_hooks.md](../src/hooks/README_hooks.md) | 114 хуков: audio, calls, chat, bots, devapps, UI, data, user |
| Contexts | [README_contexts.md](../src/contexts/README_contexts.md) | 11 контекстов: Auth, Call, Bizzy, Online, Uploads, etc. |
| Pages | [README_pages.md](../src/pages/README_pages.md) | 60 роутов: Landing, Auth, Core App, Admin, Profiles |
| UI | [README_ui.md](../src/components/ui/README_ui.md) | 60+ компонентов: shadcn/ui + кастомные бизнес-компоненты |
| Message Thread | [README_message_thread.md](../src/components/message-thread/README_message_thread.md) | Мессенджер: 79 компонентов, realtime, AI, voice |
| Calls | [README_calls.md](../src/components/calls/README_calls.md) | 43 компонента: WebRTC, Zoom, AI, групповые звонки |
| LiveKit | [README.md](../src/features/livekit/README.md) | LiveKit calls (Zoom v4.0), guest join, AI agent |
| Devapps | [README_devapp.md](../src/components/devapp/README_devapp.md) | Мини-приложения: 15 native типов, external, browser |
| Utils | [README_utils.md](../src/utils/README_utils.md) | 52 утилиты: форматирование, медиа, AI, WebRTC |
| Integrations | [README_integrations.md](../src/integrations/README_integrations.md) | Supabase клиент, типы БД (64 таблицы, 26 функций) |
