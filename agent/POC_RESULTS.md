# CLB-T020 PoC Results: AI Pipeline

## Scope

PoC implementation file: `agent/poc_agent.py`

Validated in code:
- STT-only runtime with Whisper STT stream per subscribed audio track.
- Dynamic start/stop of Realtime `AgentSession` from room data messages.
- Transcript injection into Realtime instructions.
- Graceful session close path and return to STT-only mode.

## Exact API Used (livekit-agents / plugins)

### Worker / Room lifecycle
- `livekit.agents.cli.run_app(...)`
- `livekit.agents.WorkerOptions(entrypoint_fnc=..., agent_name=...)`
- `livekit.agents.JobContext.connect(auto_subscribe=AutoSubscribe.AUDIO_ONLY)`
- `JobContext.on("shutdown", handler)` (with fallback event registration helper)
- `Room.on("track_subscribed", handler)`
- `Room.on("data_received", handler)`
- `room.local_participant.publish_data(...)`

### STT pipeline
- `livekit.plugins.openai.STT(model="whisper-1")`
- `stt.stream()`
- `livekit.rtc.AudioStream(track)`
- STT stream push methods (runtime-compatible adapter):
  - `stream.push_frame(frame)` or
  - `stream.push_audio(frame)` or
  - `stream.write(frame)`
- STT event parsing (runtime-compatible adapter):
  - `event.text` or `event.alternatives[0].text`
  - `event.type` / `event.is_final`

### Realtime pipeline
- `livekit.plugins.openai.realtime.RealtimeModel(...)`
- `livekit.agents.voice.AgentSession(llm=..., vad=...)`
- `session.start(room, participant=None)` with fallback `session.start(room)`
- Graceful close methods (runtime-compatible adapter):
  - `session.aclose()` or
  - `session.close()`
- History extraction (runtime-compatible adapter):
  - `session.conversation_history` or
  - `session.report.conversation_history`

### VAD
- `livekit.plugins.silero.VAD.load()`

## Acceptance Matrix (CLB-T020)

- [x] Whisper STT subscription path implemented for all audio tracks.
- [x] Speaker identity captured from participant identity (`participant.identity`).
- [x] Transcript buffer implemented (`SttBuffer` in PoC file).
- [x] Dynamic Realtime `AgentSession` creation implemented.
- [x] STT transcript injection into Realtime `instructions` implemented (`max 20k chars`).
- [x] Graceful Realtime close path implemented (`aclose/close` adapter).
- [x] Return to STT-only mode implemented after close.
- [x] API fixed and documented in this file.
- [x] PoC behavior documented (this report + code comments).

## Must-have / Nice-to-have Status

Current status in repository:
- Must-have: **implemented in code**, requires live run against LiveKit + OpenAI keys for runtime confirmation.
- Nice-to-have: implemented with compatibility adapters; runtime confirmation pending for exact SDK version in environment.

## Manual Runtime Verification

1. Prepare environment:
   - `python3.10+`
   - `pip install -r agent/requirements.txt`
   - copy `agent/.env.example` -> `.env` and fill keys
2. Start LiveKit dev server (`livekit-server --dev`).
3. Run worker:
   - `python agent/poc_agent.py dev`
4. Join room with at least 2 participants and speak.
5. Send room data message from host:
   - `{"type":"set_ai_speaking","enabled":true}`
6. Verify:
   - Realtime starts, agent responds with transcript-aware context.
7. Send disable:
   - `{"type":"set_ai_speaking","enabled":false}`
8. Verify:
   - Realtime closes cleanly, STT logs continue.

## Notes

- The local coding environment for this turn does not include `livekit-agents` and uses `Python 3.7.2`, so a real LiveKit/OpenAI runtime execution was not possible here.
- PoC code is prepared to run once Python 3.10+ and dependencies are available.
