"""STT transcript buffer for CallsBot AI agent."""

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import List


@dataclass(frozen=True)
class SttSegment:
    """Single STT segment with speaker identity."""

    speaker: str
    text: str
    timestamp: datetime


class SttBuffer:
    """In-memory transcript buffer.

    All access happens on the asyncio event loop (single thread), so no lock is needed.
    """

    def __init__(self) -> None:
        self._segments: List[SttSegment] = []

    def append(self, text: str, speaker: str = "unknown") -> None:
        cleaned_text = (text or "").strip()
        if not cleaned_text:
            return

        cleaned_speaker = (speaker or "").strip() or "unknown"
        segment = SttSegment(
            speaker=cleaned_speaker,
            text=cleaned_text,
            timestamp=datetime.now(timezone.utc),
        )
        self._segments.append(segment)

    def get_transcript(self, max_chars: int = 0) -> str:
        transcript = "\n".join(
            "[{speaker}]: {text}".format(
                speaker=segment.speaker,
                text=segment.text,
            )
            for segment in self._segments
        )

        if max_chars > 0 and len(transcript) > max_chars:
            tail = transcript[-max_chars:]
            first_newline = tail.find("\n")
            if first_newline > 0:
                tail = tail[first_newline + 1 :]
            return "[...transcript truncated...]\n{tail}".format(tail=tail)

        return transcript

    def is_empty(self) -> bool:
        return len(self._segments) == 0

