import asyncio
import importlib
import json
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from .livekit_stubs import install_livekit_stubs

install_livekit_stubs()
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


class AgentRealtimeTest(unittest.IsolatedAsyncioTestCase):
    def make_agent(self):
        return agent_module.CallsBotAgent(FakeCtx())

    def parse_last_published(self, agent):
        raw = agent.ctx.room.local_participant.published[-1]
        return json.loads(raw.decode("utf-8"))

    async def test_enable_from_host_starts_realtime_and_confirms_state(self):
        agent = self.make_agent()
        calls = []

        async def fake_start():
            calls.append("start")
            agent.realtime_session = object()
            return True

        with patch.object(agent, "_start_realtime_inner", new=fake_start):
            await agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":true}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )

        self.assertEqual(calls, ["start"])
        self.assertEqual(len(agent.ctx.room.local_participant.published), 1)
        self.assertEqual(
            self.parse_last_published(agent),
            {"type": "ai_speaking_state", "enabled": True},
        )

    async def test_enable_from_host_identity_without_permissions_is_allowed(self):
        agent = self.make_agent()
        calls = []

        async def fake_start():
            calls.append("start")
            agent.realtime_session = object()
            return True

        with patch.object(agent, "_start_realtime_inner", new=fake_start):
            await agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":true}',
                SimpleNamespace(identity="host_qwerty1"),
            )

        self.assertEqual(calls, ["start"])
        self.assertEqual(
            self.parse_last_published(agent),
            {"type": "ai_speaking_state", "enabled": True},
        )

    async def test_disable_from_host_stops_realtime_and_confirms_state(self):
        agent = self.make_agent()
        agent.realtime_session = object()
        calls = []

        async def fake_stop():
            calls.append("stop")
            agent.realtime_session = None
            return True

        with patch.object(agent, "_stop_realtime_inner", new=fake_stop):
            await agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":false}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )

        self.assertEqual(calls, ["stop"])
        self.assertEqual(
            self.parse_last_published(agent),
            {"type": "ai_speaking_state", "enabled": False},
        )

    async def test_enable_from_guest_is_ignored(self):
        agent = self.make_agent()

        await agent._on_data_received(
            b'{"type":"set_ai_speaking","enabled":true}',
            SimpleNamespace(permissions=SimpleNamespace(room_admin=False)),
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    async def test_enable_from_guest_identity_without_permissions_is_ignored(self):
        agent = self.make_agent()

        await agent._on_data_received(
            b'{"type":"set_ai_speaking","enabled":true}',
            SimpleNamespace(identity="guest_qwerty1"),
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    async def test_invalid_json_is_ignored(self):
        agent = self.make_agent()

        await agent._on_data_received(
            b'{"type":"set_ai_speaking","enabled":',
            SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    async def test_unknown_data_message_type_is_ignored(self):
        agent = self.make_agent()

        await agent._on_data_received(
            b'{"type":"unknown","enabled":true}',
            SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])

    def test_is_final_stt_event_accepts_final_transcript_string(self):
        event = SimpleNamespace(type="SpeechEventType.FINAL_TRANSCRIPT")
        self.assertTrue(agent_module._is_final_stt_event(event))

    def test_is_final_stt_event_accepts_final_transcript_enum_shape(self):
        event = SimpleNamespace(type=SimpleNamespace(name="FINAL_TRANSCRIPT"))
        self.assertTrue(agent_module._is_final_stt_event(event))

    def test_is_final_stt_event_rejects_interim_transcript(self):
        event = SimpleNamespace(type="SpeechEventType.INTERIM_TRANSCRIPT")
        self.assertFalse(agent_module._is_final_stt_event(event))

    async def test_start_realtime_uses_transcript_and_system_prompt(self):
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
                started = await agent.start_realtime()

        self.assertTrue(started)
        agent.test-token(max_chars=20000)
        self.assertIn("You are a helpful meeting assistant in a video call.", captured["instructions"])
        self.assertIn("prior transcript", captured["instructions"])
        self.assertIsNotNone(agent.realtime_session)

    async def test_stop_realtime_appends_assistant_history_to_stt_buffer(self):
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

        stopped = await agent.stop_realtime()
        transcript = agent.stt_buffer.get_transcript()

        self.assertTrue(stopped)
        self.assertIn("First answer", transcript)
        self.assertIn("Second answer", transcript)
        self.assertNotIn("Ignore this", transcript)

    async def test_stop_realtime_uses_report_history_fallback(self):
        agent = self.make_agent()

        class FakeSession:
            def __init__(self):
                self.conversation_history = None
                self.report = {
                    "conversation_history": [
                        {"role": "assistant", "text": "Fallback answer from report"}
                    ]
                }

            async def close(self):
                return None

        agent.realtime_session = FakeSession()

        stopped = await agent.stop_realtime()
        transcript = agent.stt_buffer.get_transcript()

        self.assertTrue(stopped)
        self.assertIn("Fallback answer from report", transcript)

    async def test_stop_realtime_returns_false_when_close_times_out(self):
        agent = self.make_agent()

        class FakeSession:
            def __init__(self):
                self.conversation_history = [{"role": "assistant", "text": "Answer before timeout"}]

            async def close(self):
                await asyncio.sleep(0.2)

        agent.realtime_session = FakeSession()

        with patch.object(agent_module, "REALTIME_CLOSE_TIMEOUT_SECONDS", 0.01):
            stopped = await agent.stop_realtime()

        self.assertFalse(stopped)
        self.assertIsNone(agent.realtime_session)

    async def test_stop_realtime_returns_false_when_close_raises(self):
        agent = self.make_agent()

        class FakeSession:
            def __init__(self):
                self.conversation_history = [{"role": "assistant", "text": "Answer before failure"}]

            async def close(self):
                raise RuntimeError("close failed")

        agent.realtime_session = FakeSession()

        stopped = await agent.stop_realtime()
        transcript = agent.stt_buffer.get_transcript()

        self.assertFalse(stopped)
        self.assertIsNone(agent.realtime_session)
        self.assertIn("Answer before failure", transcript)

    async def test_realtime_error_sends_error_state_message(self):
        agent = self.make_agent()

        with patch.object(
            agent_module.lk_openai.realtime,
            "RealtimeModel",
            side_effect=RuntimeError("boom"),
        ):
            await agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":true}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )

        payload = self.parse_last_published(agent)
        self.assertEqual(payload["type"], "ai_speaking_state")
        self.assertFalse(payload["enabled"])
        self.assertEqual(payload["error"], agent_module.AI_UNAVAILABLE_MESSAGE)

    async def test_shutdown_stops_realtime_generates_and_posts_summary(self):
        agent = self.make_agent()
        agent.realtime_session = object()
        agent.stt_buffer.append(text="Discussed launch plan", speaker="Host")
        agent._api_url = "http://rails.example"
        agent._internal_secret = "abc123"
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
                    await agent._on_shutdown()

        self.assertEqual(stop_calls, ["stop"])
        self.assertEqual(posted_payload["room_name"], "room-1")
        self.assertEqual(posted_payload["summary_text"], "Summary text")
        self.assertIn("Discussed launch plan", posted_payload["transcript_text"])
        self.assertEqual(posted_payload["api_url"], "http://rails.example")
        self.assertEqual(posted_payload["secret"], "abc123")

    async def test_shutdown_skips_summary_when_transcript_is_empty(self):
        agent = self.make_agent()
        calls = []

        async def fake_generate(_transcript):
            calls.append("generate")
            return "unused"

        async def fake_post(*_args, **_kwargs):
            calls.append("post")

        with patch.object(agent_module, "generate_summary", new=fake_generate):
            with patch.object(agent_module, "post_summary", new=fake_post):
                await agent._on_shutdown()

        self.assertEqual(calls, [])


    async def test_stop_failure_publishes_error_state(self):
        """T026-H1: stop_realtime failure must publish error, not leave UI hanging."""
        agent = self.make_agent()
        agent.realtime_session = object()

        async def fake_stop():
            return False

        with patch.object(agent, "_stop_realtime_inner", new=fake_stop):
            await agent._on_data_received(
                b'{"type":"set_ai_speaking","enabled":false}',
                SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
            )

        payload = self.parse_last_published(agent)
        self.assertFalse(payload["enabled"])
        self.assertIn("error", payload)

    async def test_data_received_ignored_when_not_running(self):
        """T026-M2: data messages during shutdown must be ignored."""
        agent = self.make_agent()
        agent._running = False

        await agent._on_data_received(
            b'{"type":"set_ai_speaking","enabled":true}',
            SimpleNamespace(permissions=SimpleNamespace(room_admin=True)),
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])
        self.assertIsNone(agent.realtime_session)

    async def test_participant_none_is_ignored(self):
        """Edge case: participant=None must be silently ignored."""
        agent = self.make_agent()

        await agent._on_data_received(
            b'{"type":"set_ai_speaking","enabled":true}',
            None,
        )

        self.assertEqual(agent.ctx.room.local_participant.published, [])


if __name__ == "__main__":
    unittest.main()
