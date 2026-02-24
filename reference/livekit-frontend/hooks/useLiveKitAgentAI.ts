/**
 * useLiveKitAgentAI - Server-side AI Agent integration for LiveKit calls
 *
 * This is the NEW simplified hook that dispatches a Python livekit-agents
 * worker to join the room as a participant.
 * 
 * Benefits over browser-based approach:
 * - No audio mixing needed (agent hears all participants directly)
 * - No iOS/Safari AudioContext issues
 * - Agent lives independently of host browser
 * - Tools execute server-side with direct Supabase access
 */

import { useState, useCallback, useEffect, useRef } from 'react';
import { Room, RoomEvent, RemoteParticipant } from 'livekit-client';
import { supabase } from '@/integrations/supabase/client';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';

// ============================================================================
// Types
// ============================================================================

export type AgentAIState = 'disconnected' | 'dispatching' | 'connected' | 'speaking';

export interface UseLiveKitAgentAIOptions {
  /** LiveKit Room instance (required) */
  room: Room;
  /** Conversation ID for context (optional, for tools like get_chat_history) */
  conversationId?: string;
  /** Bot profile ID for permissions (optional, for tools like learn_phrase) */
  botProfileId?: string;
  /** Callback when AI state changes */
  onStateChange?: (state: AgentAIState) => void;
  /** Callback on error */
  onError?: (error: Error) => void;
}

export interface UseLiveKitAgentAIReturn {
  /** Current AI state */
  state: AgentAIState;
  /** Error if any */
  error: Error | null;
  /** Dispatch AI agent to join the call */
  dispatch: () => Promise<void>;
  /** Request agent to leave */
  disconnect: () => void;
  /** Whether the agent is currently in the room */
  isAgentConnected: boolean;
}

// Agent identity (must match Python agent's identity)
const AGENT_IDENTITY = 'bizzy-ai';
const AGENT_DISPLAY_NAME = 'GPT';
const AGENT_ATTRIBUTE_KEY = 'bizzy_agent';

type AgentParticipantLike = {
  identity: string;
  name?: string;
  attributes?: Readonly<Record<string, string>>;
};

const isBizzyAgent = (participant: AgentParticipantLike) => {
  if (!participant) return false;
  if (participant.identity === AGENT_IDENTITY) return true;
  if (participant.name?.toLowerCase() === AGENT_DISPLAY_NAME.toLowerCase()) return true;
  if (participant.attributes?.[AGENT_ATTRIBUTE_KEY] === 'true') return true;
  return false;
};

// ============================================================================
// Hook Implementation
// ============================================================================

export const useLiveKitAgentAI = ({
  room,
  conversationId,
  botProfileId,
  onStateChange,
  onError,
}: UseLiveKitAgentAIOptions): UseLiveKitAgentAIReturn => {
  
  const [state, setState] = useState<AgentAIState>('disconnected');
  const [error, setError] = useState<Error | null>(null);
  const [isAgentConnected, setIsAgentConnected] = useState(false);

  // Ref to prevent multiple concurrent dispatches
  const isDispatchingRef = useRef(false);

  // ============================================================================
  // State Management
  // ============================================================================

  const updateState = useCallback((newState: AgentAIState) => {
    setState(newState);
    onStateChange?.(newState);
    prodLogWarn('LiveKitAgentAI', 'State changed', { state: newState });
  }, [onStateChange]);

  // ============================================================================
  // Monitor agent participant
  // ============================================================================

  useEffect(() => {
    if (!room) return;

    // Check if agent is already in the room
    const checkExistingAgent = () => {
      for (const [, participant] of room.remoteParticipants) {
        if (isBizzyAgent(participant)) {
          setIsAgentConnected(true);
          updateState('connected');
          prodLogWarn('LiveKitAgentAI', 'Agent already in room', {
            identity: participant.identity,
            name: participant.name,
            attributes: participant.attributes,
          });
          return;
        }
      }
    };

    checkExistingAgent();

    // Listen for agent joining
    const handleParticipantConnected = (participant: RemoteParticipant) => {
      if (isBizzyAgent(participant)) {
        prodLogWarn('LiveKitAgentAI', 'Agent joined room', {
          identity: participant.identity,
          name: participant.name,
          attributes: participant.attributes,
          sid: participant.sid,
        });
        setIsAgentConnected(true);
        updateState('connected');
      }
    };

    // Listen for agent leaving
    const handleParticipantDisconnected = (participant: RemoteParticipant) => {
      if (isBizzyAgent(participant)) {
        prodLogWarn('LiveKitAgentAI', 'Agent left room');
        setIsAgentConnected(false);
        updateState('disconnected');
      }
    };

    // Listen for agent speaking (track subscribed)
    const handleTrackSubscribed = (track: any, _publication: any, participant: RemoteParticipant) => {
      if (isBizzyAgent(participant) && track.kind === 'audio') {
        prodLogWarn('LiveKitAgentAI', 'Agent audio track subscribed');
      }
    };

    // Listen for active speakers to detect when agent is speaking
    const handleActiveSpeakersChanged = (speakers: any[]) => {
      const agentSpeaking = speakers.some(s => isBizzyAgent(s));
      if (agentSpeaking && state === 'connected') {
        updateState('speaking');
      } else if (!agentSpeaking && state === 'speaking') {
        updateState('connected');
      }
    };

    room.on(RoomEvent.ParticipantConnected, handleParticipantConnected);
    room.on(RoomEvent.ParticipantDisconnected, handleParticipantDisconnected);
    room.on(RoomEvent.TrackSubscribed, handleTrackSubscribed);
    room.on(RoomEvent.ActiveSpeakersChanged, handleActiveSpeakersChanged);

    return () => {
      room.off(RoomEvent.ParticipantConnected, handleParticipantConnected);
      room.off(RoomEvent.ParticipantDisconnected, handleParticipantDisconnected);
      room.off(RoomEvent.TrackSubscribed, handleTrackSubscribed);
      room.off(RoomEvent.ActiveSpeakersChanged, handleActiveSpeakersChanged);
    };
  }, [room, state, updateState]);

  // ============================================================================
  // Dispatch Agent
  // ============================================================================

  const dispatch = useCallback(async () => {
    prodLogWarn('LiveKitAgentAI', 'Dispatch called', {
      state,
      isAgentConnected,
      isDispatching: isDispatchingRef.current,
      roomName: room?.name,
    });

    // Prevent concurrent dispatch calls
    if (isDispatchingRef.current) {
      prodLogWarn('LiveKitAgentAI', 'Dispatch already in progress, skipping');
      return;
    }

    // Check if agent is already in the room (direct check)
    const agentInRoom = room?.remoteParticipants
      ? Array.from(room.remoteParticipants.values()).some(p => isBizzyAgent(p))
      : false;

    // Prevent dispatch if agent is already connected or connecting
    if (state !== 'disconnected' || isAgentConnected || agentInRoom) {
      prodLogWarn('LiveKitAgentAI', 'Already dispatching or connected, skipping', {
        state,
        isAgentConnected,
        agentInRoom,
      });
      return;
    }

    // Set dispatching flag
    isDispatchingRef.current = true;

    if (!room?.name || room.state !== 'connected') {
      const err = new Error('No room available');
      prodLogError('LiveKitAgentAI', 'No room available', {
        roomExists: !!room,
        roomName: room?.name || '(empty)',
        roomState: room?.state,
      });
      isDispatchingRef.current = false;
      setError(err);
      onError?.(err);
      return;
    }

    updateState('dispatching');
    setError(null);

    try {
      prodLogWarn('LiveKitAgentAI', 'Dispatching agent', {
        roomName: room.name,
        conversationId: conversationId || '(none)',
        hasConversationId: !!conversationId,
        hasBotProfileId: !!botProfileId,
      });

      const { data, error: dispatchError } = await supabase.functions.invoke('dispatch-agent', {
        body: {
          roomName: room.name,
          conversationId,
          botProfileId,
        },
      });

      if (dispatchError) {
        throw new Error(`Dispatch failed: ${dispatchError.message}`);
      }

      if (!data?.success) {
        throw new Error(data?.error || 'Unknown dispatch error');
      }

      prodLogWarn('LiveKitAgentAI', 'Dispatch request sent', {
        roomName: room.name,
        dispatchId: data.dispatchId,
      });

      // Reset dispatching flag (HTTP request completed)
      isDispatchingRef.current = false;

      // State will update to 'connected' when agent joins via ParticipantConnected event
      // Fallback: if still dispatching after 10s, force check participants
      setTimeout(() => {
        // Use functional setState to read current state (avoid stale closure)
        setState(currentState => {
          if (currentState !== 'dispatching') {
            prodLogWarn('LiveKitAgentAI', 'Dispatch timeout - state changed, skipping check', {
              currentState,
            });
            return currentState;
          }

          prodLogWarn('LiveKitAgentAI', 'Dispatch timeout - checking participants', {
            participantCount: room.remoteParticipants.size,
          });

          // Check if agent is in room
          for (const [, participant] of room.remoteParticipants) {
            if (isBizzyAgent(participant)) {
              prodLogWarn('LiveKitAgentAI', 'Agent found via fallback check', {
                identity: participant.identity,
                name: participant.name,
              });
              setIsAgentConnected(true);
              onStateChange?.('connected');
              return 'connected';
            }
          }

          prodLogWarn('LiveKitAgentAI', 'Dispatch timeout - agent not found');
          onStateChange?.('disconnected');
          return 'disconnected';
        });
      }, 10000);

    } catch (err) {
      const error = err instanceof Error ? err : new Error(String(err));
      prodLogError('LiveKitAgentAI', 'Dispatch failed', {
        error: error.message,
        error_type: 'dispatch_error',
      });
      setError(error);
      onError?.(error);
      updateState('disconnected');
      isDispatchingRef.current = false;
    }
  }, [state, room, conversationId, botProfileId, updateState, onError]);

  // ============================================================================
  // Disconnect Agent
  // ============================================================================

  const disconnect = useCallback(async () => {
    prodLogWarn('LiveKitAgentAI', 'Disconnect called', {
      hasRoom: !!room,
      hasLocalParticipant: !!room?.localParticipant,
      localParticipantIdentity: room?.localParticipant?.identity,
      isAgentConnected,
      currentState: state,
    });

    // If we're in dispatching state but agent hasn't connected yet, just reset
    if (state === 'dispatching' && !isAgentConnected) {
      prodLogWarn('LiveKitAgentAI', 'Canceling dispatch (agent not connected yet)');
      updateState('disconnected');
      return;
    }

    // If agent is not connected, just reset state
    if (!isAgentConnected) {
      prodLogWarn('LiveKitAgentAI', 'Agent not connected, resetting state');
      updateState('disconnected');
      return;
    }

    if (!room?.localParticipant) {
      prodLogWarn('LiveKitAgentAI', 'No room/participant, cannot send disconnect message');
      // Don't reset state yet - agent might still be in room
      return;
    }

    // Send data message to agent requesting it to leave
    const message = JSON.stringify({ type: 'agent_leave' });
    prodLogWarn('LiveKitAgentAI', 'Sending leave message', {
      message,
      reliable: true,
    });

    try {
      await room.localParticipant.publishData(
        new TextEncoder().encode(message),
        { reliable: true }
      );
      prodLogWarn('LiveKitAgentAI', 'Leave message sent successfully', {
        messageLength: message.length,
      });

      // Fallback timeout: if agent doesn't leave in 5s, force disconnect
      setTimeout(() => {
        // Check if agent is still in room
        const agentStillInRoom = room?.remoteParticipants
          ? Array.from(room.remoteParticipants.values()).some(p => isBizzyAgent(p))
          : false;

        if (agentStillInRoom) {
          prodLogWarn('LiveKitAgentAI', 'Agent did not leave after 5s, forcing disconnect', {
            participantCount: room?.remoteParticipants.size,
          });
          setIsAgentConnected(false);
          updateState('disconnected');
        }
      }, 5000);

      // State will update to 'disconnected' when agent leaves via ParticipantDisconnected event
    } catch (err) {
      prodLogError('LiveKitAgentAI', 'Failed to send leave message', {
        error: err instanceof Error ? err.message : String(err),
        error_type: 'data_send_error',
      });
      // If we can't send the message, we can't disconnect gracefully
      // Keep state as-is and let user try again
    }
  }, [room, isAgentConnected, state, updateState]);

  return {
    state,
    error,
    dispatch,
    disconnect,
    isAgentConnected,
  };
};
