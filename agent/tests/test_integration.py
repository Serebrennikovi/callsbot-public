import asyncio
import importlib
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import httpx

from .livekit_stubs import install_livekit_stubs

install_livekit_stubs()
if "agent.agent" in sys.modules:
    del sys.modules["agent.agent"]
agent_module = importlib.import_module("agent.agent")


class FakeResponse:
    def __init__(self, status_code, payload=None):
        self.status_code = status_code
        self._payload = payload or {}
        self._method = "POST"
        self._url = "http://localhost"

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


def build_connect_error(url):
    request = httpx.Request("POST", url)
    return httpx.ConnectError("Connection refused", request=request)


class FakeAsyncClient:
    def __init__(self, post_results=None):
        self._post_results = list(post_results or [])
        self.calls = []

    async def __aenter__(self):
        return self

    async def __aexit__(self, exc_type, exc_val, exc_tb):
        return False

    async def post(self, url, headers=None, json=None):
        self.calls.append({"url": url, "headers": headers, "json": json})
        assert self._post_results, (
            f"Unexpected extra POST to {url} (call #{len(self.calls)})"
        )
        result = self._post_results.pop(0)
        if isinstance(result, Exception):
            raise result
        if isinstance(result, FakeResponse):
            result._method = "POST"
            result._url = url
        return result


class FakeLocalParticipant:
    async def publish_data(self, payload=None, **kwargs):
        return payload or kwargs.get("payload")


class FakeRoom:
    def __init__(self, name):
        self.name = name
        self.local_participant = FakeLocalParticipant()
        self.handlers = {}

    def on(self, event_name, handler):
        self.handlers[event_name] = handler


class FakeCtx:
    def __init__(self, room_name="room-integration"):
        self.room = FakeRoom(room_name)
        self.job = SimpleNamespace(room=SimpleNamespace(name=room_name))
        self.handlers = {}
        self.connect_calls = []

    async def connect(self, auto_subscribe=None):
        self.connect_calls.append(auto_subscribe)

    def on(self, event_name, handler):
        self.handlers[event_name] = handler


class FakeCtxWithAddShutdownCallback(FakeCtx):
    def __init__(self, room_name="room-integration"):
        super().__init__(room_name=room_name)
        self.shutdown_callbacks = []

    def add_shutdown_callback(self, callback):
        self.shutdown_callbacks.append(callback)


class AgentIntegrationTest(unittest.IsolatedAsyncioTestCase):
    def make_agent(self, room_name="room-integration", ctx_cls=FakeCtx):
        return agent_module.CallsBotAgent(ctx_cls(room_name=room_name))

    async def test_start_registers_shutdown_handler_for_supported_rooms(self):
        agent = self.make_agent("hosted-room")

        async def fake_check_room_info(room_name, api_url, secret):
            self.assertEqual(room_name, "hosted-room")
            self.assertTrue(api_url.startswith("http://"))
            self.assertIsInstance(secret, str)
            return {"has_host": True, "ai_enabled": True}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = await agent.start()

        self.assertTrue(started)
        self.assertEqual(agent.ctx.connect_calls, [test-token])
        self.assertIn("shutdown", agent.ctx.handlers)
        shutdown_handler = agent.ctx.handlers["shutdown"]
        self.assertTrue(callable(shutdown_handler))
        shutdown_handler()
        await asyncio.sleep(0)
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())

    async def test_start_registers_async_shutdown_callback_when_ctx_supports_it(self):
        agent = self.make_agent(
            "hosted-room-add-shutdown",
            ctx_cls=FakeCtxWithAddShutdownCallback,
        )

        async def fake_check_room_info(room_name, api_url, secret):
            self.assertEqual(room_name, "hosted-room-add-shutdown")
            self.assertTrue(api_url.startswith("http://"))
            self.assertIsInstance(secret, str)
            return {"has_host": True, "ai_enabled": True}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = await agent.start()

        self.assertTrue(started)
        self.assertEqual(agent.ctx.connect_calls, [test-token])
        self.assertEqual(len(agent.ctx.shutdown_callbacks), 1)
        await agent.ctx.shutdown_callbacks[0]()
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())

    async def test_empty_call_skips_summary_post(self):
        agent = self.make_agent("empty-call-room")
        calls = []

        async def fake_generate(_transcript):
            calls.append("generate")
            return "unused summary"

        async def fake_post(*_args, **_kwargs):
            calls.append("post")

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch.object(agent_module, "post_summary", new=fake_post):
                await agent._on_shutdown()

        self.assertEqual(calls, [])
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())

    async def test_shutdown_callback_is_idempotent_when_called_twice(self):
        agent = self.make_agent("double-shutdown-room")
        pipeline_calls = []

        async def fake_pipeline():
            pipeline_calls.append("run")

        with patch.object(agent, "_run_shutdown_summary_pipeline", new=fake_pipeline):
            await agent._on_shutdown()
            await agent._on_shutdown()

        self.assertEqual(pipeline_calls, ["run"])
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())

    async def test_retry_on_500_then_successful_summary_post(self):
        agent = self.make_agent("retry-room")
        agent.stt_buffer.append(text="Host discussed roadmap", speaker="host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        fake_client = FakeAsyncClient(post_results=[FakeResponse(500), FakeResponse(201)])
        sleep_calls = []

        async def fake_generate(_transcript):
            return "Roadmap summary"

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                    await agent._on_shutdown()

        self.assertEqual(len(fake_client.calls), 2)
        self.assertEqual(sleep_calls, [1])
        self.assertEqual(fake_client.calls[0]["url"], "http://rails.example/api/summaries")
        self.assertEqual(
            fake_client.calls[0]["headers"],
            {
                "X-Internal-Secret": "integration_secret",
                "X-Forwarded-Proto": "https",
            },
        )
        self.assertEqual(fake_client.calls[0]["json"]["room_name"], "retry-room")
        self.assertEqual(
            fake_client.calls[0]["json"]["summary_text"], "Roadmap summary"
        )
        self.assertIn(
            "Host discussed roadmap", fake_client.calls[0]["json"]["transcript_text"]
        )

    async def test_retry_exhaustion_all_attempts_fail(self):
        agent = self.make_agent("exhaust-room")
        agent.stt_buffer.append(text="Content for exhaust test", speaker="host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        fake_client = FakeAsyncClient(
            post_results=[
                FakeResponse(500),
                FakeResponse(500),
                FakeResponse(500),
                FakeResponse(500),
            ]
        )
        sleep_calls = []

        async def fake_generate(_transcript):
            return "Exhaust summary"

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                    # _on_shutdown catches the exception internally — should not raise
                    await agent._on_shutdown()

        # All 4 attempts were made
        self.assertEqual(len(fake_client.calls), 4)
        # Exponential backoff: sleep(1), sleep(2), sleep(4) — no sleep after final attempt
        self.assertEqual(sleep_calls, [1, 2, 4])

    async def test_network_error_retries_then_caught_by_shutdown(self):
        agent = self.make_agent("network-err-room")
        agent.stt_buffer.append(text="Content for network test", speaker="host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        summary_url = "http://rails.example/api/summaries"
        fake_client = FakeAsyncClient(
            post_results=[
                build_connect_error(summary_url),
                build_connect_error(summary_url),
                build_connect_error(summary_url),
                build_connect_error(summary_url),
            ]
        )
        sleep_calls = []

        async def fake_generate(_transcript):
            return "Network error summary"

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                    await agent._on_shutdown()

        # All 4 attempts were made
        self.assertEqual(len(fake_client.calls), 4)
        # Exponential backoff: sleep(1), sleep(2), sleep(4)
        self.assertEqual(sleep_calls, [1, 2, 4])

    async def test_shutdown_with_active_realtime_session_stops_and_posts_summary(self):
        agent = self.make_agent("realtime-shutdown-room")
        agent.stt_buffer.append(text="Host discussed launch checklist", speaker="host")
        agent.realtime_session = object()
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        fake_client = FakeAsyncClient(post_results=[FakeResponse(201)])
        stop_calls = []

        async def fake_stop():
            stop_calls.append("stop")
            agent.stt_buffer.append(
                text="Assistant confirmed launch readiness", speaker="CallsBot AI"
            )
            agent.realtime_session = None
            return True

        async def fake_generate(transcript):
            self.assertIn("Host discussed launch checklist", transcript)
            self.assertIn("Assistant confirmed launch readiness", transcript)
            return "Launch summary"

        with patch.object(agent, "stop_realtime", new=fake_stop):
            with patch.object(agent_module, "generate_summary", new=fake_generate):
                with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                    await agent._on_shutdown()

        self.assertEqual(stop_calls, ["stop"])
        self.assertEqual(len(fake_client.calls), 1)
        posted_json = fake_client.calls[0]["json"]
        self.assertEqual(posted_json["room_name"], "realtime-shutdown-room")
        self.assertEqual(posted_json["summary_text"], "Launch summary")
        self.assertIn("Host discussed launch checklist", posted_json["transcript_text"])
        self.assertIn(
            "Assistant confirmed launch readiness", posted_json["transcript_text"]
        )

    async def test_transcript_posted_even_when_summary_generation_fails(self):
        agent = self.make_agent("summary-fail-room")
        agent.stt_buffer.append(text="Important discussion point", speaker="host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        fake_client = FakeAsyncClient(post_results=[FakeResponse(201)])

        async def fake_generate(_transcript):
            return None  # Summary generation failed

        async def fake_sleep(delay):
            pass

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                    await agent._on_shutdown()

        self.assertEqual(len(fake_client.calls), 1)
        posted_json = fake_client.calls[0]["json"]
        self.assertEqual(posted_json["room_name"], "summary-fail-room")
        self.assertNotIn("summary_text", posted_json)
        self.assertIn("Important discussion point", posted_json["transcript_text"])

    async def test_summary_generation_timeout_posts_transcript_only(self):
        agent = self.make_agent("summary-timeout-room")
        agent.stt_buffer.append(text="Timeout discussion", speaker="host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "integration_secret"
        fake_client = FakeAsyncClient(post_results=[FakeResponse(201)])

        async def fake_generate(_transcript):
            await asyncio.sleep(0.2)
            return "late summary"

        with patch.object(agent_module, "SUMMARY_GENERATION_TIMEOUT_SECONDS", 0.01):
            with patch.object(agent_module, "generate_summary", new=fake_generate):
                with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                    await agent._on_shutdown()

        self.assertEqual(len(fake_client.calls), 1)
        posted_json = fake_client.calls[0]["json"]
        self.assertEqual(posted_json["room_name"], "summary-timeout-room")
        self.assertNotIn("summary_text", posted_json)
        self.assertIn("Timeout discussion", posted_json["transcript_text"])

    async def test_shutdown_timeout_does_not_block_agent_stop(self):
        agent = self.make_agent("shutdown-timeout-room")
        pipeline_calls = []

        async def fake_pipeline():
            pipeline_calls.append("started")
            await asyncio.sleep(0.2)

        with patch.object(agent_module, "SHUTDOWN_TIMEOUT_SECONDS", 0.01):
            with patch.object(agent, "_run_shutdown_summary_pipeline", new=fake_pipeline):
                await asyncio.wait_for(agent._on_shutdown(), timeout=0.3)

        self.assertEqual(pipeline_calls, ["started"])
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())

    async def test_shutdown_cancels_pending_audio_tasks(self):
        agent = self.make_agent("audio-cleanup-room")
        blocker = asyncio.Event()

        async def pending_audio_task():
            await blocker.wait()

        task = asyncio.create_task(pending_audio_task())
        agent._audio_tasks.append(task)

        await agent._on_shutdown()

        self.assertTrue(task.cancelled(), "pending audio task must be cancelled on shutdown")

    async def test_room_ai_disabled_is_skipped(self):
        agent = self.make_agent("ai-off-room")
        requests = []

        async def fake_check_room_info(room_name, api_url, secret):
            requests.append(
                {"room_name": room_name, "api_url": api_url, "secret": secret}
            )
            return {"has_host": True, "ai_enabled": False}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = await agent.start()

        self.assertFalse(started)
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())
        # After N1 fix: connect() is NOT called for skipped rooms
        self.assertEqual(agent.ctx.connect_calls, [])
        self.assertEqual(agent.ctx.room.handlers, {})
        self.assertEqual(agent.ctx.handlers, {})
        self.assertEqual(requests[0]["room_name"], "ai-off-room")

    async def test_anonymous_room_no_host_is_skipped(self):
        agent = self.make_agent("anonymous-room")
        requests = []

        async def fake_check_room_info(room_name, api_url, secret):
            requests.append(
                {"room_name": room_name, "api_url": api_url, "secret": secret}
            )
            return {"has_host": False, "ai_enabled": True}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = await agent.start()

        self.assertFalse(started)
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())
        self.assertEqual(agent.ctx.connect_calls, [])
        self.assertEqual(agent.ctx.room.handlers, {})
        self.assertEqual(agent.ctx.handlers, {})
        self.assertEqual(requests[0]["room_name"], "anonymous-room")

    async def test_private_room_ai_disabled_is_skipped(self):
        agent = self.make_agent("private-room")

        async def fake_check_room_info(room_name, api_url, secret):
            return {"has_host": True, "ai_enabled": False}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = await agent.start()

        self.assertFalse(started)
        self.assertFalse(agent._running)
        self.assertTrue(agent._stop_event.is_set())
        # After N1 fix: connect() is NOT called for skipped rooms
        self.assertEqual(agent.ctx.connect_calls, [])
        self.assertEqual(agent.ctx.room.handlers, {})
        self.assertEqual(agent.ctx.handlers, {})


if __name__ == "__main__":
    unittest.main()
