"""CallsBot AI agent entrypoint (STT mode)."""

from __future__ import annotations

import asyncio
import inspect
import logging
import os
from typing import Any, Awaitable, Callable, List, Optional

from livekit import rtc
from livekit.agents import AutoSubscribe, JobContext, WorkerOptions, cli
from livekit.plugins import openai as lk_openai

from .api_client import check_room_info
from .stt_buffer import SttBuffer

LOGGER = logging.getLogger("callsbot.agent")

AGENT_NAME = "callsbot-ai"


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


class CallsBotAgent:
    def __init__(self, ctx: JobContext) -> None:
        self.ctx = ctx
        self.stt_buffer = SttBuffer()
        self.stt = lk_openai.STT(model=os.getenv("STT_MODEL", "whisper-1"))
        self._audio_tasks: List[asyncio.Task[Any]] = []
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
        _register_event(self.ctx, "shutdown", self._on_shutdown)
        LOGGER.info("Agent connected to room=%s (STT mode)", self.ctx.room.name)
        return True

    async def wait(self) -> None:
        while self._running:
            await asyncio.sleep(0.25)

    async def _on_shutdown(self, *_: Any, **__: Any) -> None:
        self._running = False
        for task in list(self._audio_tasks):
            task.cancel()
        await asyncio.gather(*self._audio_tasks, return_exceptions=True)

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
