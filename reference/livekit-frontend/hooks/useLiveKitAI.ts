/**
 * useLiveKitAI - AI Assistant integration for LiveKit calls
 *
 * Connects OpenAI Realtime API to a LiveKit room:
 * - Mixes participant audio (echo-safe, excluding AI track)
 * - Publishes AI audio as 'ai-assistant' track
 * - Broadcasts AI state to all participants via DataChannel
 * - Speaker detection via LiveKit activeSpeakers
 *
 * This hook must be used inside a LiveKitRoom context.
 */

import { useState, useRef, useCallback, useEffect } from 'react';
import {
  useRoomContext,
  useLocalParticipant,
  useRemoteParticipants,
} from '@livekit/components-react';
import { RoomEvent, LocalAudioTrack, Track } from 'livekit-client';
import { supabase } from '@/integrations/supabase/client';
import { handleToolCall, CallContext } from '@/utils/realtimeToolHandlers';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';
import { useLiveKitAudioMixer } from './useLiveKitAudioMixer';
import { toast } from 'sonner';

// Debug mode flag - set to true to enable debug toasts (not for production)
const LIVEKIT_AI_DEBUG_TOASTS = false;

// Debug toast helper - only shows toasts if debug mode is enabled
const debugToast = {
  info: (msg: string) => LIVEKIT_AI_DEBUG_TOASTS && toast.info(msg),
  success: (msg: string) => LIVEKIT_AI_DEBUG_TOASTS && toast.success(msg),
  warning: (msg: string) => LIVEKIT_AI_DEBUG_TOASTS && toast.warning(msg),
  error: (msg: string) => LIVEKIT_AI_DEBUG_TOASTS && toast.error(msg),
};

// ============================================================================
// Types
// ============================================================================

export type LiveKitAIState = 'disconnected' | 'connecting' | 'listening' | 'thinking' | 'speaking';

export interface UseLiveKitAIOptions {
  /** Whether AI is enabled (controlled by host) */
  enabled: boolean;
  /** Callback when AI state changes */
  onStateChange?: (state: LiveKitAIState) => void;
  /** Callback on error */
  onError?: (error: Error) => void;
  /** Conversation ID for tool context */
  conversationId?: string;
}

export interface UseLiveKitAIReturn {
  /** Current AI state */
  state: LiveKitAIState;
  /** Error if any */
  error: Error | null;
  /** Connect AI to the call */
  connect: () => Promise<void>;
  /** Disconnect AI from the call */
  disconnect: () => void;
  /** Published AI audio track (for reference) */
  aiAudioTrack: LocalAudioTrack | null;
  /** Whether AI is muted */
  isAIMuted: boolean;
  /** Set AI muted state */
  setAIMuted: (muted: boolean) => void;
}

// ============================================================================
// AI State Event Protocol (DataChannel)
// ============================================================================

interface AIStateEvent {
  type: 'ai_state';
  state: LiveKitAIState;
  timestamp: number;
}

interface AIHostLeftEvent {
  type: 'ai_host_left';
  timestamp: number;
}

type LiveKitAIEvent = AIStateEvent | AIHostLeftEvent;

// ============================================================================
// Hook Implementation
// ============================================================================

export const useLiveKitAI = ({
  enabled,
  onStateChange,
  onError,
  conversationId,
}: UseLiveKitAIOptions): UseLiveKitAIReturn => {
  // LiveKit context
  const room = useRoomContext();
  const { localParticipant } = useLocalParticipant();
  const remoteParticipants = useRemoteParticipants();

  // Audio mixer (echo-safe)
  const { mixedStream, isActive: isMixerActive, rebuildMix } = useLiveKitAudioMixer({
    enabled,
    excludeTrackName: 'ai-assistant',
  });

  // Keep mixedStream in ref to avoid stale closure in connect()
  const mixedStreamRef = useRef<MediaStream | null>(null);
  useEffect(() => {
    mixedStreamRef.current = mixedStream;
  }, [mixedStream]);

  // State
  const [state, setState] = useState<LiveKitAIState>('disconnected');
  const [error, setError] = useState<Error | null>(null);
  const [aiAudioTrack, setAiAudioTrack] = useState<LocalAudioTrack | null>(null);
  const [isAIMuted, setIsAIMuted] = useState(false);
  const [userId, setUserId] = useState<string | null>(null);

  // Refs
  const pcRef = useRef<RTCPeerConnection | null>(null);
  const dcRef = useRef<RTCDataChannel | null>(null);
  const audioElRef = useRef<HTMLAudioElement | null>(null);
  const pendingToolArgsRef = useRef<Record<string, string>>({});
  const pendingToolCallsRef = useRef<Record<string, { name: string }>>({});
  const conversationIdRef = useRef(conversationId);
  const stateRef = useRef<LiveKitAIState>('disconnected');

  // Update state ref when state changes
  useEffect(() => {
    stateRef.current = state;
  }, [state]);

  // Update conversationId ref
  useEffect(() => {
    conversationIdRef.current = conversationId;
  }, [conversationId]);

  // Get user ID on mount
  useEffect(() => {
    const fetchUserId = async () => {
      const { data: authData } = await supabase.auth.getUser();
      if (authData?.user) {
        setUserId(authData.user.id);
      }
    };
    fetchUserId();
  }, []);

  // ============================================================================
  // State Management
  // ============================================================================

  const updateState = useCallback((newState: LiveKitAIState) => {
    setState(newState);
    onStateChange?.(newState);

    // Broadcast state to all participants via DataChannel
    if (room && localParticipant) {
      const event: AIStateEvent = {
        type: 'ai_state',
        state: newState,
        timestamp: Date.now(),
      };
      const data = new TextEncoder().encode(JSON.stringify(event));
      localParticipant.publishData(data, { reliable: true });

      prodLogWarn('LiveKitAI', 'State broadcast', { state: newState });
    }
  }, [room, localParticipant, onStateChange]);

  // ============================================================================
  // Tool Call Handling
  // ============================================================================

  const sendToolResult = useCallback((callId: string, output: string) => {
    if (!dcRef.current || dcRef.current.readyState !== 'open') {
      prodLogError('LiveKitAI', 'Data channel not ready for tool result', { callId });
      return;
    }

    dcRef.current.send(JSON.stringify({
      type: 'conversation.item.create',
      item: {
        type: 'function_call_output',
        call_id: callId,
        output,
      },
    }));

    dcRef.current.send(JSON.stringify({ type: 'response.create' }));
  }, []);

  // ============================================================================
  // OpenAI Realtime Event Handler
  // ============================================================================

  const handleRealtimeEvent = useCallback((event: any) => {
    switch (event.type) {
      case 'session.created':
        prodLogWarn('LiveKitAI', 'OpenAI session created', { operation: 'session_created' });
        break;

      case 'input_audio_buffer.speech_started':
        prodLogWarn('LiveKitAI', 'Speech detected', { operation: 'speech_started' });
        break;

      case 'input_audio_buffer.speech_stopped':
        prodLogWarn('LiveKitAI', 'Speech ended', { operation: 'speech_stopped' });
        break;

      case 'response.audio.delta':
        if (stateRef.current !== 'speaking') {
          updateState('speaking');
        }
        break;

      case 'response.audio.done':
        updateState('listening');
        break;

      case 'response.output_item.added':
        if (event.item?.type === 'function_call' && event.item?.call_id) {
          pendingToolCallsRef.current[event.item.call_id] = { name: event.item.name };
          updateState('thinking');
        }
        break;

      case 'response.function_call_arguments.delta':
        if (event.call_id && event.delta) {
          pendingToolArgsRef.current[event.call_id] =
            (pendingToolArgsRef.current[event.call_id] || '') + event.delta;
        }
        break;

      case 'response.function_call_arguments.done':
        if (event.call_id && userId) {
          const toolInfo = pendingToolCallsRef.current[event.call_id];
          const functionName = toolInfo?.name || event.name || 'unknown';
          const args = pendingToolArgsRef.current[event.call_id] || event.arguments || '{}';

          delete pendingToolCallsRef.current[event.call_id];
          delete pendingToolArgsRef.current[event.call_id];

          prodLogWarn('LiveKitAI', 'Tool call', { tool: functionName });

          const context: CallContext = {
            userId,
            conversationId: conversationIdRef.current || null,
          };

          handleToolCall(
            { ...event, name: functionName, arguments: args },
            context,
            sendToolResult
          );
        }
        break;

      case 'error':
        prodLogError('LiveKitAI', 'OpenAI API error', {
          error: event.error?.message,
          code: event.error?.code,
        });
        setError(new Error(event.error?.message || 'Unknown OpenAI error'));
        onError?.(new Error(event.error?.message || 'Unknown OpenAI error'));
        break;

      default:
        // Log important unhandled events
        if (event.type && !event.type.includes('delta') && !event.type.includes('done')) {
          prodLogWarn('LiveKitAI', 'Unhandled event', { type: event.type });
        }
        break;
    }
  }, [userId, updateState, sendToolResult, onError]);

  // ============================================================================
  // Connect to OpenAI Realtime
  // ============================================================================

  const connect = useCallback(async () => {
    if (state !== 'disconnected') {
      prodLogError('LiveKitAI', 'Already connected or connecting', { 
        state, 
        error_type: 'diagnostic' 
      });
      return;
    }

    updateState('connecting');
    setError(null);

    // Log connection attempt - use ERROR level to ensure it's sent in production
    prodLogError('LiveKitAI', 'Connect initiated', {
      operation: 'connect_start',
      hasMixedStream: !!mixedStream,
      isMixerActive,
      hasRoom: !!room,
      hasLocalParticipant: !!localParticipant,
      roomName: room?.name,
      error_type: 'diagnostic',
    });

    try {
      // Trigger mixer rebuild and wait for it to be ready
      rebuildMix();
      
      // Wait for mixer to be ready with retries using ref
      let attempts = 0;
      const maxAttempts = 10;
      
      while (!mixedStreamRef.current && attempts < maxAttempts) {
        attempts++;
        prodLogError('LiveKitAI', `Waiting for mixer (attempt ${attempts}/${maxAttempts})`, {
          operation: 'mixer_wait',
          error_type: 'diagnostic',
        });
        
        rebuildMix();
        await new Promise(resolve => setTimeout(resolve, 300));
      }

      const currentMixedStream = mixedStreamRef.current;
      
      if (!currentMixedStream) {
        prodLogError('LiveKitAI', 'Mixer not ready after retries', {
          operation: 'mixer_timeout',
          attempts,
          isMixerActive,
        });
        throw new Error('Audio mixer not ready - please try again');
      }
      
      prodLogError('LiveKitAI', 'Mixer ready', {
        operation: 'mixer_ready',
        attempts,
        hasAudioTracks: currentMixedStream.getAudioTracks().length,
        error_type: 'diagnostic',
      });

      // Get ephemeral token from Edge Function
      prodLogError('LiveKitAI', 'Requesting OpenAI token from Edge Function', {
        operation: 'token_request',
        error_type: 'diagnostic',
      });

      let data: any;
      let tokenError: any;

      // Primary path: invoke via SDK (requires user session for protected functions)
      {
        const resp = await supabase.functions.invoke('get-realtime-token-call', { body: {} });
        data = resp.data;
        tokenError = resp.error;
      }

      // Fallback: if the function is protected and user has no session, call via fetch with publishable key.
      // This prevents deadlocks in call flows when auth is not established.
      const tokenErrorMsg = String(tokenError?.message || '');
      const tokenErrorStatus = (tokenError as any)?.context?.status ?? (tokenError as any)?.status;
      const isMissingAuthHeader = /missing authorization header/i.test(tokenErrorMsg);
      const is401 = tokenErrorStatus === 401;

      if (tokenError && (isMissingAuthHeader || is401)) {
        prodLogError('LiveKitAI', 'Token request missing auth; retrying with publishable key', {
          operation: 'token_request_fallback',
          errorMessage: tokenErrorMsg,
          status: tokenErrorStatus,
          error_type: 'diagnostic',
        });

        const fnUrl = `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/get-realtime-token-call`;
        const publishableKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

        const fetchResp = await fetch(fnUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            // required by edge function gateway even for public calls
            Authorization: `Bearer ${publishableKey}`,
            apikey: publishableKey,
          },
          body: JSON.stringify({}),
        });

        const json = await fetchResp.json().catch(() => null);
        if (!fetchResp.ok) {
          throw new Error(`Token fetch fallback failed: ${fetchResp.status}`);
        }

        data = json;
        tokenError = null;
      }

      prodLogError('LiveKitAI', 'Token response received', {
        operation: 'token_response',
        hasData: !!data,
        hasError: !!tokenError,
        errorMessage: tokenError?.message,
        dataKeys: data ? Object.keys(data) : [],
        requiresKey: data?.requiresKey,
        success: data?.success,
        error_type: tokenError ? 'token_error' : 'diagnostic',
      });

      if (tokenError) {
        throw new Error(`Token error: ${tokenError.message}`);
      }

      if (data?.requiresKey) {
        throw new Error('OpenAI API key required. Add your key in ChatGPT bot settings.');
      }

      if (!data?.client_secret?.value) {
        prodLogError('LiveKitAI', 'No client_secret in response', {
          operation: 'token_missing',
          dataStructure: JSON.stringify(data).substring(0, 500),
        });
        throw new Error('Failed to get OpenAI token');
      }

      const ephemeralKey = data.client_secret.value;
      prodLogError('LiveKitAI', 'Got OpenAI token successfully', {
        operation: 'token_success',
        error_type: 'diagnostic',
      });

      // ========================================
      // CHANGE 5: Unlock AudioContext on user gesture (iOS/Safari)
      // ========================================
      const unlockAudio = async () => {
        try {
          const AudioContextClass = window.AudioContext || (window as any).webkitAudioContext;
          if (!AudioContextClass) return;
          
          const ctx = new AudioContextClass();
          await ctx.resume();
          
          // Create and play silent buffer to fully unlock
          const buffer = ctx.createBuffer(1, 1, 22050);
          const source = ctx.createBufferSource();
          source.buffer = buffer;
          source.connect(ctx.destination);
          source.start(0);
          
          prodLogWarn('LiveKitAI', 'Audio context unlocked', { operation: 'audio_unlock' });
        } catch (err) {
          prodLogWarn('LiveKitAI', 'Audio unlock failed (non-critical)', { 
            error: String(err),
            operation: 'audio_unlock_failed' 
          });
        }
      };
      
      await unlockAudio();

      // Create RTCPeerConnection
      const pc = new RTCPeerConnection();
      pcRef.current = pc;

      // ========================================
      // CHANGE 2: Add WebRTC state logging
      // ========================================
      pc.onconnectionstatechange = () => {
        prodLogError('LiveKitAI', 'Connection state changed', {
          state: pc.connectionState,
          error_type: 'diagnostic',
        });
      };

      pc.oniceconnectionstatechange = () => {
        prodLogError('LiveKitAI', 'ICE connection state changed', {
          state: pc.iceConnectionState,
          error_type: 'diagnostic',
        });
      };

      pc.onicegatheringstatechange = () => {
        prodLogError('LiveKitAI', 'ICE gathering state changed', {
          state: pc.iceGatheringState,
          error_type: 'diagnostic',
        });
      };

      // Create audio element for AI output (playback isolation)
      const audioEl = document.createElement('audio');
      audioEl.autoplay = true;
      audioEl.volume = 1;
      audioEl.style.display = 'none';
      document.body.appendChild(audioEl);
      audioElRef.current = audioEl;

      // ========================================
      // CHANGE 4: Handle AI audio track with retry logic
      // ========================================
      pc.ontrack = async (e) => {
        prodLogWarn('LiveKitAI', 'Received AI audio track', { operation: 'track_received' });
        debugToast.info('Received AI audio track');
        const aiStream = e.streams[0];
        audioEl.srcObject = aiStream;

        // Retry play with exponential backoff (Safari/iOS)
        let playAttempts = 0;
        const maxPlayAttempts = 5;
        
        const tryPlay = async (): Promise<void> => {
          try {
            await audioEl.play();
            prodLogWarn('LiveKitAI', 'AI audio playback started', { operation: 'playback_started' });
            debugToast.success('AI audio playback started');
          } catch (playError) {
            playAttempts++;
            if (playAttempts < maxPlayAttempts) {
              prodLogWarn('LiveKitAI', `Play attempt ${playAttempts} failed, retrying...`, {
                operation: 'playback_retry',
                attempt: playAttempts,
              });
              debugToast.warning(`Play attempt ${playAttempts}...`);
              await new Promise(r => setTimeout(r, 200 * playAttempts));
              return tryPlay();
            }
            prodLogError('LiveKitAI', 'AI audio playback failed after retries', {
              error: playError instanceof Error ? playError.message : String(playError),
              attempts: playAttempts,
            });
            debugToast.error(`Audio playback failed: ${playError instanceof Error ? playError.message : String(playError)}`);
          }
        };
        
        await tryPlay();

        // Publish AI audio to LiveKit room as 'ai-assistant' track
        if (localParticipant && aiStream.getAudioTracks().length > 0) {
          try {
            // userProvidedTrack=true because this track comes from OpenAI, not managed by SDK
            const aiTrack = new LocalAudioTrack(aiStream.getAudioTracks()[0], undefined, true);
            await localParticipant.publishTrack(aiTrack, {
              name: 'ai-assistant',
              source: Track.Source.Unknown,
            });
            setAiAudioTrack(aiTrack);
            prodLogWarn('LiveKitAI', 'AI track published to room', { operation: 'track_published' });
          } catch (pubError) {
            prodLogError('LiveKitAI', 'Failed to publish AI track', {
              error: pubError instanceof Error ? pubError.message : String(pubError),
            });
          }
        }
      };

      // Add mixed audio track to send to OpenAI
      const audioTrack = currentMixedStream.getAudioTracks()[0];
      if (audioTrack) {
        pc.addTrack(audioTrack, currentMixedStream);
        prodLogWarn('LiveKitAI', 'Mixed audio track added', { operation: 'track_added' });
      } else {
        prodLogError('LiveKitAI', 'No audio track in mixed stream', {
          operation: 'no_audio_track',
        });
      }

      // Create data channel for OpenAI events
      const dc = pc.createDataChannel('oai-events');
      dcRef.current = dc;

      // ========================================
      // CHANGE 3: Wait for ICE connected + delay before greeting
      // ========================================
      dc.onopen = async () => {
        prodLogWarn('LiveKitAI', 'OpenAI data channel opened', { operation: 'dc_open' });
        debugToast.info('DataChannel opened');

        // Wait for ICE connection to be fully established
        if (pc.connectionState !== 'connected') {
          prodLogWarn('LiveKitAI', 'Waiting for ICE connection...', {
            currentState: pc.connectionState,
            operation: 'ice_wait',
          });
          debugToast.info(`Waiting for ICE: ${pc.connectionState}`);
          
          try {
            await new Promise<void>((resolve, reject) => {
              const timeout = setTimeout(() => {
                reject(new Error('ICE connection timeout after 10s'));
              }, 10000);
              
              const checkConnection = () => {
                if (pc.connectionState === 'connected') {
                  clearTimeout(timeout);
                  resolve();
                } else if (pc.connectionState === 'failed' || pc.connectionState === 'closed') {
                  clearTimeout(timeout);
                  reject(new Error(`ICE connection failed: ${pc.connectionState}`));
                }
              };
              
              // Override handler temporarily
              const originalHandler = pc.onconnectionstatechange;
              pc.onconnectionstatechange = (e) => {
                // Call original handler for logging
                if (originalHandler) originalHandler.call(pc, e);
                checkConnection();
              };
              
              // Check immediately in case already connected
              checkConnection();
            });
          } catch (iceError) {
            prodLogError('LiveKitAI', 'ICE connection wait failed', {
              error: iceError instanceof Error ? iceError.message : String(iceError),
              operation: 'ice_wait_failed',
            });
            debugToast.error(`ICE error: ${iceError instanceof Error ? iceError.message : String(iceError)}`);
            // Continue anyway - connection might still work
          }
        }

        debugToast.info(`ICE: ${pc.connectionState}`);
        prodLogWarn('LiveKitAI', 'ICE connected, waiting for model init...', {
          connectionState: pc.connectionState,
          operation: 'model_init_delay',
        });

        // Small delay for model initialization
        await new Promise(r => setTimeout(r, 500));

        // REMOVED: session.update - already configured on backend
        // This was causing conflicts with backend settings

        // Kick off the greeting sequence immediately
        debugToast.info('Sending greeting...');
        prodLogWarn('LiveKitAI', 'Sending greeting trigger', { operation: 'greeting_send' });
        
        dc.send(JSON.stringify({
          type: 'conversation.item.create',
          item: {
            type: 'message',
            role: 'user',
            content: [
              {
                type: 'input_text',
                text: 'Call connected. Execute the GREETING SEQUENCE now.'
              }
            ]
          }
        }));
        dc.send(JSON.stringify({ type: 'response.create' }));
        
        debugToast.success('AI greeting sent');
        prodLogWarn('LiveKitAI', 'Greeting sequence sent', { operation: 'greeting_sent' });
      };

      dc.onmessage = (e) => {
        try {
          const event = JSON.parse(e.data);
          handleRealtimeEvent(event);
        } catch (err) {
          prodLogError('LiveKitAI', 'Failed to parse event', { error: String(err) });
        }
      };

      dc.onerror = (e) => {
        prodLogError('LiveKitAI', 'Data channel error', { error: String(e) });
      };

      dc.onclose = () => {
        prodLogWarn('LiveKitAI', 'Data channel closed', { operation: 'dc_close' });
      };

      // Create offer
      const offer = await pc.createOffer();
      await pc.setLocalDescription(offer);

      // ========================================
      // CHANGE 1: Wait for ICE gathering to complete before sending SDP
      // ========================================
      prodLogWarn('LiveKitAI', 'Waiting for ICE gathering...', {
        currentState: pc.iceGatheringState,
        operation: 'ice_gathering_wait',
      });

      await new Promise<void>((resolve, reject) => {
        const timeout = setTimeout(() => {
          prodLogWarn('LiveKitAI', 'ICE gathering timeout, proceeding anyway', {
            state: pc.iceGatheringState,
            operation: 'ice_gathering_timeout',
          });
          resolve(); // Proceed anyway after timeout
        }, 10000);

        if (pc.iceGatheringState === 'complete') {
          clearTimeout(timeout);
          prodLogWarn('LiveKitAI', 'ICE gathering already complete', { operation: 'ice_already_complete' });
          resolve();
          return;
        }

        pc.onicegatheringstatechange = () => {
          prodLogError('LiveKitAI', 'ICE gathering state changed', {
            state: pc.iceGatheringState,
            error_type: 'diagnostic',
          });
          
          if (pc.iceGatheringState === 'complete') {
            clearTimeout(timeout);
            prodLogWarn('LiveKitAI', 'ICE gathering complete', { operation: 'ice_gathering_complete' });
            resolve();
          }
        };
      });

      // Now pc.localDescription contains ALL ICE candidates
      const fullSdp = pc.localDescription?.sdp;
      prodLogWarn('LiveKitAI', 'Sending full SDP to OpenAI', {
        sdpLength: fullSdp?.length || 0,
        operation: 'sdp_send',
      });

      // Connect to OpenAI Realtime API
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 15000);

      let sdpResponse: Response;
      try {
        sdpResponse = await fetch(
          'https://api.openai.com/v1/realtime?model=gpt-4o-realtime-preview-2024-12-17',
          {
            method: 'POST',
            body: fullSdp,
            headers: {
              Authorization: `Bearer ${ephemeralKey}`,
              'Content-Type': 'application/sdp',
            },
            signal: controller.signal,
          }
        );
      } finally {
        clearTimeout(timeoutId);
      }

      if (!sdpResponse.ok) {
        throw new Error(`OpenAI Realtime API error: ${sdpResponse.status}`);
      }

      const answer: RTCSessionDescriptionInit = {
        type: 'answer',
        sdp: await sdpResponse.text(),
      };

      await pc.setRemoteDescription(answer);
      
      prodLogError('LiveKitAI', 'AI connected successfully', {
        operation: 'connected',
        connectionState: pc.connectionState,
        iceConnectionState: pc.iceConnectionState,
        error_type: 'diagnostic',
      });

      // Don't set listening state here - wait for dc.onopen to complete
      // The greeting sequence will confirm everything is working
      updateState('listening');

    } catch (err) {
      const connectError = err instanceof Error ? err : new Error(String(err));
      prodLogError('LiveKitAI', 'Connection failed', {
        error: connectError.message,
        error_type: 'connection_failed',
        stack: connectError.stack?.substring(0, 300),
      });
      setError(connectError);
      onError?.(connectError);
      updateState('disconnected');
      disconnect();
    }
  }, [state, mixedStream, isMixerActive, room, localParticipant, rebuildMix, updateState, handleRealtimeEvent, onError]);

  // ============================================================================
  // Disconnect
  // ============================================================================

  const disconnect = useCallback(() => {
    prodLogWarn('LiveKitAI', 'Disconnecting', { operation: 'disconnect' });

    // Close data channel
    if (dcRef.current) {
      dcRef.current.close();
      dcRef.current = null;
    }

    // Close peer connection
    if (pcRef.current) {
      pcRef.current.close();
      pcRef.current = null;
    }

    // Remove audio element
    if (audioElRef.current) {
      audioElRef.current.srcObject = null;
      audioElRef.current.remove();
      audioElRef.current = null;
    }

    // Unpublish AI track from LiveKit
    if (aiAudioTrack && localParticipant) {
      try {
        localParticipant.unpublishTrack(aiAudioTrack);
      } catch (err) {
        // Ignore unpublish errors
      }
    }
    setAiAudioTrack(null);

    // Clear pending tool calls
    pendingToolArgsRef.current = {};
    pendingToolCallsRef.current = {};

    // Broadcast disconnected state
    if (room && localParticipant) {
      const event: AIStateEvent = {
        type: 'ai_state',
        state: 'disconnected',
        timestamp: Date.now(),
      };
      const data = new TextEncoder().encode(JSON.stringify(event));
      try {
        localParticipant.publishData(data, { reliable: true });
      } catch (err) {
        // Ignore if room is already disconnected
      }
    }

    updateState('disconnected');
  }, [aiAudioTrack, localParticipant, room, updateState]);

  // ============================================================================
  // Mute Control
  // ============================================================================

  const handleSetAIMuted = useCallback((muted: boolean) => {
    setIsAIMuted(muted);
    if (aiAudioTrack) {
      if (muted) {
        aiAudioTrack.mute();
      } else {
        aiAudioTrack.unmute();
      }
    }
  }, [aiAudioTrack]);

  // ============================================================================
  // Speaker Detection (via LiveKit activeSpeakers)
  // ============================================================================

  useEffect(() => {
    if (state !== 'listening' && state !== 'speaking') {
      return;
    }

    const handleActiveSpeakersChanged = (speakers: any[]) => {
      // Filter out AI track (published by local participant with name 'ai-assistant')
      const humanSpeakers = speakers.filter(s => {
        // If it's local participant, check if it's the AI track
        if (s === localParticipant) {
          // During AI speech, local participant will show as speaking
          // We can't easily distinguish, so we skip speaker markers during 'speaking' state
          return state !== 'speaking';
        }
        return true;
      });

      if (humanSpeakers.length > 0 && dcRef.current?.readyState === 'open') {
        const speakerNames = humanSpeakers
          .map(s => s.identity || s.name || 'Unknown')
          .join(', ');

        dcRef.current.send(JSON.stringify({
          type: 'conversation.item.create',
          item: {
            type: 'message',
            role: 'user',
            content: [{
              type: 'input_text',
              text: `[Speaker: ${speakerNames}]`,
            }],
          },
        }));
      }
    };

    room?.on(RoomEvent.ActiveSpeakersChanged, handleActiveSpeakersChanged);

    return () => {
      room?.off(RoomEvent.ActiveSpeakersChanged, handleActiveSpeakersChanged);
    };
  }, [room, localParticipant, state]);

  // ============================================================================
  // Cleanup on unmount or when disabled
  // ============================================================================

  useEffect(() => {
    if (!enabled && state !== 'disconnected') {
      disconnect();
    }
  }, [enabled, state, disconnect]);

  useEffect(() => {
    return () => {
      if (stateRef.current !== 'disconnected') {
        disconnect();
      }
    };
  }, [disconnect]);

  // ============================================================================
  // Return
  // ============================================================================

  return {
    state,
    error,
    connect,
    disconnect,
    aiAudioTrack,
    isAIMuted,
    setAIMuted: handleSetAIMuted,
  };
};

export default useLiveKitAI;
