"""Local STT based on faster-whisper for CallsBot agent."""

from __future__ import annotations

import asyncio
import logging
import os
from dataclasses import dataclass
from typing import AsyncIterator, Optional

import numpy as np
from faster_whisper import WhisperModel

LOGGER = logging.getLogger("callsbot.local_whisper_stt")


@dataclass
class FinalTranscriptEvent:
    """Minimal event shape expected by agent helpers."""

    type: str = "final_transcript"
    text: str = ""
    is_final: bool = True


class LocalWhisperSTTStream:
    """Collects PCM frames and transcribes on flush/close."""

    def __init__(self, model: WhisperModel, language: Optional[str] = "ru") -> None:
        self._model = model
        self._language = language
        self._frames: list[np.ndarray] = []
        self._queue: asyncio.Queue[Optional[FinalTranscriptEvent]] = asyncio.Queue()
        self._closed = False
        self._sample_rate = 16000

    def push_frame(self, frame) -> None:
        """Accept LiveKit AudioFrame or raw bytes/ndarray."""
        if self._closed:
            return

        data = getattr(frame, "data", frame)
        sample_rate = getattr(frame, "sample_rate", self._sample_rate)
        self._sample_rate = sample_rate or 16000

        if isinstance(data, (bytes, bytearray, memoryview)):
            arr = np.frombuffer(data, dtype=np.int16).astype(np.float32) / 32768.0
        else:
            arr = np.asarray(data, dtype=np.float32)
            if arr.dtype == np.int16:
                arr = arr.astype(np.float32) / 32768.0

        if arr.ndim > 1:
            arr = arr.mean(axis=1)

        self._frames.append(arr)

    # aliases used by different livekit versions
    def push(self, frame) -> None:
        self.push_frame(frame)

    async def aclose(self) -> str:
        text = await self._flush()
        self._closed = True
        await self._queue.put(None)
        return text or ""

    async def _flush(self) -> str:
        if not self._frames:
            return ""

        audio = np.concatenate(self._frames)
        self._frames.clear()

        if audio.size < self._sample_rate * 0.3:
            # слишком короткий кусок
            return ""

        # faster-whisper ждёт 16 kHz mono float32
        if self._sample_rate != 16000:
            duration = audio.shape[0] / float(self._sample_rate)
            target_len = int(duration * 16000)
            if target_len > 1:
                x_old = np.linspace(0.0, 1.0, num=audio.shape[0], endpoint=False)
                x_new = np.linspace(0.0, 1.0, num=target_len, endpoint=False)
                audio = np.interp(x_new, x_old, audio).astype(np.float32)

        try:
            segments, _info = await asyncio.to_thread(
                self._model.transcribe,
                audio,
                language=self._language,
                vad_filter=True,
                beam_size=1,
            )
            text_parts = [
                seg.text.strip()
                for seg in segments
                if seg.text and seg.text.strip()
            ]
            text = " ".join(text_parts).strip()
            if text:
                await self._queue.put(FinalTranscriptEvent(text=text))
            return text
        except Exception:
            LOGGER.exception("Local Whisper transcription failed")
            return ""

    def __aiter__(self) -> AsyncIterator[FinalTranscriptEvent]:
        return self._iterate()

    async def _iterate(self) -> AsyncIterator[FinalTranscriptEvent]:
        while True:
            item = await self._queue.get()
            if item is None:
                break
            yield item


class LocalWhisperSTT:
    """Drop-in replacement for lk_openai.STT in STT-only mode."""

    def __init__(
        self,
        model_size: str = "large-v3",
        device: str = "cpu",
        compute_type: str = "int8",
        download_root: Optional[str] = None,
        language: Optional[str] = "ru",
    ) -> None:
        download_root = download_root or os.getenv(
            "WHISPER_MODEL_DIR",
            "/data/livecall/whisper/models",
        )
        LOGGER.info(
            "Loading local Whisper model=%s device=%s compute_type=%s root=%s",
            model_size,
            device,
            compute_type,
            download_root,
        )
        self._model = WhisperModel(
            model_size,
            device=device,
            compute_type=compute_type,
            download_root=download_root,
        )
        self._language = language

    def stream(self) -> LocalWhisperSTTStream:
        return LocalWhisperSTTStream(self._model, language=self._language)
