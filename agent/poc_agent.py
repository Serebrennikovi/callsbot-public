#!/usr/bin/env python3
"""PoC agent for validating dual-mode CallsBot AI pipeline.

This script validates:
1. Whisper STT transcription from all room participants.
2. Dynamic creation and graceful closing of Realtime AgentSession.
3. Transcript injection into Realtime instructions.
4. Return to STT-only mode after Realtime close.

Run:
  python agent/poc_agent.py dev
"""

from __future__ import annotations

import asyncio
import inspect
import json
import logging
import os
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Awaitable, Callable, Dict, Iterable, List, Optional

from livekit import rtc
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli
from livekit.agents.voice import AgentSession
from livekit.plugins import openai as lk_openai
from livekit.plugins import silero

LOGGER = logging.getLogger("callsbot.poc")

SYSTEM_PROMPT_TEMPLATE = """You are CallsBot AI in a live meeting.
You are joining after listening to prior conversation context.

Transcript context:
{stt_transcript}

Rules:
- Keep responses short and practical for voice interaction.
- Answer only when asked.
- If context is unclear, ask a short clarification question.
"""


@dataclass
class SttSegment:
    speaker: str
    text: str
    timestamp: datetime


class SttBuffer:
    """In-memory transcript buffer used for Realtime context injection."""

    def __init__(self) -> None:
        self._segments: List[SttSegment] = []
        self._lock = asyncio.Lock()

    async def append(self, text: str, speaker: str = "unknown") -> None:
        cleaned = (text or "").strip()
        if not cleaned:
            return
        async with self._lock:
            self._segments.append(
                SttSegment(speaker=speaker, text=cleaned, timestamp=datetime.utcnow())
            )

    async def get_transcript(self, max_chars: int = 0) -> str:
        async with self._lock:
            lines = ["[{0}] {1}".format(s.speaker, s.text) for s in self._segments]
        full = "\n".join(lines)
        if max_chars > 0 and len(full) > max_chars:
            tail = full[-max_chars:]
            cut = tail.find("\n")
            if cut > 0:
                tail = tail[cut + 1 :]
            return "[...transcript truncated...]\n{0}".format(tail)
        return full

    async def is_empty(self) -> bool:
        async with self._lock:
            return len(self._segments) == 0


def _maybe_await(result: Any) -> Awaitable[Any]:
    if inspect.isawaitable(result):
        return result
    loop = asyncio.get_running_loop()
    fut = loop.create_future()
    fut.set_result(result)
    return fut


def _register_event(target: Any, event_name: str, handler: Callable[..., Any]) -> None:
    """Register event handler for API variants: decorator- or callback-style."""
    on_method = getattr(target, "on", None)
    if not callable(on_method):
        raise RuntimeError("Object does not support .on(event, handler)")
    try:
        on_method(event_name, handler)
        return
    except TypeError:
        # Fallback for decorator style.
        decorator = on_method(event_name)
        decorator(handler)


def _safe_get(mapping_or_obj: Any, key: str, default: Any = None) -> Any:
    if mapping_or_obj is None:
        return default
    if isinstance(mapping_or_obj, dict):
        return mapping_or_obj.get(key, default)
    return getattr(mapping_or_obj, key, default)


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
        if len(args) >= 1 and isinstance(args[0], (bytes, bytearray)):
            return {
                "payload": args[0],
                "participant": args[1] if len(args) > 1 else kwargs.get("participant"),
                "topic": kwargs.get("topic"),
            }
        if len(args) >= 1:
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
    perms = _safe_get(participant, "permissions")
    return bool(
        _safe_get(perms, "room_admin")
        or _safe_get(perms, "roomAdmin")
        or _safe_get(perms, "can_publish_data")
    )


def _participant_identity(participant: Any) -> str:
    return str(_safe_get(participant, "identity", "unknown"))


def _extract_stt_text(event: Any) -> Optional[str]:
    # Variant A: plain `.text`.
    text = _safe_get(event, "text")
    if isinstance(text, str) and text.strip():
        return text.strip()

    # Variant B: `.alternatives[0].text`.
    alternatives = _safe_get(event, "alternatives") or []
    if alternatives:
        alt_text = _safe_get(alternatives[0], "text")
        if isinstance(alt_text, str) and alt_text.strip():
            return alt_text.strip()

    # Variant C: dict payload style.
    if isinstance(event, dict):
        value = event.get("text")
        if isinstance(value, str) and value.strip():
            return value.strip()
    return None


def _is_final_stt_event(event: Any) -> bool:
    evt_type = str(_safe_get(event, "type", "")).lower()
    if evt_type in ("final", "speech_final", "recognition_final"):
        return True
    is_final = _safe_get(event, "is_final")
    if isinstance(is_final, bool):
        return is_final
    # Conservative fallback: unknown event treated as final if it contains text.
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


class PocAgent:
    def __init__(self, ctx: JobContext) -> None:
        self.ctx = ctx
        self.stt_buffer = SttBuffer()
        self.stt = lk_openai.STT(model=os.getenv("POC_STT_MODEL", "whisper-1"))
        self.realtime_session: Optional[AgentSession] = None
        self._audio_tasks: List[asyncio.Task[Any]] = []
        self._realtime_lock = asyncio.Lock()
        self._running = True

    async def start(self) -> None:
        await self.ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)
        _register_event(self.ctx.room, "track_subscribed", self._on_track_subscribed)
        _register_event(self.ctx.room, "data_received", self._on_data_received)
        _register_event(self.ctx, "shutdown", self._on_shutdown)
        LOGGER.info("PoC agent connected to room=%s (STT-only mode)", self.ctx.room.name)

    async def wait(self) -> None:
        while self._running:
            await asyncio.sleep(0.25)

    async def _on_shutdown(self, *_: Any, **__: Any) -> None:
        LOGGER.info("Shutdown received, closing realtime and STT pipelines...")
        self._running = False
        await self.stop_realtime()
        for task in self._audio_tasks:
            task.cancel()
        await asyncio.gather(*self._audio_tasks, return_exceptions=True)

    async def _on_track_subscribed(self, *args: Any, **kwargs: Any) -> None:
        # Expected variants:
        # (track, publication, participant) OR event object with those fields.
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
        task.add_done_callback(lambda t: self._audio_tasks.remove(t) if t in self._audio_tasks else None)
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
                    await self.stt_buffer.append(text=text, speaker=speaker)
                    LOGGER.info("STT final segment [%s]: %s", speaker, text)

            reader_task = asyncio.create_task(read_stt_events())
            async for audio_event in audio_stream:
                frame = _safe_get(audio_event, "frame", audio_event)
                await push_frame(frame)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            LOGGER.exception("STT consume failed for speaker=%s: %s", speaker, exc)
        finally:
            close_method = getattr(stream, "aclose", None) or getattr(stream, "close", None)
            if callable(close_method):
                await _maybe_await(close_method())
            if reader_task is not None:
                reader_task.cancel()
                await asyncio.gather(reader_task, return_exceptions=True)

    async def _on_data_received(self, *args: Any, **kwargs: Any) -> None:
        evt = _extract_data_event(args=args, kwargs=kwargs)
        payload = evt["payload"]
        participant = evt["participant"]
        if not payload:
            return
        if not _is_room_admin(participant):
            return
        try:
            if isinstance(payload, str):
                raw = payload.encode("utf-8")
            else:
                raw = bytes(payload)
            msg = json.loads(raw.decode("utf-8"))
        except Exception:
            LOGGER.warning("Ignoring invalid JSON data message")
            return

        if msg.get("type") != "set_ai_speaking":
            return
        enabled = bool(msg.get("enabled", False))
        if enabled:
            ok = await self.start_realtime()
            if ok:
                await self._publish_state(enabled=True)
        else:
            stopped = await self.stop_realtime()
            if stopped:
                await self._publish_state(enabled=False)

    async def start_realtime(self) -> bool:
        async with self._realtime_lock:
            if self.realtime_session is not None:
                return True
            try:
                transcript = await self.stt_buffer.get_transcript(max_chars=20000)
                instructions = SYSTEM_PROMPT_TEMPLATE.format(stt_transcript=transcript)
                realtime_model = lk_openai.realtime.RealtimeModel(
                    voice=os.getenv("POC_VOICE", "alloy"),
                    temperature=float(os.getenv("POC_TEMPERATURE", "0.8")),
                    instructions=instructions,
                    modalities=["text", "audio"],
                )
                self.realtime_session = AgentSession(
                    llm=realtime_model, vad=silero.VAD.load()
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
            except Exception as exc:
                LOGGER.exception("Failed to start realtime session: %s", exc)
                self.realtime_session = None
                await self._publish_state(
                    enabled=False,
                    error="AI unavailable, please try again later",
                )
                return False

    async def stop_realtime(self) -> bool:
        async with self._realtime_lock:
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
                    await self.stt_buffer.append(text=line, speaker="CallsBot AI")

                LOGGER.info("Realtime session stopped; back to STT-only mode")
                return True
            except Exception as exc:
                LOGGER.exception("Failed to close realtime session gracefully: %s", exc)
                return False

    async def _publish_state(
        self, enabled: bool, error: Optional[str] = None
    ) -> None:
        payload: Dict[str, Any] = {"type": "ai_speaking_state", "enabled": enabled}
        if error:
            payload["error"] = error
        data = json.dumps(payload).encode("utf-8")
        publisher = self.ctx.room.local_participant
        method = getattr(publisher, "publish_data", None)
        if callable(method):
            try:
                await _maybe_await(method(data))
            except TypeError:
                # Some SDK versions require keyword argument style.
                await _maybe_await(method(payload=data))


async def entrypoint(ctx: JobContext) -> None:
    log_level = os.getenv("POC_LOG_LEVEL", "INFO").upper()
    logging.basicConfig(
        level=getattr(logging, log_level, logging.INFO),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    agent = PocAgent(ctx)
    await agent.start()
    await agent.wait()


if __name__ == "__main__":
    cli.run_app(
        WorkerOptions(
            entrypoint_fnc=entrypoint,
            agent_name=os.getenv("POC_AGENT_NAME", "callsbot-ai-poc"),
        )
    )
