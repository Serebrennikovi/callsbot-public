"""Tests for CallsBotAgent._consume_track STT pipeline."""

import asyncio
import importlib
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from .livekit_stubs import install_livekit_stubs

install_livekit_stubs()
if "agent.agent" in sys.modules:
    del sys.modules["agent.agent"]
agent_module = importlib.import_module("agent.agent")


class FakeAudioStream:
    """Yields audio frames then stops.

    Each iteration yields control to the event loop so the concurrent
    STT reader task gets a chance to process events.
    """

    def __init__(self, frames):
        self._frames = list(frames)
        self._closed = False

    def __aiter__(self):
        return self

    async def __anext__(self):
        # Yield control so the reader task can process STT events
        await asyncio.sleep(0)
        if not self._frames:
            raise StopAsyncIteration
        return self._frames.pop(0)

    async def aclose(self):
        self._closed = True


class FakeSttStream:
    """Records pushed frames and yields STT events."""

    def __init__(self, events):
        self._events = list(events)
        self.pushed_frames = []
        self._closed = False

    def push_frame(self, frame):
        self.pushed_frames.append(frame)

    def __aiter__(self):
        return self

    async def __anext__(self):
        if not self._events:
            raise StopAsyncIteration
        return self._events.pop(0)

    async def aclose(self):
        self._closed = True


class FakeSTT:
    """Injects a FakeSttStream via .stream()."""

    def __init__(self, stt_stream):
        self._stt_stream = stt_stream

    def stream(self):
        return self._stt_stream


class FakeCtx:
    def __init__(self):
        self.room = SimpleNamespace(name="test-room")
        self.job = SimpleNamespace(room=SimpleNamespace(name="test-room"))


class ConsumeTrackTest(unittest.IsolatedAsyncioTestCase):
    def make_agent(self, stt_stream):
        agent = agent_module.CallsBotAgent(FakeCtx())
        agent.stt = FakeSTT(stt_stream)
        return agent

    async def test_final_stt_events_recorded_in_buffer(self):
        """Final STT events should be appended to stt_buffer."""
        stt_events = [
            SimpleNamespace(type="final", text="Hello world", is_final=True),
            SimpleNamespace(type="final", text="Second segment", is_final=True),
        ]
        audio_frames = [
            SimpleNamespace(frame=b"frame1"),
            SimpleNamespace(frame=b"frame2"),
        ]
        stt_stream = FakeSttStream(stt_events)
        agent = self.make_agent(stt_stream)
        fake_audio = FakeAudioStream(audio_frames)

        with patch.object(agent_module.rtc, "AudioStream", return_value=fake_audio):
            await agent._consume_track(track="fake-track", speaker="Alice")

        transcript = agent.stt_buffer.get_transcript()
        self.assertIn("Hello world", transcript)
        self.assertIn("Second segment", transcript)
        self.assertIn("[Alice]", transcript)

    async def test_intermediate_events_are_skipped(self):
        """Non-final STT events should not appear in buffer."""
        stt_events = [
            SimpleNamespace(type="partial", text="partial text", is_final=False),
            SimpleNamespace(type="final", text="final text", is_final=True),
        ]
        audio_frames = [SimpleNamespace(frame=b"frame1")]
        stt_stream = FakeSttStream(stt_events)
        agent = self.make_agent(stt_stream)
        fake_audio = FakeAudioStream(audio_frames)

        with patch.object(agent_module.rtc, "AudioStream", return_value=fake_audio):
            await agent._consume_track(track="fake-track", speaker="Bob")

        transcript = agent.stt_buffer.get_transcript()
        self.assertNotIn("partial text", transcript)
        self.assertIn("final text", transcript)

    async def test_frames_are_pushed_to_stt_stream(self):
        """Audio frames should be pushed to the STT stream."""
        stt_events = []
        audio_frames = [
            SimpleNamespace(frame=b"audio1"),
            SimpleNamespace(frame=b"audio2"),
            SimpleNamespace(frame=b"audio3"),
        ]
        stt_stream = FakeSttStream(stt_events)
        agent = self.make_agent(stt_stream)
        fake_audio = FakeAudioStream(audio_frames)

        with patch.object(agent_module.rtc, "AudioStream", return_value=fake_audio):
            await agent._consume_track(track="fake-track", speaker="Carol")

        self.assertEqual(stt_stream.pushed_frames, [b"audio1", b"audio2", b"audio3"])

    async def test_cleanup_on_cancellation(self):
        """Both STT stream and AudioStream should be closed on cancellation."""

        class SlowAudioStream:
            def __init__(self):
                self.closed = False

            def __aiter__(self):
                return self

            async def __anext__(self):
                await asyncio.sleep(10)
                return SimpleNamespace(frame=b"x")

            async def aclose(self):
                self.closed = True

        stt_stream = FakeSttStream([])
        agent = self.make_agent(stt_stream)
        slow_audio = SlowAudioStream()

        with patch.object(agent_module.rtc, "AudioStream", return_value=slow_audio):
            task = asyncio.create_task(
                agent._consume_track(track="fake-track", speaker="Dave")
            )
            await asyncio.sleep(0.05)
            task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                pass

        self.assertTrue(stt_stream._closed, "STT stream should be closed")
        self.assertTrue(slow_audio.closed, "AudioStream should be closed")

    async def test_audio_stream_closed_in_finally(self):
        """AudioStream.aclose() should be called even on normal completion."""
        stt_stream = FakeSttStream([])
        agent = self.make_agent(stt_stream)
        fake_audio = FakeAudioStream([])

        with patch.object(agent_module.rtc, "AudioStream", return_value=fake_audio):
            await agent._consume_track(track="fake-track", speaker="Eve")

        self.assertTrue(stt_stream._closed, "STT stream should be closed")
        self.assertTrue(fake_audio._closed, "AudioStream should be closed")


if __name__ == "__main__":
    unittest.main()
