import asyncio
import unittest
from unittest.mock import patch

import httpx

from agent.api_client import check_room_info


class FakeResponse:
    def __init__(self, status_code, payload):
        self.status_code = status_code
        self._payload = payload

    def json(self):
        return self._payload


class FakeAsyncClient:
    def __init__(self, results):
        self._results = list(results)
        self.calls = []

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        return False

    async def get(self, url, headers=None):
        self.calls.append({"url": url, "headers": headers})
        result = self._results.pop(0)
        if isinstance(result, Exception):
            raise result
        return result


class CheckRoomInfoTest(unittest.TestCase):
    def run_async(self, coro):
        loop = asyncio.new_event_loop()
        try:
            asyncio.set_event_loop(loop)
            return loop.run_until_complete(coro)
        finally:
            asyncio.set_event_loop(None)
            loop.close()

    def test_success_returns_payload(self):
        fake_client = FakeAsyncClient(
            [FakeResponse(200, {"has_host": True, "ai_enabled": True})]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = self.run_async(
                    check_room_info(
                        room_name="room-1",
                        api_url="http://localhost:3000/",
                        secret="secret",
                    )
                )

        self.assertEqual(result, {"has_host": True, "ai_enabled": True})
        self.assertEqual(len(fake_client.calls), 1)
        self.assertEqual(sleep_calls, [])

    def test_failure_after_retries_returns_skip_payload(self):
        fake_client = FakeAsyncClient(
            [
                httpx.HTTPError("attempt-1"),
                httpx.HTTPError("attempt-2"),
                httpx.HTTPError("attempt-3"),
            ]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = self.run_async(
                    check_room_info(
                        room_name="room-2",
                        api_url="http://localhost:3000",
                        secret="secret",
                    )
                )

        self.assertEqual(result, {"has_host": False, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 3)
        self.assertEqual(sleep_calls, [1, 2])

    def test_retry_then_success(self):
        fake_client = FakeAsyncClient(
            [
                httpx.HTTPError("temporary failure"),
                FakeResponse(200, {"has_host": True, "ai_enabled": False}),
            ]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = self.run_async(
                    check_room_info(
                        room_name="room-3",
                        api_url="http://localhost:3000",
                        secret="secret",
                    )
                )

        self.assertEqual(result, {"has_host": True, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 2)
        self.assertEqual(sleep_calls, [1])


if __name__ == "__main__":
    unittest.main()

