# Спецификация: AI-агент в звонке

**ID:** CLB-S03
**Статус:** draft
**Версия:** 3.6
**Дата:** 2026-02-24

---

## Цель

AI-агент автоматически подключается к видеозвонкам (только к комнатам с хостом), ведёт транскрипт через дешёвый STT (Whisper), и по запросу хоста включает голосовой режим через OpenAI Realtime API. После завершения звонка — генерирует саммари и отправляет хосту в Telegram.

**Двухрежимный pipeline (ключевое архитектурное решение v3):**
- **Speaking OFF** (по умолчанию): агент слушает всех через Whisper STT (~$0.006/мин). Накапливает текстовый транскрипт. Realtime session НЕ активна — платим только за STT.
- **Speaking ON** (хост включил): запускается OpenAI Realtime session. Накопленный транскрипт инжектится как контекст. Агент отвечает голосом, имея полный контекст разговора.
- **Speaking OFF снова**: Realtime session закрывается. STT продолжает вести транскрипт.

---

## Scope

### Входит:
- Python-агент (agent.py) на базе livekit-agents
- **Двухрежимный pipeline:** Whisper STT (always) + OpenAI Realtime (on demand)
- Auto-register mode — агент подключается к комнатам с host_id (не к анонимным)
- STT-транскрипт всегда ведётся через Whisper (~$0.006/мин)
- Toggle speaking — **только хост** может включить/выключить голос агента
- Инжект STT-транскрипта в Realtime session при включении speaking
- Генерация саммари при завершении звонка (из STT-транскрипта + Realtime history)
- Rails API endpoint для приёма саммари (POST /api/summaries) с idempotency
- DeliverSummaryJob — отправка саммари хосту в Telegram
- Миграция call_summaries (с unique constraint на room_id)
- UI: кнопка «AI Voice» в CustomControlBar (React) — только для хоста
- Retry с exponential backoff для POST /api/summaries
- **PoC-задача** перед полной реализацией (валидация STT pipeline)

### Не входит:
- Мультиязычное саммари — пока auto-detect
- RAG / доступ к внешним документам
- Просмотр транскрипта через UI (v2 — пока только хранение в БД)
- Настройка personality / system prompt через UI
- Запись аудио (recording)
- Подключение к анонимным комнатам (S01, без host_id)

---

## Принятые решения

| # | Вопрос | Решение | Обоснование |
|---|--------|---------|-------------|
| R1 | Auto-register vs manual dispatch | Auto-register (только rooms с host_id) | Агент нужен для транскрипта/саммари. Анонимные комнаты (S01) — пропускаются, чтобы не тратить деньги впустую |
| R2 | Говорение по умолчанию | Выключено | Не навязываем AI. Хост включает когда нужно |
| R3 | Кто управляет speaking | **Только хост** (roomAdmin) | Предотвращает хаос в групповых звонках. Агент проверяет `participant.permissions` |
| R4 | Механизм toggle speaking | Data messages (LiveKit) с explicit enable/disable | `set_ai_speaking: {enabled: true/false}` вместо toggle. Предотвращает race condition при одновременных нажатиях |
| R5 | Мульти-участники | Агент слышит всех через STT | Whisper STT подписан на все аудио-треки |
| R6 | Транскрипт при speaking OFF | **Whisper STT** (не Realtime) | Realtime API ~$0.06/мин, Whisper ~$0.006/мин. В 10 раз дешевле. Транскрипт гарантирован независимо от speaking |
| R7 | Контекст при включении speaking | Инжект STT-транскрипта в Realtime instructions | Хост включил speaking после 15 мин разговора → агент знает весь контекст |
| R8 | Retry summaries | httpx с retries=3 | Exponential backoff. Если Rails лежит — саммари не теряется |
| R9 | Uniqueness constraint | `room_id` unique в call_summaries | Предотвращает дубликаты при retry POST /api/summaries |
| R10 | PoC перед реализацией | Обязательно | Валидация: Whisper STT через livekit-agents работает, conversation_history доступна, инжект контекста в Realtime работает |
| R11 | Приватные звонки без AI | Флаг `ai_enabled` при создании комнаты | `/call --private` или `/call` без AI. Хранится в `rooms.ai_enabled` (default: true). Агент проверяет этот флаг через GET /api/rooms/:room_name/info и не подключается если false |
| R12 | Размер транскрипта для Realtime | Усечение до 20k символов (~5k токенов) | При долгих звонках (>1 часа) полный транскрипт не влезет в Realtime instructions. Усекаем до последних 20k символов, сохраняя недавний контекст. Полный транскрипт используется для саммари (GPT-4o, 128k контекст) |

---

## Архитектура и структура

### Python Agent

```
agent/
├── agent.py              # Точка входа, WorkerOptions, entrypoint, dual-mode pipeline
├── stt_buffer.py         # STT-буфер: накопление транскрипта от Whisper
├── summary.py            # Генерация саммари (OpenAI Chat API)
├── api_client.py         # POST саммари в Rails API (с retry) + проверка host
├── requirements.txt
├── .env
└── README.md
```

### Rails (новые файлы)

```
app/
├── controllers/
│   └── api/
│       └── summaries_controller.rb
├── models/
│   └── call_summary.rb
└── jobs/
    └── deliver_summary_job.rb
```

### React (изменения в S01 компонентах)

```
app/javascript/
└── components/
    └── CustomControlBar.jsx     # + кнопка «AI Voice» toggle
```

### Зависимости (Python)

```
livekit-agents[openai,silero]~=1.0
livekit-plugins-openai~=1.0       # Whisper STT + Realtime
httpx~=0.27
openai~=1.0                       # Chat Completions для саммари
```

> **Два использования OpenAI:**
> 1. `livekit-plugins-openai` — Whisper STT (транскрипция) + Realtime (голосовой диалог)
> 2. `openai` — Chat Completions API для генерации саммари (GPT-4o)

---

## Модели данных / БД

### Изменения в rooms

> **Миграция `add_ai_enabled_to_rooms` перенесена в CLB-S02** (v3.4). Поле `rooms.ai_enabled` (boolean, default: true) создаётся и управляется в S02 через inline callback-кнопку. S03 только читает это поле.
>
> `ai_enabled: false` — приватный звонок без AI. Агент проверяет через GET /api/rooms/:room_name/info и не подключается.

### Таблица call_summaries (новая)

| Поле | Тип | Ограничения |
|------|-----|-------------|
| id | bigint | PK |
| room_id | bigint | FK → rooms, not null, **unique index** |
| summary_text | text | not null |
| transcript_text | text | nullable |
| created_at | datetime | |
| updated_at | datetime | |

**Валидации (CallSummary model):**
- `room_id`: presence, **uniqueness** (один саммари на комнату)
- `summary_text`: presence
- `belongs_to :room`

> **Unique constraint на room_id:** Предотвращает дубликаты при retry POST /api/summaries. Если agent retry попадает дважды — второй INSERT получит conflict. Rails controller использует `find_or_create_by` или `ON CONFLICT DO NOTHING`.

---

## Python Agent

### Поведение (двухрежимный pipeline)

1. Запускается как отдельный процесс (`systemd` на VPS, `python -m agent dev` локально)
2. Регистрируется в LiveKit как worker (default `agent_name="callsbot-ai"`; в production unit может быть `AGENT_NAME=` для auto-dispatch с `agentName: ""`)
3. При создании комнаты — LiveKit автоматически dispatch'ит агента
4. Агент проверяет наличие host_id через Rails API (`GET /api/rooms/:room_name/info`). Если нет хоста — отключается (анонимная комната из S01)
5. Агент подключается, **подписывается на аудио всех участников**
6. **Режим STT (по умолчанию):** Whisper STT транскрибирует аудио всех участников. Транскрипт накапливается в `SttBuffer`. Realtime session **не активна** — платим только за Whisper (~$0.006/мин)
   - Для финальных сегментов учитываются варианты event-type из разных SDK: `final`, `speech_final`, `recognition_final`, `final_transcript`, `SpeechEventType.FINAL_TRANSCRIPT`, enum-like `.name/.value`.
7. При получении data message `{"type": "set_ai_speaking", "enabled": true}` **от хоста** (проверка `room_admin|roomAdmin`, fallback: `identity.startswith("host_")` для SDK-вариантов без permissions):
   a. Запускается OpenAI Realtime session
   b. Накопленный STT-транскрипт инжектится в instructions как контекст
   c. Агент начинает отвечать голосом
8. При `{"type": "set_ai_speaking", "enabled": false}`:
   a. Извлекается `conversation_history` из Realtime session (ответы агента → SttBuffer)
   b. Realtime session закрывается (перестаём платить $0.06/мин)
   c. STT продолжает вести транскрипт
9. При завершении звонка (последний участник вышел → auto-end из S01, или комната удалена через DELETE):
   a. Собирает полный транскрипт: STT-буфер + Realtime conversation_history (если была)
   b. Если транскрипт не пустой — генерирует summary через GPT-4o (Chat Completions)
   c. POST summary в Rails API (с retry)

### Диаграмма режимов

```
                    ┌─────────────────────────────────────┐
                    │         Agent подключён              │
                    │                                      │
  ┌─────────────────▼──────────────────┐                   │
  │  STT Mode (Whisper)                │                   │
  │  - Аудио всех → Whisper → текст    │  host: enable AI  │
  │  - Транскрипт в SttBuffer         ├──────────────────►│
  │  - Realtime: OFF                   │                   │
  │  - Стоимость: ~$0.006/мин         │◄──────────────────┤
  └────────────────────────────────────┘  host: disable AI  │
                                                            │
                    ┌─────────────────────────────────────┐│
                    │  Realtime Mode                       ││
                    │  - Whisper STT продолжает работать   ││
                    │  - Realtime session активна          ││
                    │  - Агент отвечает голосом            ││
                    │  - Контекст: STT transcript injected ││
                    │  - Стоимость: ~$0.006 + $0.06/мин   ││
                    └─────────────────────────────────────┘│
                                                            │
  Завершение звонка ────────────────────────────────────────┘
  → STT buffer + Realtime history → GPT-4o → саммари → POST Rails
```

### System prompt агента (Realtime mode)

```
You are a helpful meeting assistant in a video call.
Your name is CallsBot AI.

Here is the conversation transcript so far:
{stt_transcript}

Now you are joining the voice conversation. Rules:
- Answer questions helpfully and concisely
- Keep responses brief — this is a voice conversation
- If you hear a question directed at you, respond
- Do not interrupt or interject unless asked
- You have context of the entire meeting from the transcript above
```

### Структура agent.py (PSEUDOCODE — final version after PoC)

> **Warning:** This code is pseudocode. The STT subscription pattern and Realtime session lifecycle are not verified. PoC will determine the actual API. Do not implement directly — use as behavioral specification only.

```python
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli
from livekit.agents.voice import AgentSession
from livekit.plugins import openai as lk_openai, silero
from stt_buffer import SttBuffer
from summary import generate_summary
from api_client import post_summary, check_room_info
import json
import os

INTERNAL_SECRET = os.environ["INTERNAL_SECRET"]
RAILS_API_URL = os.environ["RAILS_API_URL"]

SYSTEM_PROMPT_TEMPLATE = """You are a helpful meeting assistant in a video call.
Your name is CallsBot AI.

Here is the conversation transcript so far:
{transcript}

Now you are joining the voice conversation. Rules:
- Answer questions helpfully and concisely
- Keep responses brief — this is a voice conversation
- Do not interrupt or interject unless asked
"""


async def entrypoint(ctx: JobContext):
    await ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)

    # Проверить: есть ли хост и включён ли AI. Анонимные (S01) и приватные — пропускаем
    room_info = await check_room_info(
        room_name=ctx.room.name, api_url=RAILS_API_URL, secret=INTERNAL_SECRET
    )
    if not room_info.get("has_host") or not room_info.get("ai_enabled", True):
        return  # Анонимная или приватная комната — агент не нужен

    # === STT Mode (всегда активен) ===
    stt_buffer = SttBuffer()

    # Whisper STT — транскрибирует аудио всех участников
    # livekit-agents подписывает STT на все аудио-треки
    stt = lk_openai.STT(model="whisper-1")

    # TODO: верифицировать точный API подписки STT на room audio
    # Примерный паттерн:
    # stt_stream = stt.stream()
    # подписка на audio tracks всех участников → stt_stream
    # stt events → stt_buffer.append(text, speaker)

    # === Realtime Mode (по запросу хоста) ===
    realtime_session = None  # Создаётся при включении speaking

    async def start_realtime():
        nonlocal realtime_session
        try:
            transcript = stt_buffer.get_transcript(max_chars=20000)
            instructions = SYSTEM_PROMPT_TEMPLATE.format(transcript=transcript)

            realtime_session = AgentSession(
                llm=lk_openai.realtime.RealtimeModel(
                    voice="alloy",
                    temperature=0.8,
                    instructions=instructions,
                ),
                vad=silero.VAD.load(),
            )
            realtime_session.start(ctx.room, participant=None)
        except Exception as e:
            logger.error(f"Failed to start Realtime session: {e}")
            realtime_session = None
            # Notify UI that AI failed to start
            await ctx.room.local_participant.publish_data(
                json.dumps({
                    "type": "ai_speaking_state",
                    "enabled": False,
                    "error": "AI unavailable, please try again later"
                }).encode()
            )
            return False
        return True

    async def stop_realtime():
        nonlocal realtime_session
        if realtime_session:
            # TODO (PoC): verify API for graceful close and getting history
            # Извлечь conversation_history (ответы агента) и добавить в SttBuffer,
            # чтобы ответы AI попали в итоговый саммари
            # Примерный паттерн:
            # history = realtime_session.conversation_history or []
            # for item in history:
            #     if item.role == "assistant":
            #         stt_buffer.append(item.text, speaker="CallsBot AI")
            realtime_session = None

    # Слушаем data messages для toggle speaking (только от хоста)
    @ctx.room.on("data_received")
    async def on_data(data: bytes, participant, kind):
        # Проверяем: отправитель — хост
        if not participant:
            return
        is_admin = bool(
            getattr(getattr(participant, "permissions", None), "room_admin", False)
            or getattr(getattr(participant, "permissions", None), "roomAdmin", False)
        )
        if not is_admin and not str(getattr(participant, "identity", "")).startswith("host_"):
            return

        try:
            msg = json.loads(data.decode())
            if msg.get("type") == "set_ai_speaking":
                enabled = msg.get("enabled", False)
                if enabled and realtime_session is None:
                    success = await start_realtime()
                    if not success:
                        return  # Error already sent to UI by start_realtime
                elif not enabled and realtime_session is not None:
                    await stop_realtime()

                # Confirm state to all participants (sent AFTER successful start/stop)
                await ctx.room.local_participant.publish_data(
                    json.dumps({
                        "type": "ai_speaking_state",
                        "enabled": enabled
                    }).encode()
                )
        except (json.JSONDecodeError, AttributeError):
            pass

    # При завершении — сгенерировать и отправить summary (60 сек timeout)
    @ctx.on("shutdown")
    async def on_shutdown():
        # Если Realtime ещё активна — закрыть и извлечь history
        if realtime_session is not None:
            await stop_realtime()

        # Собрать полный транскрипт: STT + Realtime history (уже добавлена в SttBuffer через stop_realtime)
        full_transcript = stt_buffer.get_transcript()
        if not full_transcript.strip():
            return  # Пустой звонок — нет саммари

        summary_text = await generate_summary(full_transcript)
        if summary_text:
            await post_summary(
                room_name=ctx.room.name,
                summary_text=summary_text,
                transcript_text=full_transcript,
                api_url=RAILS_API_URL,
                secret=INTERNAL_SECRET,
            )


if __name__ == "__main__":
    cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint))
```

> **Disclaimer:** API `livekit-agents` активно развивается. Точные имена методов и паттерн подписки STT на room audio **требуют верификации в PoC**. Ключевые вопросы для PoC:
> 1. Как подписать Whisper STT на аудио всех участников (не через AgentSession)
> 2. Получает ли STT speaker identification (кто говорит)
> 3. Можно ли динамически создавать/уничтожать AgentSession (Realtime) в рамках одного entrypoint
> 4. Формат `conversation_history` в report — содержит ли он STT-транскрипт или только Realtime turns

### stt_buffer.py — накопление транскрипта

```python
from dataclasses import dataclass, field
from datetime import datetime


@dataclass
class SttSegment:
    speaker: str  # participant identity
    text: str
    timestamp: datetime


class SttBuffer:
    """Buffer for STT transcription segments (asyncio-safe, single-threaded)."""

    def __init__(self):
        self._segments: list[SttSegment] = []

    def append(self, text: str, speaker: str = "unknown"):
        if text.strip():
            self._segments.append(SttSegment(
                speaker=speaker,
                text=text.strip(),
                timestamp=datetime.now(),
            ))

    def get_transcript(self, max_chars: int = 0) -> str:
        """Format transcript for summary generation or Realtime injection.

        Args:
            max_chars: If > 0, truncate to last N characters (keeps recent context).
                       Used for Realtime instructions injection to stay within token limits.
                       For summary generation, pass 0 (no limit) to include full transcript.
        """
        full = "\n".join(
            f"[{seg.speaker}]: {seg.text}"
            for seg in self._segments
        )
        if max_chars > 0 and len(full) > max_chars:
            truncated = full[-max_chars:]
            # Cut at first newline to avoid partial lines
            first_nl = truncated.find("\n")
            if first_nl > 0:
                truncated = truncated[first_nl + 1:]
            return f"[...transcript truncated, showing last ~{max_chars} chars...]\n{truncated}"
        return full

    def is_empty(self) -> bool:
        return len(self._segments) == 0
```

### summary.py — генерация саммари

```python
import openai

client = openai.AsyncOpenAI()

async def generate_summary(transcript: str) -> str | None:
    """Generate meeting summary from STT transcript using GPT-4o."""
    if not transcript or not transcript.strip():
        return None

    response = await client.chat.completions.create(
        model="gpt-4o",
        messages=[
            {
                "role": "system",
                "content": (
                    "Summarize this meeting concisely in the language the participants spoke. "
                    "Include: key topics discussed, decisions made, action items. "
                    "Keep it under 500 words. "
                    "Note: for non-Latin languages (Cyrillic, CJK), budget may need more tokens. "
                    "The transcript format is [speaker]: text."
                ),
            },
            {"role": "user", "content": transcript},
        ],
        temperature=0.3,
        max_tokens=1500,
    )
    return response.choices[0].message.content
```

> Использует `openai >= 1.0` API: `client.chat.completions.create`.
> Принимает текстовый транскрипт (из SttBuffer), а не conversation_history объект.

### api_client.py — отправка саммари и проверка хоста

```python
import httpx
import logging
import asyncio

logger = logging.getLogger(__name__)

MAX_RETRIES = 3
RETRY_BASE_DELAY = 1  # seconds


async def check_room_info(room_name: str, api_url: str, secret: str) -> dict:
    """Check room info: has_host and ai_enabled. Skip anonymous (S01) and private rooms.

    Retries 3 times with exponential backoff to handle temporary Rails unavailability
    (e.g., during deploy). Without retry, agent permanently leaves a valid room.
    """
    async with httpx.AsyncClient(timeout=10.0) as client:
        for attempt in range(3):
            try:
                response = await client.get(
                    f"{api_url}/api/rooms/{room_name}/info",
                    headers={"X-Internal-Secret": secret},
                )
                if response.status_code == 200:
                    return response.json()
                logger.warning(f"check_room_info {room_name}: HTTP {response.status_code}")
            except httpx.HTTPError as e:
                logger.warning(f"check_room_info {room_name} attempt {attempt + 1}: {e}")
            if attempt < 2:
                await asyncio.sleep(1 * (2 ** attempt))  # 1s, 2s
    logger.error(f"check_room_info {room_name} failed after 3 attempts, skipping room")
    return {"has_host": False, "ai_enabled": False}


async def post_summary(room_name: str, summary_text: str, transcript_text: str, api_url: str, secret: str):
    """POST summary + transcript to Rails API with application-level retry (exponential backoff).

    Retries on both connection errors AND 5xx responses.
    httpx transport retries only handle connection-level errors,
    so we add manual retry for HTTP 5xx responses.
    """
    async with httpx.AsyncClient(timeout=30.0) as client:
        for attempt in range(MAX_RETRIES):
            try:
                response = await client.post(
                    f"{api_url}/api/summaries",
                    json={"room_name": room_name, "summary_text": summary_text, "transcript_text": transcript_text},
                    headers={"X-Internal-Secret": secret},
                )
                response.raise_for_status()
                return  # Success
            except (httpx.HTTPStatusError, httpx.ConnectError, httpx.TimeoutException) as e:
                if attempt < MAX_RETRIES - 1:
                    delay = RETRY_BASE_DELAY * (2 ** attempt)  # 1s, 2s, 4s
                    logger.warning(f"POST summary attempt {attempt + 1} failed: {e}. Retrying in {delay}s")
                    await asyncio.sleep(delay)
                else:
                    logger.error(f"POST summary failed after {MAX_RETRIES} attempts: {e}")
                    raise
```

> **Application-level retry:** `httpx` transport `retries` ретраит только connection-level ошибки. Для 5xx ответов от Rails нужен ручной retry с exponential backoff (1s, 2s, 4s). Общее время retry: ~7 сек — укладывается в 60-секундный shutdown timeout.
> POST /api/summaries на Rails-стороне использует `find_or_create_by(room_id:)` — unique constraint предотвращает дубликаты при retry.

---

## UI: кнопка AI Voice (React)

### Изменения в CustomControlBar (из CLB-S01)

**Button rendered only for host, and only when AI is enabled for the room.** Host is determined by `isHost` prop, which flows through the React chain (see CLB-S02, "How `isHost` flows through React"):
1. URL `?hs=` → POST /api/token body → response `is_host: true, ai_enabled: true` → RoomApp state
2. RoomApp → VideoRoom → CustomControlBar → AiVoiceToggle (isHost, aiEnabled props)

> **ai_enabled в token response:** POST /api/token должен возвращать `ai_enabled` (из `room.ai_enabled`). Если `ai_enabled: false` (приватный звонок) — `AiVoiceToggle` не рендерится. Это предотвращает зависание UI-кнопки, когда агент не подключён к комнате.

```jsx
import { useRoomContext } from "@livekit/components-react";
import { DataPacket_Kind } from "livekit-client";
import { useState, useEffect } from "react";

function AiVoiceToggle({ isHost, aiEnabled = true }) {
  const room = useRoomContext();
  const [aiSpeaking, setAiSpeaking] = useState(false);

  const [aiPending, setAiPending] = useState(false);

  // Если AI отключён для комнаты — не рендерим ничего
  if (!aiEnabled) return null;

  // Все участники слушают состояние AI (для индикатора)
  useEffect(() => {
    const handler = (data, participant) => {
      try {
        const msg = JSON.parse(new TextDecoder().decode(data));
        if (msg.type === "ai_speaking_state") {
          setAiSpeaking(msg.enabled);
          setAiPending(false);
          if (msg.error) {
            console.error("AI agent error:", msg.error);
          }
        }
      } catch {}
    };
    room.on("dataReceived", handler);
    return () => room.off("dataReceived", handler);
  }, [room]);

  // Только хост может управлять
  if (!isHost) {
    // Гости видят только индикатор (без кнопки)
    return aiSpeaking ? <span className="ai-indicator">🤖 AI Active</span> : null;
  }

  function setAiEnabled(enabled) {
    setAiPending(true);
    const encoder = new TextEncoder();
    room.localParticipant.publishData(
      encoder.encode(JSON.stringify({ type: "set_ai_speaking", enabled })),
      { kind: DataPacket_Kind.RELIABLE }
    );
    // Timeout: если агент не ответил за 5 сек — сбросить pending
    setTimeout(() => setAiPending((prev) => {
      if (prev) console.warn("AI agent did not respond");
      return false;
    }), 5000);
  }

  return (
    <button
      className={`ai-toggle ${aiSpeaking ? "active" : ""}`}
      onClick={() => setAiEnabled(!aiSpeaking)}
      disabled={aiPending}
    >
      {aiPending ? "🤖 ..." : aiSpeaking ? "🤖 AI On" : "🤖 AI Off"}
    </button>
  );
}
```

> **Explicit enable/disable** вместо toggle: `{type: "set_ai_speaking", enabled: true/false}`. Предотвращает race condition при двойном нажатии. Агент устанавливает точное состояние, а не переключает.

> **Индикатор для гостей:** Все участники видят `ai_speaking_state` data message и знают, что AI активен. Но только хост видит кнопку управления.

> **Production update (2026-03-08):** первый клик хоста в `connecting/reconnecting` не игнорируется. UI ставит pending, кладёт target-state в очередь и публикует `set_ai_speaking` автоматически после `ConnectionState.Connected` (connect-timeout 15s, затем pending reset).

Добавляется в `CustomControlBar` рядом с Mic/Camera/Leave.

---

## Rails API

### GET /api/rooms/:room_name/info (JSON, internal)

**Аутентификация:** Header `X-Internal-Secret` == `ENV["INTERNAL_SECRET"]`.

**Назначение:** Агент проверяет, есть ли хост у комнаты и включён ли AI. Анонимные комнаты (S01, без host_id) или комнаты с `ai_enabled: false` — агент не подключается.

**Response 200:**
```json
{ "has_host": true, "ai_enabled": true, "room_name": "room_abc123" }
```

---

## Rails API для приёма саммари

### POST /api/summaries

**Аутентификация:** Header `X-Internal-Secret` == `ENV["INTERNAL_SECRET"]`.

**Request body:**
```json
{
  "room_name": "room_abc123",
  "summary_text": "Meeting discussed Q1 goals...",
  "transcript_text": "[guest_abc]: Let's discuss Q1...\n[guest_xyz]: Sure, I think..."
}
```

**Логика:**
1. Проверить X-Internal-Secret → 401 если не совпадает
2. Найти Room по room_name → 404 если не найден
3. Idempotent upsert:
   ```ruby
   summary = CallSummary.find_or_create_by!(room_id: room.id) do |s|
     s.summary_text = params[:summary_text]
     s.transcript_text = params[:transcript_text]
   end
   rescue ActiveRecord::RecordNotUnique
     summary = CallSummary.find_by!(room_id: room.id)
   ```
4. Если новая запись (`summary.previously_new_record?`) — `DeliverSummaryJob.perform_later(summary.id)`
5. Вернуть 201 (новая) или 200 (уже существовала)

**Response 201:**
```json
{ "id": 1, "status": "queued" }
```

**Response 401:**
```json
{ "error": "Unauthorized" }
```

**Response 404:**
```json
{ "error": "Room not found" }
```

---

## Background Jobs

### DeliverSummaryJob

**Логика:**
1. Найти CallSummary → Room → host (User через host_id)
2. Если у хоста есть `telegram_id` → отправить через TelegramBotService
3. Если нет хоста → логировать, пропустить (не должно происходить — агент не подключается к анонимным комнатам, но на всякий случай)

**Сообщение:**
```
📝 Meeting Summary: {room.topic || "Call"}

{summary_text}
```

---

## Авторизация и безопасность

| Контекст | Механизм |
|----------|----------|
| Agent → LiveKit | LIVEKIT_API_KEY + LIVEKIT_API_SECRET |
| Agent → Rails API | X-Internal-Secret header |
| Agent → OpenAI | OPENAI_API_KEY (Whisper STT + Realtime + Chat Completions) |
| Client → Agent (data msg) | **Только хост** может управлять AI speaking. Агент проверяет `test-token|roomAdmin`; fallback: identity `host_*` |
| Agent → anonymous rooms | Агент проверяет host через GET /api/rooms/:room_name/info. Без хоста — не подключается |

### ENV-переменные (Python agent)

```bash
LIVEKIT_URL=wss://calls.callsbot.com
LIVEKIT_API_KEY=...
LIVEKIT_API_SECRET=...
OPENAI_API_KEY=...
RAILS_API_URL=https://callsbot.com
INTERNAL_SECRET=...
```

---

## Тест-план

### Unit-тесты (Python)

| Что тестируем | Описание |
|---------------|----------|
| `SttBuffer` | append → get_transcript, empty buffer → is_empty |
| `generate_summary` | Mock OpenAI, проверить: пустой транскрипт → None, нормальный → текст |
| `post_summary` | Mock httpx, проверить: success, retry при 500, 401 |
| `check_room_has_host` | Mock httpx, проверить: has_host=true/false, API недоступен → False |
| Data message parsing | Корректный JSON от хоста → enable/disable, от гостя → игнор, невалидный → игнор |

### Unit-тесты (Rails)

| Что тестируем | Описание |
|---------------|----------|
| `CallSummary` model | Валидации (room_id presence/uniqueness, summary_text presence) |
| `Api::SummariesController` | POST: valid → 201, duplicate room_id → 200, invalid secret → 401, no room → 404 |
| `Api::RoomsController#info` | GET: room с host → has_host:true, без host → has_host:false, invalid secret → 401 |
| `DeliverSummaryJob` | Summary с хостом → TG message, без хоста → skip |

### Интеграционные тесты

| Сценарий | Шаги |
|----------|------|
| Full flow | Agent POST → CallSummary created → Job enqueued → TG message sent |
| Duplicate summary | Agent POST twice → only one CallSummary, one TG message |
| Empty call | Empty STT buffer → no summary POST |
| Retry | Rails returns 500 → agent retries → success on 2nd attempt |
| Anonymous room | Agent checks host → has_host:false → agent disconnects |

### Ручное тестирование

| Сценарий | Как проверить |
|----------|---------------|
| Agent joins TG room | Создать комнату через /call → увидеть «CallsBot AI» в участниках |
| Agent skips web room | Создать комнату через веб-форму → агент НЕ появляется |
| Host-only toggle | Хост видит кнопку «AI Voice», гость — только индикатор |
| STT → Realtime context | Поговорить 5 мин → включить AI → спросить «о чём мы говорили?» → агент знает контекст |
| AI Voice on | Хост включает AI → задать вопрос → агент отвечает голосом |
| AI Voice off | Хост выключает AI → агент замолкает, STT продолжает |
| Summary | Поговорить 2 мин → завершить → получить саммари в TG |
| Empty room | Никто не говорил → нет саммари |
| OpenAI down | Отключить OPENAI_API_KEY → включить speaking → ошибка в UI |

---

## Риски и ограничения

| Риск | Уровень | Митигация |
|------|---------|-----------|
| **Стоимость (двухрежимный)** | Средний | STT: ~$0.006/мин **на участника** (каждый аудио-трек отдельно). 5 участников × 30 мин = 150 мин → ~$0.90 STT. Realtime: ~$0.06/мин (только когда speaking ON). 30-мин звонок с 5 участниками и 5 мин speaking ≈ $1.20 + $0.10 саммари. 10 звонков/день ≈ $13/день ≈ $390/мес |
| **SDK drift после PoC** | Высокий | PoC пройден, но `livekit-agents` API меняется между релизами. Нужны pinned версии + compat-guards в runtime (RealtimeModel/AgentSession signatures, STT final-event variants, host-auth fallback). |
| 60-секундный cleanup timeout | Средний | Shutdown callback имеет 60 сек. Саммари генерируется из текстового транскрипта (быстрее, чем из аудио). `max_tokens=1500` — укладывается в timeout |
| livekit-agents API нестабилен | Средний | API активно развивается. Зафиксировать версию. PoC верифицирует конкретные методы |
| Rails лежит при отправке саммари | Низкий | httpx retry (3 попытки). Unique constraint — дубликаты невозможны. Если все retry неудачны — саммари потеряно |
| Агент в приватных звонках | Низкий | Агент слушает (STT), но молчит по умолчанию. Только хост может включить speaking. Для полной приватности — backlog: флаг «без агента» при создании комнаты |
| OpenAI API недоступен при начале speaking | Низкий | start_realtime() в try/except. При ошибке — data message `ai_speaking_state: {enabled: false, error: "AI unavailable"}`. Хост видит ошибку в UI |
| Агент crash mid-call → транскрипт потерян | Средний | SttBuffer в памяти, не персистится. При crash — саммари не будет. Для v2: периодический flush transcript в Redis/file |
| Агент не запущен / ack не приходит | Низкий | UI pending timeout 5s; для клика до подключения — queue + connect-timeout 15s. После timeout pending сбрасывается, warn в консоль |

---

## PoC (обязательно перед full implementation)

Отдельная задача **CLB-T020** (исторически: `CLB-T_POC_AI`) — валидация двухрежимного pipeline:

- [x] Whisper STT через livekit-agents: подписка на room audio, получение текста
- [x] Speaker identification: определение, кто из участников говорит
- [x] Динамическое создание AgentSession (Realtime) в рамках одного entrypoint
- [x] Инжект текстового контекста в Realtime instructions
- [x] Graceful close Realtime session и возврат в STT-only mode

**Результат PoC определяет финальную архитектуру agent.py.**

> **Приоритет:** PoC — первая задача при декомпозиции S03. Выполняется ДО любых Rails-задач S03 (миграции, API endpoints). Если PoC провалится — архитектура agent.py пересматривается на основе фактических возможностей SDK.

---

## Декомпозиция S03 (таски)

| Задача | Файл | Кратко | Статус |
|--------|------|--------|--------|
| CLB-T020 | [CLB-T020_s03_poc_ai_pipeline_done.md](../3.%20tasks/Done/S03/CLB-T020_s03_poc_ai_pipeline_done.md) | PoC AI pipeline (Whisper STT + Realtime lifecycle validation) | ✅ done (2026-03-05) |
| CLB-T021 | [CLB-T021_s03_call_summaries_migration_done.md](../3.%20tasks/Done/S03/CLB-T021_s03_call_summaries_migration_done.md) | Миграция `call_summaries` + модель `CallSummary` | ✅ done (2026-03-05) |
| CLB-T022 | [CLB-T022_s03_rooms_info_endpoint_done.md](../3.%20tasks/Done/S03/CLB-T022_s03_rooms_info_endpoint_done.md) | `GET /api/rooms/:room_name/info` + `authenticate_internal!` | ✅ done (2026-03-05) |
| CLB-T023 | [CLB-T023_s03_summaries_controller_done.md](../3.%20tasks/Done/S03/CLB-T023_s03_summaries_controller_done.md) | `POST /api/summaries` (idempotent upsert) | ✅ done (2026-03-05) |
| CLB-T024 | [CLB-T024_s03_deliver_summary_job_done.md](../3.%20tasks/Done/S03/CLB-T024_s03_deliver_summary_job_done.md) | `DeliverSummaryJob` в Telegram | ✅ done (2026-03-05) |
| CLB-T025 | [CLB-T025_s03_python_agent_stt_done.md](../3.%20tasks/Done/S03/CLB-T025_s03_python_agent_stt_done.md) | Python Agent STT pipeline | ✅ done (2026-03-05) |
| CLB-T026 | [CLB-T026_s03_python_agent_realtime_done.md](../3.%20tasks/Done/S03/CLB-T026_s03_python_agent_realtime_done.md) | Python Agent Realtime mode + speaking toggle | ✅ done (2026-03-05) |
| CLB-T027 | [CLB-T027_s03_python_agent_summary_done.md](../3.%20tasks/Done/S03/CLB-T027_s03_python_agent_summary_done.md) | Генерация саммари + POST в Rails (retry) | ✅ done (2026-03-05) |
| CLB-T028 | [CLB-T028_s03_ai_voice_toggle_ui_done.md](../3.%20tasks/Done/S03/CLB-T028_s03_ai_voice_toggle_ui_done.md) | React UI: кнопка AI Voice (host-only) | ✅ done (2026-03-05) |
| CLB-T029 | [CLB-T029_s03_integration_tests_done.md](../3.%20tasks/Done/S03/CLB-T029_s03_integration_tests_done.md) | Интеграционные тесты S03 (Rails + Python full flow) | ✅ done (2026-03-05) |

---

## Acceptance Criteria / DoD

- [x] **PoC пройден** (первая задача S03!) — двухрежимный pipeline работает
- [x] Миграция call_summaries с unique index на room_id, полем transcript_text, модель с валидациями
- [x] GET /api/rooms/:room_name/info — проверка наличия хоста и флага ai_enabled (internal API)
- [x] Агент НЕ подключается к анонимным комнатам (без host_id) и комнатам с ai_enabled=false
- [x] **STT Mode:** Whisper STT транскрибирует аудио всех участников в SttBuffer
- [x] Агент молчит по умолчанию (Realtime session не запущена)
- [x] Data message `set_ai_speaking` **от хоста** → запуск/остановка Realtime session
- [x] Агент проверяет host-authority перед toggle: `test-token|roomAdmin`, fallback identity `host_*`
- [x] **Realtime Mode:** при включении speaking — STT-транскрипт инжектится как контекст
- [x] Агент отвечает голосом через OpenAI Realtime (когда speaking enabled)
- [x] При выключении speaking — `conversation_history` (ответы агента) извлекается и добавляется в SttBuffer
- [x] При выключении speaking — Realtime session закрывается, STT продолжает
- [x] При завершении — STT buffer (включая Realtime history) → саммари через GPT-4o
- [x] При завершении — полный транскрипт сохраняется в `call_summaries.transcript_text`
- [x] Саммари не генерируется для пустых звонков (пустой транскрипт)
- [x] `post_summary` отправляет и summary_text, и transcript_text
- [x] `post_summary` с application-level retry (3 попытки, exponential backoff, ретраит 5xx)
- [x] POST /api/summaries: idempotent (find_or_create_by, unique constraint)
- [x] DeliverSummaryJob: отправка саммари хосту в Telegram
- [x] React: кнопка «AI Voice» **только для хоста** и только если `ai_enabled: true`
- [x] React: `ai_enabled` передаётся из POST /api/token response → AiVoiceToggle prop
- [x] React: если `ai_enabled: false` — кнопка и индикатор не рендерятся
- [x] React: гости видят индикатор «AI Active» (без кнопки)
- [x] React: explicit enable/disable вместо toggle
- [x] React: UI отражает состояние по подтверждению от агента
- [ ] Agent запускается через `python -m agent dev` локально
- [x] Systemd unit файл для продакшена — вынесен в `ops/systemd/`
- [x] Использует `openai >= 1.0` API
- [x] SttBuffer.get_transcript(max_chars=20000) для Realtime injection (полный — для саммари)

---

## Зависимости и порядок

- **Зависит от:** CLB-S01 (Room model, LivekitService, React UI + CustomControlBar), CLB-S02 (TelegramBotService, User с telegram_id, host_id)
- **Блокирует:** ничего

---

## Связанные документы

- Архитектура: [CLB-architecture.md](../CLB-architecture.md)
- SDK Reference: [sdk_reference.md](../5.%20unsorted/sdk_reference.md) (секции 2, 4)
- Ревью: [specs_review.md](../5.%20unsorted/specs_review.md) (P13-P19)
- LiveKit Agents docs: https://docs.livekit.io/agents/
- OpenAI Python SDK migration: https://github.com/openai/openai-python/blob/main/MIGRATION.md
