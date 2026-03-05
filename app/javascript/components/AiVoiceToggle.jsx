import React from 'react';
import { useRoomContext } from '@livekit/components-react';
import { DataPacket_Kind, RoomEvent } from 'livekit-client';

const AI_ACK_TIMEOUT_MS = 5000;
const decoder = new TextDecoder();
const encoder = new TextEncoder();

export default function AiVoiceToggle({ isHost, aiEnabled = true }) {
  const room = useRoomContext();
  const [aiSpeaking, setAiSpeaking] = React.useState(false);
  const [aiPending, setAiPending] = React.useState(false);
  const pendingTimeoutRef = React.useRef(null);

  const clearPendingTimeout = React.useCallback(() => {
    if (pendingTimeoutRef.current) {
      clearTimeout(pendingTimeoutRef.current);
      pendingTimeoutRef.current = null;
    }
  }, []);

  React.useEffect(() => () => clearPendingTimeout(), [clearPendingTimeout]);

  React.useEffect(() => {
    const handleDataReceived = (payload, _participant, kind) => {
      if (kind !== undefined && kind !== DataPacket_Kind.RELIABLE) {
        return;
      }

      let message;
      try {
        message = JSON.parse(decoder.decode(payload));
      } catch {
        return;
      }

      if (message?.type !== 'ai_speaking_state') {
        return;
      }

      if (typeof message.enabled === 'boolean') {
        setAiSpeaking(message.enabled);
        setAiPending(false);
        clearPendingTimeout();
      }

      if (message.error) {
        console.error('[AiVoiceToggle] AI agent error:', message.error);
      }
    };

    room.on(RoomEvent.DataReceived, handleDataReceived);
    return () => {
      room.off(RoomEvent.DataReceived, handleDataReceived);
    };
  }, [room, clearPendingTimeout]);

  if (!aiEnabled) {
    return null;
  }

  const setAiEnabled = async (enabled) => {
    if (aiPending) return;

    setAiPending(true);
    clearPendingTimeout();

    pendingTimeoutRef.current = setTimeout(() => {
      setAiPending((wasPending) => {
        if (wasPending) {
          console.warn('[AiVoiceToggle] AI agent did not acknowledge state change within 5 seconds');
        }
        return false;
      });
      pendingTimeoutRef.current = null;
    }, AI_ACK_TIMEOUT_MS);

    try {
      // In LiveKit JS v2, reliable=true maps to DataPacket_Kind.RELIABLE.
      await room.localParticipant.publishData(
        encoder.encode(JSON.stringify({ type: 'set_ai_speaking', enabled })),
        { reliable: true }
      );
    } catch (error) {
      clearPendingTimeout();
      setAiPending(false);
      console.error('[AiVoiceToggle] Failed to publish set_ai_speaking:', error);
    }
  };

  if (!isHost) {
    return aiSpeaking ? (
      <span className="inline-flex items-center px-3 h-10 rounded-full bg-emerald-500/20 text-emerald-300 text-sm font-medium">
        AI Active
      </span>
    ) : null;
  }

  return (
    <button
      onClick={() => setAiEnabled(!aiSpeaking)}
      disabled={aiPending}
      className={`flex items-center justify-center px-5 h-14 rounded-full font-medium transition-all duration-200 disabled:cursor-not-allowed ${
        aiSpeaking
          ? 'bg-indigo-600 hover:bg-indigo-700 disabled:bg-indigo-800 text-white'
          : 'bg-gray-700 hover:bg-gray-600 disabled:bg-gray-800 text-white'
      }`}
      title={aiSpeaking ? 'Disable AI voice' : 'Enable AI voice'}
    >
      {aiPending ? 'AI ...' : aiSpeaking ? 'AI On' : 'AI Off'}
    </button>
  );
}
