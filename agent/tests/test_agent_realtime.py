import asyncio
import importlib
import json
import sys
import types
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch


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
            raise RuntimeError("not used in realtime unit tests")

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


class FakeLocalParticipant:
    def __init__(self):
        self.published = []

    async def publish_data(self, payload=None, **kwargs):
        data = payload if payload is not None else kwargs.get("payload")
        self.published.append(data)


class FakeRoom:
    def __init__(self):
        self.name = "room-1"
        self.local_participant = FakeLocalParticipant()


class FakeCtx:
    def __init__(self):
        self.room = FakeRoom()


class AgentRealtimeTest(unittest.TestCase):
    def run_async(self, coro):
        loop = asyncio.new_event_loop()
        try:
            asyncio.set_event_loop(loop)
            return loop.run_until_complete(coro)
        finally:
            asyncio.set_event_loop(None)
            loop.close()

    def make_agent(self):
        return agent_module.CallsBotAgent(FakeCtx())

    def parse_last_published(self, agent):
        raw = agent.ctx.room.local_participant.published[-1]
        return json.loads(raw.decode("utf-8"))

    def test_enable_from_host_starts_realtime_and_confirms_state(self):
        agent = self.make_agent()
        calls = []

        async def fake_start():
            calls.append("start")
            agent.realtime_session = object()
            return True

        with patch.object(agent, "start_realtime", new=fake_start):
            self.run_async(
                agent._on_data_received(
                    b'{"type":"set_ai_speaking","enabled":true}',
                    SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
                )
            )

        self.assertEqual(calls, ["start"])
        self.assertEqual(len(agent.ctx.room.local_participant.published), 1)
        self.assertEqual(
            self.parse_last_published(agent),
            {"type": "ai_speaking_state", "enabled": True},
        )

    def test_disable_from_host_stops_realtime_and_confirms_state(self):
        agent = self.make_agent()
        agent.realtime_session = object()
        calls = []

        async def fake_stop():
            calls.append("stop")
            agent.realtime_session = None
            return True

        with patch.object(agent, "stop_realtime", new=fake_stop):
            self.run_async(
                agent._on_data_received(
                    b'{"type":"set_ai_speaking","enabled":false}',
                    SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
                )
            )

        self.assertEqual(calls, ["stop"])
        self.assertEqual(
            self.parse_last_published(agent),
            {"type": "ai_speaking_state", "enabled": False},
        )

    def test_enable_from_guest_is_ignored(self):
        agent = self.make_agent()

        self.run_async(
            agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":true}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=False)),
            )
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    def test_invalid_json_is_ignored(self):
        agent = self.make_agent()

        self.run_async(
            agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    def test_unknown_data_message_type_is_ignored(self):
        agent = self.make_agent()

        self.run_async(
            agent._on_data_received(
                b'{"type":"unknown","enabled":true}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    def test_start_realtime_uses_transcript_and_system_prompt(self):
        agent = self.make_agent()
        captured = {}

        class FakeRealtimeModel:
            def __init__(self, **kwargs):
                captured.update(kwargs)

        class FakeSession:
            def __init__(self, llm=None, vad=None):
                self.llm = llm
                self.vad = vad
                self.conversation_history = []

            async def start(self, _room, participant=None):
                return participant

        agent.stt_buffer.get_transcript = Mock(return_value="prior transcript")

        with patch.object(
            agent_module.lk_openai.realtime,
            "RealtimeModel",
            new=FakeRealtimeModel,
        ):
            with patch.object(agent_module, "AgentSession", new=FakeSession):
                started = self.run_async(agent.start_realtime())

        self.assertTrue(started)
        agent.test-token(max_chars=20000)
        self.assertIn("You are a helpful meeting assistant in a video call.", captured["instructions"])
        self.assertIn("prior transcript", captured["instructions"])
        self.assertIsNotNone(agent.realtime_session)

    def test_stop_realtime_appends_assistant_history_to_stt_buffer(self):
        agent = self.make_agent()

        class FakeSession:
            def __init__(self):
                self.conversation_history = [
                    {"role": "assistant", "text": "First answer"},
                    {"role": "user", "text": "Ignore this"},
                    {
                        "role": "assistant",
                        "content": [{"text": "Second"}, {"text": "answer"}],
                    },
                ]

            async def close(self):
                return None

        agent.realtime_session = FakeSession()

        stopped = self.run_async(agent.stop_realtime())
        transcript = agent.stt_buffer.get_transcript()

        self.assertTrue(stopped)
        self.assertIn("First answer", transcript)
        self.assertIn("Second answer", transcript)
        self.assertNotIn("Ignore this", transcript)

    def test_realtime_error_sends_error_state_message(self):
        agent = self.make_agent()

        with patch.object(
            agent_module.lk_openai.realtime,
            "RealtimeModel",
            side_effect=RuntimeError("boom"),
        ):
            self.run_async(
                agent._on_data_received(
                    b'{"type":"set_ai_speaking","enabled":true}',
                    SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
                )
            )

        payload = self.parse_last_published(agent)
        self.assertEqual(payload["type"], "ai_speaking_state")
        self.assertFalse(payload["enabled"])
        self.assertEqual(payload["error"], agent_module.AI_UNAVAILABLE_MESSAGE)

    def test_shutdown_stops_realtime_generates_and_posts_summary(self):
        agent = self.make_agent()
        agent.realtime_session = object()
        agent.stt_buffer.append(text="Discussed launch plan", speaker="Host")
        stop_calls = []
        posted_payload = {}

        async def fake_stop():
            stop_calls.append("stop")
            agent.realtime_session = None
            return True

        async def fake_generate(transcript):
            self.assertIn("Discussed launch plan", transcript)
            return "Summary text"

        async def fake_post(room_name, summary_text, transcript_text, api_url, secret):
            posted_payload.update(
                {
                    "room_name": room_name,
                    "summary_text": summary_text,
                    "transcript_text": transcript_text,
                    "api_url": api_url,
                    "secret": secret,
                }
            )

        with patch.object(agent, "stop_realtime", new=fake_stop):
            with patch.object(agent_module, "generate_summary", new=fake_generate):
                with patch.object(agent_module, "post_summary", new=fake_post):
                    with patch.dict(
                        "os.environ",
                        {"RAILS_API_URL": "http://rails.example", "INTERNAL_SECRET": "abc123"},
                        clear=False,
                    ):
                        self.run_async(agent._on_shutdown())

        self.assertEqual(stop_calls, ["stop"])
        self.assertEqual(posted_payload["room_name"], "room-1")
        self.assertEqual(posted_payload["summary_text"], "Summary text")
        self.assertIn("Discussed launch plan", posted_payload["transcript_text"])
        self.assertEqual(posted_payload["api_url"], "http://rails.example")
        self.assertEqual(posted_payload["secret"], "abc123")

    def test_shutdown_skips_summary_when_transcript_is_empty(self):
        agent = self.make_agent()
        calls = []

        async def fake_generate(_transcript):
            calls.append("generate")
            return "unused"

        async def fake_post(*_args, **_kwargs):
            calls.append("post")

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch.object(agent_module, "post_summary", new=fake_post):
                self.run_async(agent._on_shutdown())

        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()
