import React from 'react';
import { useConnectionState, useRoomContext } from '@livekit/components-react';
import { ConnectionState, DataPacket_Kind, RoomEvent } from 'livekit-client';

const AI_ACK_TIMEOUT_MS = 5000;
const AI_CONNECT_TIMEOUT_MS = 15000;
const decoder = new TextDecoder();
const encoder = new TextEncoder();

export default function AiVoiceToggle({ isHost, aiEnabled = true }) {
  const room = useRoomContext();
  const connectionState = useConnectionState(room);
  const isConnected = connectionState === ConnectionState.Connected;
  const [aiSpeaking, setAiSpeaking] = React.useState(false);
  const [aiPending, setAiPending] = React.useState(false);
  const [queuedEnabled, setQueuedEnabled] = React.useState(null);
  const pendingTimeoutRef = React.useRef(null);

  const clearPendingTimeout = React.useCallback(() => {
    if (pendingTimeoutRef.current) {
      clearTimeout(pendingTimeoutRef.current);
      pendingTimeoutRef.current = null;
    }
  }, []);

  React.useEffect(() => () => clearPendingTimeout(), [clearPendingTimeout]);

  React.useEffect(() => {
    if (!isConnected && queuedEnabled === null) {
      clearPendingTimeout();
      setAiPending(false);
    }
  }, [isConnected, queuedEnabled, clearPendingTimeout]);

  const publishSetAiEnabled = React.useCallback(async (enabled) => {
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
  }, [room, clearPendingTimeout]);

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

  React.useEffect(() => {
    if (!isConnected || queuedEnabled === null) {
      return;
    }

    const enabled = queuedEnabled;
    setQueuedEnabled(null);
    void publishSetAiEnabled(enabled);
  }, [isConnected, queuedEnabled, publishSetAiEnabled]);

  if (!aiEnabled) {
    return null;
  }

  const setAiEnabled = async (enabled) => {
    if (aiPending) return;
    if (!isConnected) {
      console.info('[AiVoiceToggle] Queueing toggle until room is connected:', connectionState);
      setQueuedEnabled(enabled);
      setAiPending(true);
      clearPendingTimeout();

      pendingTimeoutRef.current = setTimeout(() => {
        setAiPending((wasPending) => {
          if (wasPending) {
            console.warn('[AiVoiceToggle] Room did not connect in time, please try again');
          }
          return false;
        });
        setQueuedEnabled(null);
        pendingTimeoutRef.current = null;
      }, AI_CONNECT_TIMEOUT_MS);
      return;
    }

    void publishSetAiEnabled(enabled);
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
      title={
        !isConnected
          ? 'Wait for room connection'
          : aiSpeaking
            ? 'Disable AI voice'
            : 'Enable AI voice'
      }
    >
      {aiPending ? 'AI ...' : aiSpeaking ? 'AI On' : 'AI Off'}
    </button>
  );
}
