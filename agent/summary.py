"""Meeting summary generation for CallsBot agent."""

from __future__ import annotations

from typing import Any, Optional

SUMMARY_MODEL = "gpt-4o"
SUMMARY_TEMPERATURE = 0.3
SUMMARY_MAX_TOKENS = 1500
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
        _CLIENT = AsyncOpenAI()
    return _CLIENT


async def generate_summary(transcript: str) -> Optional[str]:
    """Generate meeting summary from transcript using GPT-4o."""
    cleaned_transcript = (transcript or "").strip()
    if not cleaned_transcript:
        return None

    client = _get_openai_client()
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
        return None

    content = response.choices[0].message.content
    if isinstance(content, str):
        cleaned_content = content.strip()
        return cleaned_content or None

    return None
