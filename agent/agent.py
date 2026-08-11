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
from livekit.agents import voice as lk_voice
from livekit.agents.voice import AgentSession
from livekit.plugins import openai as lk_openai
from livekit.plugins import silero

from .api_client import check_room_info, post_summary
from .stt_buffer import SttBuffer
from .summary import generate_summary
from .local_whisper_stt import LocalWhisperSTT

LOGGER = logging.getLogger("callsbot.agent")

AGENT_NAME = "callsbot-ai"
AI_UNAVAILABLE_MESSAGE = "AI unavailable, please try again later"
SHUTDOWN_TIMEOUT_SECONDS = 60
REALTIME_CLOSE_TIMEOUT_SECONDS = 10
SUMMARY_GENERATION_TIMEOUT_SECONDS = 35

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

def _build_stt():
    """STT backend: openai (default) or local faster-whisper."""
    backend = os.getenv("STT_BACKEND", "openai").strip().lower()
    if backend == "local":
        return LocalWhisperSTT(
            model_size=os.getenv("WHISPER_MODEL", "large-v3"),
            device=os.getenv("WHISPER_DEVICE", "cpu"),
            compute_type=os.getenv("WHISPER_COMPUTE_TYPE", "int8"),
            download_root=os.getenv("WHISPER_MODEL_DIR") or None,
            language=os.getenv("WHISPER_LANGUAGE") or None,
        )
    return lk_openai.STT(model=os.getenv("STT_MODEL", "whisper-1"))

def _maybe_await(result: Any) -> Awaitable[Any]:
    if inspect.isawaitable(result):
        return result
    loop = asyncio.get_running_loop()
    future = loop.create_future()
    future.set_result(result)
    return future


def _register_event(target: Any, event_name: str, handler: Callable[..., Any]) -> None:
    """Register event handler for callback- and decorator-style SDKs."""

    callback = _wrap_event_handler(handler=handler, event_name=event_name)
    on_method = getattr(target, "on", None)
    if not callable(on_method):
        raise RuntimeError("Object does not support .on(event, handler)")
    try:
        on_method(event_name, callback)
        return
    except TypeError:
        decorator = on_method(event_name)
        decorator(callback)


def _register_shutdown_handler(ctx: Any, handler: Callable[..., Any]) -> None:
    """Register shutdown handler across SDK variants."""

    add_shutdown_callback = getattr(ctx, "add_shutdown_callback", None)
    if callable(add_shutdown_callback):
        add_shutdown_callback(handler)
        return

    on_shutdown = getattr(ctx, "on_shutdown", None)
    if callable(on_shutdown):
        try:
            on_shutdown(handler)
            return
        except TypeError:
            decorator = on_shutdown()
            decorator(handler)
            return

    _register_event(ctx, "shutdown", handler)


def _wrap_event_handler(handler: Callable[..., Any], event_name: str) -> Callable[..., Any]:
    """Adapt async handlers for SDKs that require synchronous callbacks."""

    if not inspect.iscoroutinefunction(handler):
        return handler

    def _callback(*args: Any, **kwargs: Any) -> None:
        try:
            task = asyncio.create_task(handler(*args, **kwargs))
        except RuntimeError:
            LOGGER.exception("Failed to schedule async event handler for %s", event_name)
            return

        def _on_done(done_task: asyncio.Task[Any]) -> None:
            try:
                done_task.result()
            except asyncio.CancelledError:
                return
            except Exception:
                LOGGER.exception("Async event handler failed for %s", event_name)

        task.add_done_callback(_on_done)

    return _callback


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
    if bool(
        _safe_get(permissions, "room_admin") or _safe_get(permissions, "roomAdmin")
    ):
        return True

    # LiveKit Python SDK does not always expose room_admin on data_received
    # participant objects. Host identities are minted by Rails as host_*.
    identity = _participant_identity(participant)
    return identity.startswith("host_")


def _extract_stt_text(event: Any) -> Optional[str]:
    text = _safe_get(event, "text")
    if isinstance(text, str) and text.strip():
        return text.strip()

    alternatives = _safe_get(event, "alternatives") or []
    if alternatives:
        alternative_text = _safe_get(alternatives[0], "text")
        if isinstance(alternative_text, str) and alternative_text.strip():
            return alternative_text.strip()

    return None


def _is_final_stt_event(event: Any) -> bool:
    event_type_raw = _safe_get(event, "type", "")
    event_type = str(event_type_raw).lower()
    if event_type in (
        "final",
        "speech_final",
        "recognition_final",
        "final_transcript",
        "speecheventtype.final_transcript",
    ):
        return True

    event_type_name = _safe_get(event_type_raw, "name")
    if isinstance(event_type_name, str) and event_type_name.lower() == "final_transcript":
        return True

    event_type_value = _safe_get(event_type_raw, "value")
    if isinstance(event_type_value, str) and event_type_value.lower() == "final_transcript":
        return True

    is_final = _safe_get(event, "is_final")
    if isinstance(is_final, bool):
        return is_final

    return False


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
        self.stt = _build_stt()
        self.realtime_session: Optional[AgentSession] = None
        self._audio_tasks: List[asyncio.Task[Any]] = []
        self._realtime_lock = asyncio.Lock()
        self._running = True
        self._stop_event = asyncio.Event()
        self._shutdown_started = False

    async def start(self) -> bool:
        # Check room info BEFORE connecting to avoid ghost joins (N1 fix).
        # Room name is available from job dispatch metadata pre-connect.
        room_name = self.ctx.job.room.name
        self._api_url = os.getenv("RAILS_API_URL", "http://127.0.0.1:3000")
        self._internal_secret = os.getenv("INTERNAL_SECRET", "")
        room_info = await check_room_info(
            room_name=room_name,
            api_url=self._api_url,
            secret=self._internal_secret,
        )

        if not room_info.get("has_host", False):
            LOGGER.info("Skipping room=%s (no host)", room_name)
            self._running = False
            self._stop_event.set()
            return False

        if not room_info.get("ai_enabled", False):
            LOGGER.info("Skipping room=%s (AI disabled for room)", room_name)
            self._running = False
            self._stop_event.set()
            return False

        # Connect only after room info checks pass
        await self.ctx.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)

        _register_event(self.ctx.room, "track_subscribed", self._on_track_subscribed)
        _register_event(self.ctx.room, "data_received", self._on_data_received)
        _register_shutdown_handler(self.ctx, self._on_shutdown)
        LOGGER.info("Agent connected to room=%s (STT-only mode)", self.ctx.room.name)
        return True

    async def wait(self) -> None:
        await self._stop_event.wait()

    async def _on_shutdown(self, *_: Any, **__: Any) -> None:
        self._running = False
        self._stop_event.set()
        if self._shutdown_started:
            LOGGER.info("Shutdown callback already handled for room=%s", self.ctx.room.name)
            return
        self._shutdown_started = True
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
        finally:
            # Cancel audio tasks outside the pipeline so they are cleaned up
            # even if the pipeline times out or fails.
            remaining = [t for t in list(self._audio_tasks) if not t.done()]
            if remaining:
                for t in remaining:
                    t.cancel()
                await asyncio.gather(*remaining, return_exceptions=True)

    async def _run_shutdown_summary_pipeline(self) -> None:
        if self._audio_tasks:
            await asyncio.gather(*list(self._audio_tasks), return_exceptions=True)

        if self.realtime_session is not None:
            await self.stop_realtime()

        full_transcript = self.stt_buffer.get_transcript(max_chars=0).strip()
        if not full_transcript:
            LOGGER.info(
                "Skipping summary generation for room=%s (empty transcript)",
                self.ctx.room.name,
            )
            return

        try:
            summary_text = await asyncio.wait_for(
                generate_summary(full_transcript),
                timeout=SUMMARY_GENERATION_TIMEOUT_SECONDS,
            )
        except asyncio.TimeoutError:
            LOGGER.warning(
                "Summary generation timed out after %ss for room=%s; posting transcript only",
                SUMMARY_GENERATION_TIMEOUT_SECONDS,
                self.ctx.room.name,
            )
            summary_text = None
        if not summary_text:
            LOGGER.warning(
                "Summary generation failed for room=%s; posting transcript only",
                self.ctx.room.name,
            )

        try:
            await post_summary(
                room_name=self.ctx.room.name,
                summary_text=summary_text,
                transcript_text=full_transcript,
                api_url=self._api_url,
                secret=self._internal_secret,
            )
            LOGGER.info("Summary posted to Rails API for room=%s", self.ctx.room.name)
        except Exception as error:
            LOGGER.error(
                "Failed to post summary for room=%s: %s\n"
                "Transcript length: %d chars\nFirst 500 chars:\n%s\n"
                "Summary text:\n%s",
                self.ctx.room.name,
                error,
                len(full_transcript),
                full_transcript[:500],
                summary_text,
            )

    async def _on_track_subscribed(self, *args: Any, **kwargs: Any) -> None:
        track = kwargs.get("track")
        participant = kwargs.get("participant")

        if track is None and args:
            track = args[0]
            if len(args) >= 3:
                participant = args[2]

        if track is None:
            return

        kind = _safe_get(track, "kind")
        audio_kind = getattr(rtc.TrackKind, "KIND_AUDIO", None)
        if audio_kind is not None:
            if kind not in (audio_kind, "audio", "AUDIO"):
                return
        elif kind is not None:
            kind_str = str(kind).lower()
            if kind_str not in ("audio", "kind_audio"):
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
        try:
            audio_stream = rtc.AudioStream(track)
        except Exception:
            close_method = getattr(stream, "aclose", None) or getattr(stream, "close", None)
            if callable(close_method):
                try:
                    await _maybe_await(close_method())
                except Exception:
                    pass
            raise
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
                if reader_task.done() and not reader_task.cancelled():
                    try:
                        exc = reader_task.exception()
                    except Exception:
                        exc = None
                    if exc is not None:
                        LOGGER.error(
                            "STT reader task died for speaker=%s: %s — stopping audio consumption",
                            speaker,
                            exc,
                        )
                        break
                frame = _safe_get(audio_event, "frame", audio_event)
                await push_frame(frame)
        except asyncio.CancelledError:
            raise
        except Exception as error:  # pragma: no cover - depends on live runtime SDK
            LOGGER.exception("STT consume failed for speaker=%s: %s", speaker, error)
        finally:
            close_method = getattr(stream, "aclose", None) or getattr(stream, "close", None)
            final_text = ""
            if callable(close_method):
                try:
                    result = await _maybe_await(close_method())
                    if isinstance(result, str):
                        final_text = result.strip()
                except Exception:
                    LOGGER.exception(
                        "Failed to close STT stream for speaker=%s", speaker
                    )

            if final_text:
                self.stt_buffer.append(text=final_text, speaker=speaker)
                LOGGER.info("STT final segment [%s]: %s", speaker, final_text)

            audio_close = getattr(audio_stream, "aclose", None) or getattr(
                audio_stream, "close", None
            )
            if callable(audio_close):
                try:
                    await _maybe_await(audio_close())
                except Exception as exc:
                    LOGGER.warning(
                        "Failed to close AudioStream for speaker=%s: %s",
                        speaker,
                        exc,
                    )
            if reader_task is not None:
                reader_task.cancel()
                results = await asyncio.gather(reader_task, return_exceptions=True)
                for result in results:
                    if isinstance(result, Exception) and not isinstance(
                        result, asyncio.CancelledError
                    ):
                        LOGGER.warning(
                            "STT reader task error for speaker=%s: %s", speaker, result
                        )

    async def _on_data_received(self, *args: Any, **kwargs: Any) -> None:
        if not self._running:
            return

        event = _extract_data_event(args=args, kwargs=kwargs)
        payload = event.get("payload")
        participant = event.get("participant")

        if not payload:
            return

        if participant is None:
            LOGGER.warning(
                "Ignoring data message: participant is None "
                "(SDK may not have provided it)"
            )
            return

        if not _is_room_admin(participant):
            identity = _participant_identity(participant)
            LOGGER.info(
                "Ignoring data message from non-host participant=%s", identity
            )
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

        LOGGER.info(
            "Received set_ai_speaking enabled=%s from participant=%s",
            enabled,
            _participant_identity(participant),
        )

        async with self._realtime_lock:
            if enabled:
                if self.realtime_session is None:
                    started = await self._start_realtime_inner()
                    if not started:
                        await self._publish_state(
                            enabled=False, error=AI_UNAVAILABLE_MESSAGE
                        )
                        return
                await self._publish_state(enabled=True)
                return

            if self.realtime_session is not None:
                stopped = await self._stop_realtime_inner()
                if not stopped:
                    await self._publish_state(
                        enabled=False, error="Failed to stop AI session"
                    )
                    return
            await self._publish_state(enabled=False)

    async def _start_realtime_inner(self) -> bool:
        """Start realtime session. Caller MUST hold ``_realtime_lock``."""

        if self.realtime_session is not None:
            return True

        try:
            transcript = self.stt_buffer.get_transcript(max_chars=20000)
            instructions = SYSTEM_PROMPT_TEMPLATE.format(stt_transcript=transcript)
            model_kwargs: Dict[str, Any] = {
                "voice": os.getenv("REALTIME_VOICE", "alloy"),
                "temperature": float(os.getenv("REALTIME_TEMPERATURE", "0.8")),
                "modalities": ["text", "audio"],
            }
            model_init_params = inspect.signature(
                lk_openai.realtime.RealtimeModel.__init__
            ).parameters
            supports_var_kwargs = any(
                param.kind == inspect.Parameter.VAR_KEYWORD
                for param in model_init_params.values()
            )
            if "instructions" in model_init_params or supports_var_kwargs:
                model_kwargs["instructions"] = instructions
            realtime_model = lk_openai.realtime.RealtimeModel(**model_kwargs)

            session_start_params = inspect.signature(AgentSession.start).parameters
            if "agent" in session_start_params:
                agent_cls = getattr(lk_voice, "Agent", None)
                if agent_cls is None:
                    raise RuntimeError(
                        "AgentSession.start requires Agent argument, but voice.Agent is unavailable"
                    )

                self.realtime_session = AgentSession()
                agent_kwargs: Dict[str, Any] = {"instructions": instructions}
                agent_init_params = inspect.signature(agent_cls.__init__).parameters
                if "llm" in agent_init_params:
                    agent_kwargs["llm"] = realtime_model
                if "vad" in agent_init_params:
                    agent_kwargs["vad"] = silero.VAD.load()
                runtime_agent = agent_cls(**agent_kwargs)

                start_method = getattr(self.realtime_session, "start", None)
                if not callable(start_method):
                    raise RuntimeError("AgentSession.start is unavailable")
                await _maybe_await(start_method(runtime_agent, room=self.ctx.room))
            else:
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
            if self.realtime_session is not None:
                close = getattr(self.realtime_session, "aclose", None) or getattr(
                    self.realtime_session, "close", None
                )
                if callable(close):
                    try:
                        await _maybe_await(close())
                    except Exception:
                        pass
            self.realtime_session = None
            return False

    async def start_realtime(self) -> bool:
        async with self._realtime_lock:
            started = await self._start_realtime_inner()

        if not started:
            await self._publish_state(
                enabled=False,
                error=AI_UNAVAILABLE_MESSAGE,
            )
        return started

    async def _stop_realtime_inner(self) -> bool:
        """Stop realtime session. Caller MUST hold ``_realtime_lock``."""

        if self.realtime_session is None:
            return False

        session = self.realtime_session

        close_timed_out = False
        try:
            # Extract history BEFORE close — SDK may clear data during
            # close(), and if close() throws, history would be lost
            # (fixes T026-H2, T026-M3).
            history = getattr(session, "conversation_history", None)
            report = getattr(session, "report", None)
            if history is None and report is not None:
                history = _safe_get(report, "conversation_history")

            for line in _extract_assistant_history_lines(history):
                self.stt_buffer.append(text=line, speaker="CallsBot AI")

            close_method = getattr(session, "aclose", None) or getattr(
                session, "close", None
            )
            if callable(close_method):
                try:
                    await asyncio.wait_for(
                        _maybe_await(close_method()),
                        timeout=REALTIME_CLOSE_TIMEOUT_SECONDS,
                    )
                except asyncio.TimeoutError:
                    close_timed_out = True
                    LOGGER.warning(
                        "Realtime session close timed out after %ss",
                        REALTIME_CLOSE_TIMEOUT_SECONDS,
                    )

            if close_timed_out:
                LOGGER.warning("Realtime session stopped with incomplete cleanup")
                return False
            LOGGER.info("Realtime session stopped; back to STT-only mode")
            return True
        except Exception as error:
            LOGGER.exception("Failed to stop realtime session gracefully: %s", error)
            return False
        finally:
            self.realtime_session = None

    async def stop_realtime(self) -> bool:
        async with self._realtime_lock:
            return await self._stop_realtime_inner()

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
            try:
                await _maybe_await(method(payload=data))
            except Exception as exc:
                LOGGER.warning("Failed to publish state: %s", exc)
        except Exception as exc:
            LOGGER.warning("Failed to publish state: %s", exc)


async def entrypoint(ctx: JobContext) -> None:
    log_level = os.getenv("AGENT_LOG_LEVEL", "INFO").upper()
    logging.basicConfig(
        level=getattr(logging, log_level, logging.INFO),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    if not os.getenv("INTERNAL_SECRET", ""):
        LOGGER.error("INTERNAL_SECRET not configured; agent cannot authenticate with Rails API")
        return

    agent = CallsBotAgent(ctx)
    started = await agent.start()
    if not started:
        return
    await agent.wait()


def run() -> None:
    try:
        from dotenv import load_dotenv
        load_dotenv()
    except ImportError:
        pass

    cli.run_app(
        WorkerOptions(
            entrypoint_fnc=entrypoint,
            agent_name=os.getenv("AGENT_NAME", ""),
        )
    )


if __name__ == "__main__":
    run()
