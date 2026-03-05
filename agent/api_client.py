"""HTTP API client helpers for CallsBot agent."""

import asyncio
import logging
from urllib.parse import quote

import httpx

LOGGER = logging.getLogger("callsbot.agent.api_client")

CHECK_ROOM_INFO_MAX_ATTEMPTS = 3
CHECK_ROOM_INFO_TIMEOUT_SECONDS = 10.0
CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS = 1
POST_SUMMARY_MAX_RETRIES = 3
POST_SUMMARY_TIMEOUT_SECONDS = 30.0
POST_SUMMARY_RETRY_BASE_DELAY_SECONDS = 1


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
    headers = {"X-Internal-Secret": secret}

    async with httpx.AsyncClient(timeout=CHECK_ROOM_INFO_TIMEOUT_SECONDS) as client:
        for attempt in range(CHECK_ROOM_INFO_MAX_ATTEMPTS):
            try:
                response = await client.get(url, headers=headers)
                if response.status_code == httpx.codes.OK:
                    payload = response.json()
                    return {
                        "has_host": bool(payload.get("has_host", False)),
                        "ai_enabled": bool(payload.get("ai_enabled", False)),
                    }
                LOGGER.warning(
                    "check_room_info room=%s: HTTP %s",
                    room_name,
                    response.status_code,
                )
            except httpx.HTTPError as error:
                LOGGER.warning(
                    "check_room_info room=%s attempt=%s failed: %s",
                    room_name,
                    attempt + 1,
                    error,
                )

            if attempt < CHECK_ROOM_INFO_MAX_ATTEMPTS - 1:
                delay_seconds = CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                await asyncio.sleep(delay_seconds)

    LOGGER.error(
        "check_room_info room=%s failed after %s attempts; skipping room",
        room_name,
        CHECK_ROOM_INFO_MAX_ATTEMPTS,
    )
    return {"has_host": False, "ai_enabled": False}


async def post_summary(
    room_name: str,
    summary_text: str,
    transcript_text: str,
    api_url: str,
    secret: str,
) -> None:
    """POST summary payload to Rails API with retries for transient failures."""

    url = _build_summary_url(api_url=api_url)
    headers = {"X-Internal-Secret": secret}
    payload = {
        "room_name": room_name,
        "summary_text": summary_text,
        "transcript_text": transcript_text,
    }

    async with httpx.AsyncClient(timeout=POST_SUMMARY_TIMEOUT_SECONDS) as client:
        for attempt in range(POST_SUMMARY_MAX_RETRIES + 1):
            try:
                response = await client.post(url, headers=headers, json=payload)
                response.raise_for_status()
                return
            except httpx.HTTPStatusError as error:
                status_code = error.response.status_code
                if status_code >= 500 and attempt < POST_SUMMARY_MAX_RETRIES:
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
                if attempt < POST_SUMMARY_MAX_RETRIES:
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
                    POST_SUMMARY_MAX_RETRIES + 1,
                    error,
                )
                raise
