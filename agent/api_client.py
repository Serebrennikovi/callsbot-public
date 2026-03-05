"""HTTP API client helpers for CallsBot agent."""

import asyncio
import logging
from urllib.parse import quote

import httpx

LOGGER = logging.getLogger("callsbot.agent.api_client")

MAX_RETRIES = 3
CHECK_ROOM_INFO_TIMEOUT_SECONDS = 10.0
CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS = 1


def _build_room_info_url(api_url: str, room_name: str) -> str:
    return "{base}/api/rooms/{room_name}/info".format(
        base=api_url.rstrip("/"),
        room_name=quote(room_name, safe=""),
    )


async def check_room_info(room_name: str, api_url: str, secret: str) -> dict:
    """Fetch room info to decide whether the agent should stay in room."""

    url = _build_room_info_url(api_url=api_url, room_name=room_name)
    headers = {"X-Internal-Secret": secret}

    async with httpx.AsyncClient(timeout=CHECK_ROOM_INFO_TIMEOUT_SECONDS) as client:
        for attempt in range(MAX_RETRIES):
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

            if attempt < MAX_RETRIES - 1:
                delay_seconds = CHECK_ROOM_INFO_RETRY_BASE_DELAY_SECONDS * (2**attempt)
                await asyncio.sleep(delay_seconds)

    LOGGER.error(
        "check_room_info room=%s failed after %s attempts; skipping room",
        room_name,
        MAX_RETRIES,
    )
    return {"has_host": False, "ai_enabled": False}

