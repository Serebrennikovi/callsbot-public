"""Meeting summary generation for CallsBot agent."""

from __future__ import annotations

import asyncio
import logging
import os
from typing import Any, Optional

LOGGER = logging.getLogger("callsbot.agent.summary")

SUMMARY_MODEL = "gpt-4o"
SUMMARY_TEMPERATURE = 0.3
SUMMARY_MAX_TOKENS = int(os.getenv("SUMMARY_MAX_TOKENS", "1500"))
SUMMARY_MAX_ATTEMPTS = 3
SUMMARY_RETRY_BASE_DELAY_SECONDS = 1
OPENAI_REQUEST_TIMEOUT_SECONDS = 15
SUMMARY_SYSTEM_PROMPT = (
    "Summarize this meeting concisely in the language the participants spoke. "
    "Include: key topics discussed, decisions made, action items. "
    "Keep it under 500 words. "
    "Note: for non-Latin languages (Cyrillic, CJK), budget may need more tokens. "
    "The transcript format is [speaker]: text."
)

_CLIENT: Optional[Any] = None


def _get_openai_client() -> Any:
    global _CLIENT
    if _CLIENT is None:
        try:
            from openai import AsyncOpenAI
        except ImportError as error:
            raise RuntimeError(
                "openai package is required for summary generation"
            ) from error
        _CLIENT = AsyncOpenAI(timeout=OPENAI_REQUEST_TIMEOUT_SECONDS)
    return _CLIENT


async def generate_summary(transcript: str) -> Optional[str]:
    """Generate meeting summary from transcript using GPT-4o."""
    cleaned_transcript = (transcript or "").strip()
    if not cleaned_transcript:
        return None

    try:
        client = _get_openai_client()
    except Exception as error:
        LOGGER.error("Failed to create OpenAI client: %s", error)
        return None

    for attempt in range(SUMMARY_MAX_ATTEMPTS):
        try:
            response = await client.chat.completions.create(
                model=SUMMARY_MODEL,
                messages=[
                    {"role": "system", "content": SUMMARY_SYSTEM_PROMPT},
                    {"role": "user", "content": cleaned_transcript},
                ],
                temperature=SUMMARY_TEMPERATURE,
                max_tokens=SUMMARY_MAX_TOKENS,
            )

            if not response.choices:
                LOGGER.warning("generate_summary: OpenAI returned empty choices")
                return None

            content = response.choices[0].message.content
            if isinstance(content, str):
                cleaned_content = content.strip()
                return cleaned_content or None

            LOGGER.warning(
                "generate_summary: OpenAI returned non-string content: %r",
                type(content),
            )
            return None
        except Exception as error:
            if attempt < SUMMARY_MAX_ATTEMPTS - 1:
                delay = SUMMARY_RETRY_BASE_DELAY_SECONDS * (2 ** attempt)
                LOGGER.warning(
                    "generate_summary attempt=%s failed: %s; retry in %ss",
                    attempt + 1,
                    error,
                    delay,
                )
                await asyncio.sleep(delay)
            else:
                LOGGER.error(
                    "generate_summary failed after %s attempts: %s",
                    SUMMARY_MAX_ATTEMPTS,
                    error,
                )
                return None
