"""HTTP API client helpers for CallsBot agent."""

import asyncio
import logging
from typing import Optional
from urllib.parse import quote

import httpx

LOGGER = logging.getLogger("callsbot.agent.api_client")

CHECK_ROOM_INFO_MAX_ATTEMPTS = 3
CHECK_ROOM_INFO_TIMEOUT_SECONDS = 10.0
CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS = 1
POST_SUMMARY_MAX_ATTEMPTS = 4
POST_SUMMARY_TIMEOUT_SECONDS = 30.0
POST_SUMMARY_RETRY_BASE_DELAY_SECONDS = 1
INTERNAL_REQUEST_HEADERS = {"X-Forwarded-Proto": "https"}


def _build_room_info_url(api_url: str, room_name: str) -> str:
    return "{base}/api/rooms/{room_name}/info".format(
        base=api_url.rstrip("/"),
        room_name=quote(room_name, safe=""),
    )


def _build_summary_url(api_url: str) -> str:
    return "{base}/api/summaries".format(base=api_url.rstrip("/"))


async def check_room_info(room_name: str, api_url: str, secret: str) -> dict:
    """Fetch room info to decide whether the agent should stay in room."""

    url = _build_room_info_url(api_url=api_url, room_name=room_name)
    headers = {
        "X-Internal-Secret": secret,
        **INTERNAL_REQUEST_HEADERS,
    }
    last_error_type = "unknown"

    async with httpx.AsyncClient(timeout=CHECK_ROOM_INFO_TIMEOUT_SECONDS) as client:
        for attempt in range(CHECK_ROOM_INFO_MAX_ATTEMPTS):
            try:
                response = await client.get(url, headers=headers)
                if response.status_code == httpx.codes.OK:
                    try:
                        payload = response.json()
                    except ValueError:
                        last_error_type = "invalid_json"
                        LOGGER.warning(
                            "check_room_info room=%s: invalid JSON in response",
                            room_name,
                        )
                        # Treat as retriable (might be proxy/CDN issue)
                        if attempt < CHECK_ROOM_INFO_MAX_ATTEMPTS - 1:
                            delay_seconds = CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                            await asyncio.sleep(delay_seconds)
                        continue
                    return {
                        "has_host": bool(payload.get("has_host", False)),
                        "ai_enabled": bool(payload.get("ai_enabled", False)),
                    }
                # Non-retriable client errors: return immediately
                if response.status_code in (401, 403, 404):
                    LOGGER.error(
                        "check_room_info room=%s: HTTP %s (not retriable)",
                        room_name,
                        response.status_code,
                    )
                    return {"has_host": False, "ai_enabled": False}
                # 5xx or other — retry
                last_error_type = "http_{status}".format(status=response.status_code)
                LOGGER.warning(
                    "check_room_info room=%s: HTTP %s, retrying",
                    room_name,
                    response.status_code,
                )
            except httpx.HTTPError as error:
                last_error_type = "network"
                LOGGER.warning(
                    "check_room_info room=%s attempt=%s failed: %s",
                    room_name,
                    attempt + 1,
                    error,
                )

            if attempt < CHECK_ROOM_INFO_MAX_ATTEMPTS - 1:
                delay_seconds = CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                await asyncio.sleep(delay_seconds)

    if last_error_type == "invalid_json":
        LOGGER.error(
            "check_room_info room=%s: server returned invalid JSON on all %s attempts; skipping room",
            room_name,
            CHECK_ROOM_INFO_MAX_ATTEMPTS,
        )
    else:
        LOGGER.error(
            "check_room_info room=%s failed after %s attempts (last error: %s); skipping room",
            room_name,
            CHECK_ROOM_INFO_MAX_ATTEMPTS,
            last_error_type,
        )
    return {"has_host": False, "ai_enabled": False}


async def post_summary(
    room_name: str,
    summary_text: Optional[str],
    transcript_text: str,
    api_url: str,
    secret: str,
) -> None:
    """POST summary payload to Rails API with retries for transient failures."""

    url = _build_summary_url(api_url=api_url)
    headers = {
        "X-Internal-Secret": secret,
        **INTERNAL_REQUEST_HEADERS,
    }
    payload: dict = {
        "room_name": room_name,
        "transcript_text": transcript_text,
    }
    if summary_text:
        payload["summary_text"] = summary_text

    async with httpx.AsyncClient(timeout=POST_SUMMARY_TIMEOUT_SECONDS) as client:
        for attempt in range(POST_SUMMARY_MAX_ATTEMPTS):
            try:
                response = await client.post(url, headers=headers, json=payload)
                response.raise_for_status()
                return
            except httpx.HTTPStatusError as error:
                status_code = error.response.status_code
                if status_code >= 500 and attempt < POST_SUMMARY_MAX_ATTEMPTS - 1:
                    delay_seconds = POST_SUMMARY_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                    LOGGER.warning(
                        "post_summary room=%s attempt=%s failed with HTTP %s; retry in %ss",
                        room_name,
                        attempt + 1,
                        status_code,
                        delay_seconds,
                    )
                    await asyncio.sleep(delay_seconds)
                    continue

                LOGGER.error(
                    "post_summary room=%s failed with HTTP %s",
                    room_name,
                    status_code,
                )
                raise
            except httpx.RequestError as error:
                if attempt < POST_SUMMARY_MAX_ATTEMPTS - 1:
                    delay_seconds = POST_SUMMARY_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                    LOGGER.warning(
                        "post_summary room=%s attempt=%s failed: %s; retry in %ss",
                        room_name,
                        attempt + 1,
                        error,
                        delay_seconds,
                    )
                    await asyncio.sleep(delay_seconds)
                    continue

                LOGGER.error(
                    "post_summary room=%s failed after %s attempts: %s",
                    room_name,
                    POST_SUMMARY_MAX_ATTEMPTS,
                    error,
                )
                raise
