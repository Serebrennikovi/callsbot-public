import asyncio
import importlib
import sys
import types
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import httpx


def _install_livekit_stubs() -> None:
    livekit = types.ModuleType("livekit")
    rtc = types.ModuleType("livekit.rtc")

    class _TrackKind:
        KIND_AUDIO = "audio"

    class _AudioStream:
        def __init__(self, _track):
            self._track = _track

        def __aiter__(self):
            return self

        async def __anext__(self):
            raise StopAsyncIteration

    rtc.TrackKind = _TrackKind
    rtc.AudioStream = _AudioStream

    agents = types.ModuleType("livekit.agents")

    class _AutoSubscribe:
        AUDIO_ONLY = "audio_only"

    class _JobContext:
        pass

    class _WorkerOptions:
        def __init__(self, **kwargs):
            self.kwargs = kwargs

    class _Cli:
        @staticmethod
        def run_app(*_args, **_kwargs):
            return None

    agents.AutoSubscribe = _AutoSubscribe
    agents.JobContext = _JobContext
    agents.WorkerOptions = _WorkerOptions
    agents.cli = _Cli

    voice = types.ModuleType("livekit.agents.voice")

    class _AgentSession:
        def __init__(self, llm=None, vad=None):
            self.llm = llm
            self.vad = vad
            self.conversation_history = []

        async def start(self, _room, participant=None):
            return participant

        async def close(self):
            return None

    voice.AgentSession = _AgentSession

    plugins = types.ModuleType("livekit.plugins")
    openai = types.ModuleType("livekit.plugins.openai")

    class _STT:
        def __init__(self, *args, **kwargs):
            self.args = args
            self.kwargs = kwargs

        def stream(self):
            raise RuntimeError("not used in integration tests")

    class _RealtimeModel:
        def __init__(self, **kwargs):
            self.kwargs = kwargs

    openai.STT = _STT
    openai.realtime = SimpleNamespace(RealtimeModel=_RealtimeModel)

    silero = types.ModuleType("livekit.plugins.silero")

    class _VAD:
        @staticmethod
        def load():
            return "fake-vad"

    silero.VAD = _VAD
    plugins.openai = openai
    plugins.silero = silero

    livekit.rtc = rtc

    sys.modules["livekit"] = livekit
    sys.modules["livekit.rtc"] = rtc
    sys.modules["livekit.agents"] = agents
    sys.modules["livekit.agents.voice"] = voice
    sys.modules["livekit.plugins"] = plugins
    sys.modules["livekit.plugins.openai"] = openai
    sys.modules["livekit.plugins.silero"] = silero


_install_livekit_stubs()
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
        self.handlers = {}
        self.connect_calls = []

    async def connect(self, auto_subscribe=None):
        self.connect_calls.append(auto_subscribe)

    def on(self, event_name, handler):
        self.handlers[event_name] = handler


class AgentIntegrationTest(unittest.TestCase):
    def run_async(self, coro):
        loop = asyncio.new_event_loop()
        try:
            asyncio.set_event_loop(loop)
            return loop.run_until_complete(coro)
        finally:
            asyncio.set_event_loop(None)
            loop.close()

    def make_agent(self, room_name="room-integration"):
        return agent_module.CallsBotAgent(FakeCtx(room_name=room_name))

    def test_empty_call_skips_summary_post(self):
        agent = self.make_agent("empty-call-room")
        calls = []

        async def fake_generate(_transcript):
            calls.append("generate")
            return "unused summary"

        async def fake_post(*_args, **_kwargs):
            calls.append("post")

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch.object(agent_module, "post_summary", new=fake_post):
                self.run_async(agent._on_shutdown())

        self.assertEqual(calls, [])

    def test_retry_on_500_then_successful_summary_post(self):
        agent = self.make_agent("retry-room")
        agent.stt_buffer.append(text="Host discussed roadmap", speaker="host")
        fake_client = FakeAsyncClient(post_results=[FakeResponse(500), FakeResponse(201)])
        sleep_calls = []

        async def fake_generate(_transcript):
            return "Roadmap summary"

        async def fake_sleep(delay):
            sleep_calls.append(delay)

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch("agent.api_client.httpx.AsyncClient", return_value=fake_client):
                with patch("agent.api_client.asyncio.sleep", new=fake_sleep):
                    with patch.dict(
                        "os.environ",
                        {
                            "RAILS_API_URL": "http://rails.example",
                            "INTERNAL_SECRET": "integration_secret",
                        },
                        clear=False,
                    ):
                        self.run_async(agent._on_shutdown())

        self.assertEqual(len(fake_client.calls), 2)
        self.assertEqual(sleep_calls, [1])
        self.assertEqual(fake_client.calls[0]["url"], "http://rails.example/api/summaries")
        self.assertEqual(
            fake_client.calls[0]["headers"], {"X-Internal-Secret": "integration_secret"}
        )
        self.assertEqual(fake_client.calls[0]["json"]["room_name"], "retry-room")
        self.assertEqual(
            fake_client.calls[0]["json"]["summary_text"], "Roadmap summary"
        )
        self.assertIn(
            "Host discussed roadmap", fake_client.calls[0]["json"]["transcript_text"]
        )

    def test_anonymous_room_is_skipped(self):
        agent = self.make_agent("anonymous-room")
        requests = []

        async def fake_check_room_info(room_name, api_url, secret):
            requests.append(
                {"room_name": room_name, "api_url": api_url, "secret": secret}
            )
            return {"has_host": False, "ai_enabled": True}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = self.run_async(agent.start())

        self.assertFalse(started)
        self.assertFalse(agent._running)
        self.assertEqual(agent.ctx.connect_calls, [test-token])
        self.assertEqual(agent.ctx.room.handlers, {})
        self.assertEqual(agent.ctx.handlers, {})
        self.assertEqual(requests[0]["room_name"], "anonymous-room")

    def test_private_room_ai_disabled_is_skipped(self):
        agent = self.make_agent("private-room")

        async def fake_check_room_info(room_name, api_url, secret):
            return {"has_host": True, "ai_enabled": False}

        with patch.object(agent_module, "check_room_info", new=fake_check_room_info):
            started = self.run_async(agent.start())

        self.assertFalse(started)
        self.assertFalse(agent._running)
        self.assertEqual(agent.ctx.connect_calls, [test-token])
        self.assertEqual(agent.ctx.room.handlers, {})
        self.assertEqual(agent.ctx.handlers, {})


if __name__ == "__main__":
    unittest.main()
