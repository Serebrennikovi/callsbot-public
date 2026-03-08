import asyncio
import unittest
from unittest.mock import patch

import httpx

from agent.api_client import check_room_info, post_summary


class FakeResponse:
    def __init__(self, status_code, payload=None):
        self.status_code = status_code
        self._payload = payload or {}
        self._method = "GET"
        self._url = "http://localhost"

    def json(self):
        return self._payload

    def raise_for_status(self):
        if self.status_code < 400:
            return
        request = httpx.Request(self._method, self._url)
        response = httpx.Response(
            self.status_code,
            request=request,
            json=self._payload,
        )
        raise httpx.HTTPStatusError(
            "HTTP {status}".format(status=self.status_code),
            request=request,
            response=response,
        )


class FakeAsyncClient:
    def __init__(self, get_results=None, post_results=None):
        self._get_results = list(get_results or [])
        self._post_results = list(post_results or [])
        self.calls = []

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        return False

    async def get(self, url, headers=None):
        self.calls.append({"method": "GET", "url": url, "headers": headers})
        result = self._get_results.pop(0)
        if isinstance(result, Exception):
            raise result
        if isinstance(result, FakeResponse):
            result._method = "GET"
            result._url = url
        return result

    async def post(self, url, headers=None, json=None):
        self.calls.append(
            {
                "method": "POST",
                "url": url,
                "headers": headers,
                "json": json,
            }
        )
        result = self._post_results.pop(0)
        if isinstance(result, Exception):
            raise result
        if isinstance(result, FakeResponse):
            result._method = "POST"
            result._url = url
        return result


class CheckRoomInfoTest(unittest.IsolatedAsyncioTestCase):
    async def test_success_returns_payload(self):
        fake_client = FakeAsyncClient(
            get_results=[FakeResponse(200, {"has_host": True, "ai_enabled": True})]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = await check_room_info(
                    room_name="room-1",
                    api_url="http://localhost:3000/",
                    secret="secret",
                )

        self.assertEqual(result, {"has_host": True, "ai_enabled": True})
        self.assertEqual(len(fake_client.calls), 1)
        self.assertEqual(sleep_calls, [])

    async def test_failure_after_retries_returns_skip_payload(self):
        fake_client = FakeAsyncClient(
            get_results=[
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
                result = await check_room_info(
                    room_name="room-2",
                    api_url="http://localhost:3000",
                    secret="secret",
                )

        self.assertEqual(result, {"has_host": False, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 3)
        self.assertEqual(sleep_calls, [1, 2])

    async def test_retry_then_success(self):
        fake_client = FakeAsyncClient(
            get_results=[
                httpx.HTTPError("temporary failure"),
                FakeResponse(200, {"has_host": True, "ai_enabled": False}),
            ]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = await check_room_info(
                    room_name="room-3",
                    api_url="http://localhost:3000",
                    secret="secret",
                )

        self.assertEqual(result, {"has_host": True, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 2)
        self.assertEqual(sleep_calls, [1])

    async def test_401_returns_skip_without_retry(self):
        fake_client = FakeAsyncClient(
            get_results=[FakeResponse(401, {"error": "Unauthorized"})]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = await check_room_info(
                    room_name="room-auth-fail",
                    api_url="http://localhost:3000",
                    secret="wrong",
                )

        self.assertEqual(result, {"has_host": False, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 1)
        self.assertEqual(sleep_calls, [])

    async def test_404_returns_skip_without_retry(self):
        fake_client = FakeAsyncClient(
            get_results=[FakeResponse(404, {"error": "Room not found"})]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = await check_room_info(
                    room_name="room-missing",
                    api_url="http://localhost:3000",
                    secret="secret",
                )

        self.assertEqual(result, {"has_host": False, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 1)
        self.assertEqual(sleep_calls, [])

    async def test_invalid_json_retries_then_skip(self):
        class BadJsonResponse:
            status_code = 200
            def json(self):
                raise ValueError("Invalid JSON")

        fake_client = FakeAsyncClient(
            get_results=[BadJsonResponse(), BadJsonResponse(), BadJsonResponse()]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                result = await check_room_info(
                    room_name="room-bad-json",
                    api_url="http://localhost:3000",
                    secret="secret",
                )

        self.assertEqual(result, {"has_host": False, "ai_enabled": False})
        self.assertEqual(len(fake_client.calls), 3)
        self.assertEqual(sleep_calls, [1, 2])


class PostSummaryTest(unittest.IsolatedAsyncioTestCase):
    async def test_success_posts_summary_once(self):
        fake_client = FakeAsyncClient(post_results=[FakeResponse(201)])
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                await post_summary(
                    room_name="room-1",
                    summary_text="Summary",
                    transcript_text="[host]: hello",
                    api_url="http://localhost:3000/",
                    secret="secret",
                )

        post_calls = [call for call in fake_client.calls if call["method"] == "POST"]
        self.assertEqual(len(post_calls), 1)
        self.assertEqual(post_calls[0]["url"], "http://localhost:3000/api/summaries")
        self.assertEqual(
            post_calls[0]["json"],
            {
                "room_name": "room-1",
                "summary_text": "Summary",
                "transcript_text": "[host]: hello",
            },
        )
        self.assertEqual(
            post_calls[0]["headers"],
            {"X-Internal-Secret": "secret", "X-Forwarded-Proto": "https"},
        )
        self.assertEqual(sleep_calls, [])

    async def test_retry_on_5xx_then_success(self):
        fake_client = FakeAsyncClient(
            post_results=[
                FakeResponse(500),
                FakeResponse(502),
                FakeResponse(503),
                FakeResponse(201),
            ]
        )
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                await post_summary(
                    room_name="room-2",
                    summary_text="Summary",
                    transcript_text="[guest]: hi",
                    api_url="http://localhost:3000",
                    secret="secret",
                )

        post_calls = [call for call in fake_client.calls if call["method"] == "POST"]
        self.assertEqual(len(post_calls), 4)
        self.assertEqual(sleep_calls, [1, 2, 4])

    async def test_success_posts_transcript_only_when_summary_is_none(self):
        fake_client = FakeAsyncClient(post_results=[FakeResponse(201)])
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                await post_summary(
                    room_name="room-no-summary",
                    summary_text=None,
                    transcript_text="[host]: important discussion",
                    api_url="http://localhost:3000/",
                    secret="secret",
                )

        post_calls = [call for call in fake_client.calls if call["method"] == "POST"]
        self.assertEqual(len(post_calls), 1)
        posted_json = post_calls[0]["json"]
        self.assertNotIn("summary_text", posted_json)
        self.assertEqual(posted_json["room_name"], "room-no-summary")
        self.assertEqual(posted_json["transcript_text"], "[host]: important discussion")
        self.assertEqual(sleep_calls, [])

    async def test_401_raises_without_retry(self):
        fake_client = FakeAsyncClient(post_results=[FakeResponse(401)])
        sleep_calls = []

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
            with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                with self.assertRaises(httpx.HTTPStatusError):
                    await post_summary(
                        room_name="room-3",
                        summary_text="Summary",
                        transcript_text="[guest]: hi",
                        api_url="http://localhost:3000",
                        secret="secret",
                    )

        post_calls = [call for call in fake_client.calls if call["method"] == "POST"]
        self.assertEqual(len(post_calls), 1)
        self.assertEqual(sleep_calls, [])


if __name__ == "__main__":
    unittest.main()
