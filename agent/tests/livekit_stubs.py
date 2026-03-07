"""Shared LiveKit SDK stubs for unit tests."""

import sys
import types
from types import SimpleNamespace


def install_livekit_stubs() -> None:
    """Install fake livekit modules so agent code can be imported without the real SDK."""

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
            raise RuntimeError("not used in unit tests")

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
