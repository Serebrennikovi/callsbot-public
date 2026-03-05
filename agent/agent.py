"""CallsBot AI agent entrypoint (STT + Realtime speaking mode)."""

from __future__ import annotations

import asyncio
import inspect
import json
import logging
import os
from typing import Any, Awaitable, Callable, Dict, Iterable, List, Optional

from livekit import rtc
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli
from livekit.agents.voice import AgentSession
from livekit.plugins import openai as lk_openai
from livekit.plugins import silero

from .api_client import check_room_info, post_summary
from .stt_buffer import SttBuffer
from .summary import generate_summary

LOGGER = logging.getLogger("callsbot.agent")

AGENT_NAME = "callsbot-ai"
AI_UNAVAILABLE_MESSAGE = "AI unavailable, please try again later"
SHUTDOWN_TIMEOUT_SECONDS = 60

SYSTEM_PROMPT_TEMPLATE = """You are a helpful meeting assistant in a video call.
Your name is CallsBot AI.

Here is the conversation transcript so far:
{stt_transcript}

Now you are joining the voice conversation. Rules:
- Answer questions helpfully and concisely
- Keep responses brief - this is a voice conversation
- If you hear a question directed at you, respond
- Do not interrupt or interject unless asked
- You have context of the entire meeting from the transcript above
"""


def _maybe_await(result: Any) -> Awaitable[Any]:
    if inspect.isawaitable(result):
        return result
    loop = asyncio.get_running_loop()
    future = loop.create_future()
    future.set_result(result)
    return future


def _register_event(target: Any, event_name: str, handler: Callable[..., Any]) -> None:
    """Register event handler for callback- and decorator-style SDKs."""

    on_method = getattr(target, "on", None)
    if not callable(on_method):
        raise RuntimeError("Object does not support .on(event, handler)")
    try:
        on_method(event_name, handler)
        return
    except TypeError:
        decorator = on_method(event_name)
        decorator(handler)


def _safe_get(mapping_or_obj: Any, key: str, default: Any = None) -> Any:
    if mapping_or_obj is None:
        return default
    if isinstance(mapping_or_obj, dict):
        return mapping_or_obj.get(key, default)
    return getattr(mapping_or_obj, key, default)


def _participant_identity(participant: Any) -> str:
    return str(_safe_get(participant, "identity", "unknown"))


def _extract_data_event(
    args: Iterable[Any], kwargs: Dict[str, Any]
) -> Dict[str, Optional[Any]]:
    """Normalize data_received event payload across SDK variants."""

    packet = kwargs.get("packet")
    if packet is not None:
        return {
            "payload": _safe_get(packet, "data"),
            "participant": _safe_get(packet, "participant"),
            "topic": _safe_get(packet, "topic"),
        }

    if args:
        if isinstance(args[0], (bytes, bytearray)):
            return {
                "payload": args[0],
                "participant": args[1] if len(args) > 1 else kwargs.get("participant"),
                "topic": kwargs.get("topic"),
            }

        first = args[0]
        payload = _safe_get(first, "data")
        participant = _safe_get(first, "participant")
        topic = _safe_get(first, "topic")
        if payload is not None:
            return {"payload": payload, "participant": participant, "topic": topic}

    return {
        "payload": kwargs.get("data") or kwargs.get("payload"),
        "participant": kwargs.get("participant"),
        "topic": kwargs.get("topic"),
    }


def _is_room_admin(participant: Any) -> bool:
    permissions = _safe_get(participant, "permissions")
    return bool(
        _safe_get(permissions, "room_admin") or _safe_get(permissions, "roomAdmin")
    )


def _extract_stt_text(event: Any) -> Optional[str]:
    text = _safe_get(event, "text")
    if isinstance(text, str) and text.strip():
        return text.strip()

    alternatives = _safe_get(event, "alternatives") or []
    if alternatives:
        alternative_text = _safe_get(alternatives[0], "text")
        if isinstance(alternative_text, str) and alternative_text.strip():
            return alternative_text.strip()

    if isinstance(event, dict):
        value = event.get("text")
        if isinstance(value, str) and value.strip():
            return value.strip()

    return None


def _is_final_stt_event(event: Any) -> bool:
    event_type = str(_safe_get(event, "type", "")).lower()
    if event_type in ("final", "speech_final", "recognition_final"):
        return True

    is_final = _safe_get(event, "is_final")
    if isinstance(is_final, bool):
        return is_final

    return _extract_stt_text(event) is not None


def _extract_assistant_history_lines(history: Any) -> List[str]:
    lines: List[str] = []
    if history is None:
        return lines

    if isinstance(history, list):
        for item in history:
            role = str(_safe_get(item, "role", "")).lower()
            if role != "assistant":
                continue

            content = _safe_get(item, "text") or _safe_get(item, "content")
            if isinstance(content, str) and content.strip():
                lines.append(content.strip())
                continue

            if isinstance(content, list):
                joined: List[str] = []
                for block in content:
                    value = _safe_get(block, "text")
                    if isinstance(value, str) and value.strip():
                        joined.append(value.strip())
                if joined:
                    lines.append(" ".join(joined))

    return lines


class CallsBotAgent:
    def __init__(self, ctx: JobContext) -> None:
        self.ctx = ctx
        self.stt_buffer = SttBuffer()
        self.stt = lk_openai.STT(model=os.getenv("STT_MODEL", "whisper-1"))
        self.realtime_session: Optional[AgentSession] = None
        self._audio_tasks: List[asyncio.Task[Any]] = []
        self._realtime_lock: Optional[asyncio.Lock] = None
        self._running = True

    async def start(self) -> bool:
        await self.ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)

        api_url = os.getenv("RAILS_API_URL", "http://127.0.0.1:3000")
        internal_secret = os.getenv("INTERNAL_SECRET", "")
        room_info = await check_room_info(
            room_name=self.ctx.room.name,
            api_url=api_url,
            secret=internal_secret,
        )

        if not room_info.get("has_host"):
            LOGGER.info("Skipping room=%s (anonymous room without host)", self.ctx.room.name)
            self._running = False
            return False

        if not room_info.get("ai_enabled", True):
            LOGGER.info("Skipping room=%s (AI disabled for room)", self.ctx.room.name)
            self._running = False
            return False

        _register_event(self.ctx.room, "track_subscribed", self._on_track_subscribed)
        _register_event(self.ctx.room, "data_received", self._on_data_received)
        _register_event(self.ctx, "shutdown", self._on_shutdown)
        LOGGER.info("Agent connected to room=%s (STT-only mode)", self.ctx.room.name)
        return True

    async def wait(self) -> None:
        while self._running:
            await asyncio.sleep(0.25)

    async def _on_shutdown(self, *_: Any, **__: Any) -> None:
        self._running = False
        try:
            await asyncio.wait_for(
                self._run_shutdown_summary_pipeline(),
                timeout=SHUTDOWN_TIMEOUT_SECONDS,
            )
        except asyncio.TimeoutError:
            LOGGER.error(
                "Shutdown callback timed out after %ss for room=%s",
                SHUTDOWN_TIMEOUT_SECONDS,
                self.ctx.room.name,
            )
        except Exception as error:
            LOGGER.exception(
                "Shutdown callback failed for room=%s: %s",
                self.ctx.room.name,
                error,
            )

    async def _run_shutdown_summary_pipeline(self) -> None:
        if self.realtime_session is not None:
            await self.stop_realtime()

        for task in list(self._audio_tasks):
            task.cancel()
        await asyncio.gather(*self._audio_tasks, return_exceptions=True)

        full_transcript = self.stt_buffer.get_transcript(max_chars=0).strip()
        if not full_transcript:
            LOGGER.info(
                "Skipping summary generation for room=%s (empty transcript)",
                self.ctx.room.name,
            )
            return

        summary_text = await generate_summary(full_transcript)
        if not summary_text:
            LOGGER.info(
                "Skipping summary delivery for room=%s (summary empty)",
                self.ctx.room.name,
            )
            return

        await post_summary(
            room_name=self.ctx.room.name,
            summary_text=summary_text,
            transcript_text=full_transcript,
            api_url=os.getenv("RAILS_API_URL", "http://127.0.0.1:3000"),
            secret=os.getenv("INTERNAL_SECRET", ""),
        )
        LOGGER.info("Summary posted to Rails API for room=%s", self.ctx.room.name)

    async def _on_track_subscribed(self, *args: Any, **kwargs: Any) -> None:
        track = kwargs.get("track")
        participant = kwargs.get("participant")

        if track is None and args:
            track = args[0]
            if len(args) >= 3:
                participant = args[2]
            elif len(args) >= 2:
                participant = args[1]

        if track is None:
            return

        kind = _safe_get(track, "kind")
        audio_kind = getattr(rtc.TrackKind, "KIND_AUDIO", None)
        if audio_kind is not None and kind not in (audio_kind, "audio", "AUDIO"):
            return

        speaker = _participant_identity(participant)
        task = asyncio.create_task(self._consume_track(track=track, speaker=speaker))
        self._audio_tasks.append(task)
        task.add_done_callback(
            lambda completed: self._audio_tasks.remove(completed)
            if completed in self._audio_tasks
            else None
        )
        LOGGER.info("STT subscribed to participant=%s", speaker)

    async def _consume_track(self, track: Any, speaker: str) -> None:
        stream = self.stt.stream()
        audio_stream = rtc.AudioStream(track)
        reader_task: Optional[asyncio.Task[Any]] = None

        try:
            async def push_frame(frame: Any) -> None:
                for method_name in ("push_frame", "push_audio", "write"):
                    method = getattr(stream, method_name, None)
                    if callable(method):
                        await _maybe_await(method(frame))
                        return
                raise RuntimeError("Unsupported STT stream API: no push method found")

            async def read_stt_events() -> None:
                async for event in stream:
                    if not _is_final_stt_event(event):
                        continue
                    text = _extract_stt_text(event)
                    if not text:
                        continue
                    self.stt_buffer.append(text=text, speaker=speaker)
                    LOGGER.info("STT final segment [%s]: %s", speaker, text)

            reader_task = asyncio.create_task(read_stt_events())
            async for audio_event in audio_stream:
                frame = _safe_get(audio_event, "frame", audio_event)
                await push_frame(frame)
        except asyncio.CancelledError:
            raise
        except Exception as error:  # pragma: no cover - depends on live runtime SDK
            LOGGER.exception("STT consume failed for speaker=%s: %s", speaker, error)
        finally:
            close_method = getattr(stream, "aclose", None) or getattr(stream, "close", None)
            if callable(close_method):
                await _maybe_await(close_method())
            if reader_task is not None:
                reader_task.cancel()
                await asyncio.gather(reader_task, return_exceptions=True)

    async def _on_data_received(self, *args: Any, **kwargs: Any) -> None:
        event = _extract_data_event(args=args, kwargs=kwargs)
        payload = event.get("payload")
        participant = event.get("participant")

        if not payload:
            return

        if not _is_room_admin(participant):
            LOGGER.info("Ignoring data message from non-host participant")
            return

        try:
            if isinstance(payload, str):
                payload_bytes = payload.encode("utf-8")
            else:
                payload_bytes = bytes(payload)
            message = json.loads(payload_bytes.decode("utf-8"))
        except Exception:
            LOGGER.warning("Ignoring invalid JSON data message")
            return

        if message.get("type") != "set_ai_speaking":
            return

        enabled = message.get("enabled")
        if not isinstance(enabled, bool):
            LOGGER.warning("Ignoring set_ai_speaking with non-boolean enabled=%r", enabled)
            return

        if enabled:
            if self.realtime_session is None:
                started = await self.start_realtime()
                if not started:
                    return
            await self._publish_state(enabled=True)
            return

        if self.realtime_session is not None:
            stopped = await self.stop_realtime()
            if not stopped:
                return
        await self._publish_state(enabled=False)

    async def start_realtime(self) -> bool:
        lock = self._realtime_lock
        if lock is None:
            lock = asyncio.Lock()
            self._realtime_lock = lock

        async with lock:
            if self.realtime_session is not None:
                return True

            try:
                transcript = self.stt_buffer.get_transcript(max_chars=20000)
                instructions = SYSTEM_PROMPT_TEMPLATE.format(stt_transcript=transcript)
                realtime_model = lk_openai.realtime.RealtimeModel(
                    voice=os.getenv("REALTIME_VOICE", "alloy"),
                    temperature=float(os.getenv("REALTIME_TEMPERATURE", "0.8")),
                    instructions=instructions,
                    modalities=["text", "audio"],
                )
                self.realtime_session = AgentSession(
                    llm=realtime_model,
                    vad=silero.VAD.load(),
                )

                start_method = getattr(self.realtime_session, "start", None)
                if not callable(start_method):
                    raise RuntimeError("AgentSession.start is unavailable")

                try:
                    await _maybe_await(start_method(self.ctx.room, participant=None))
                except TypeError:
                    # SDK variant without participant parameter.
                    await _maybe_await(start_method(self.ctx.room))

                LOGGER.info("Realtime session started")
                return True
            except Exception as error:
                LOGGER.exception("Failed to start realtime session: %s", error)
                self.realtime_session = None
                await self._publish_state(
                    enabled=False,
                    error=AI_UNAVAILABLE_MESSAGE,
                )
                return False

    async def stop_realtime(self) -> bool:
        lock = self._realtime_lock
        if lock is None:
            lock = asyncio.Lock()
            self._realtime_lock = lock

        async with lock:
            if self.realtime_session is None:
                return False

            session = self.realtime_session
            self.realtime_session = None

            try:
                close_method = getattr(session, "aclose", None) or getattr(
                    session, "close", None
                )
                if callable(close_method):
                    await _maybe_await(close_method())

                history = getattr(session, "conversation_history", None)
                report = getattr(session, "report", None)
                if history is None and report is not None:
                    history = _safe_get(report, "conversation_history")

                for line in _extract_assistant_history_lines(history):
                    self.stt_buffer.append(text=line, speaker="CallsBot AI")

                LOGGER.info("Realtime session stopped; back to STT-only mode")
                return True
            except Exception as error:
                LOGGER.exception("Failed to stop realtime session gracefully: %s", error)
                return False

    async def _publish_state(self, enabled: bool, error: Optional[str] = None) -> None:
        payload: Dict[str, Any] = {"type": "ai_speaking_state", "enabled": enabled}
        if error:
            payload["error"] = error

        data = json.dumps(payload).encode("utf-8")
        publisher = self.ctx.room.local_participant
        method = getattr(publisher, "publish_data", None)
        if not callable(method):
            return

        try:
            await _maybe_await(method(data))
        except TypeError:
            # Some SDK versions require keyword argument style.
            await _maybe_await(method(payload=data))


async def entrypoint(ctx: JobContext) -> None:
    log_level = os.getenv("AGENT_LOG_LEVEL", "INFO").upper()
    logging.basicConfig(
        level=getattr(logging, log_level, logging.INFO),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    agent = CallsBotAgent(ctx)
    started = await agent.start()
    if not started:
        return
    await agent.wait()


def run() -> None:
    cli.run_app(
        WorkerOptions(
            entrypoint_fnc=entrypoint,
            agent_name=os.getenv("AGENT_NAME", AGENT_NAME),
        )
    )


if __name__ == "__main__":
    run()
