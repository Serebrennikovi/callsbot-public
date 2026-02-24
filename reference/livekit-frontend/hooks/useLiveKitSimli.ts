/**
 * useLiveKitSimli - Simli animated avatar integration for LiveKit AI agent
 *
 * Manages Simli WebRTC session lifecycle:
 * - Gets session token from simli-session edge function
 * - Initializes SimliClient with video/audio refs
 * - Feeds agent's audio track via listenToMediastreamTrack()
 * - Handles retries (hook-level only, SDK retries disabled) and fallback
 *
 * Audio strategy: Simli's <audio> element is muted (volume=0).
 * LiveKit's RoomAudioRenderer handles all audio playback.
 * Simli is used only for lip-synced video.
 *
 * IMPORTANT: videoRef and audioRef must be attached to always-mounted DOM elements.
 * Do NOT conditionally render the <video>/<audio> based on state — Simli needs
 * them present before start() is called.
 */

import { useState, useRef, useCallback, useEffect } from 'react';
import { supabase } from '@/integrations/supabase/client';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';
import { DEFAULT_SIMLI_FACE_ID } from '@/data/simliAvatars';

// ============================================================================
// Types
// ============================================================================

type SimliClientType = import('simli-client').SimliClient;

export type SimliState = 'idle' | 'connecting' | 'connected' | 'error' | 'disabled';

export interface UseLiveKitSimliOptions {
  /** Agent's audio MediaStreamTrack from LiveKit room */
  agentAudioTrack: MediaStreamTrack | null;
  /** Whether Simli should be active (true when agent participant detected) */
  enabled: boolean;
  /** Simli face ID (defaults to DEFAULT_SIMLI_FACE_ID) */
  faceId?: string;
}

export interface UseLiveKitSimliReturn {
  /** Ref for the <video> element — must be always mounted (use CSS to hide) */
  videoRef: React.RefObject<HTMLVideoElement>;
  /** Ref for Simli's internal <audio> element — must be always mounted */
  audioRef: React.RefObject<HTMLAudioElement>;
  /** Current Simli connection state */
  state: SimliState;
}

// ============================================================================
// Constants
// ============================================================================

const MAX_RETRY_ATTEMPTS = 3;
const RETRY_DELAY_MS = 5000;
const CLEANUP_DELAY_MS = 500;

// ============================================================================
// Module-level "disabled for session" flag.
// Once Simli fails MAX_RETRY_ATTEMPTS, it stays disabled until page reload.
// This prevents remount from restarting failed attempts.
// ============================================================================

let disabledForSession = false;

// ============================================================================
// Lazy-load SimliClient (reduces bundle size)
// ============================================================================

let SimliClientClass: typeof import('simli-client').SimliClient | null = null;

const getSimliClient = async (): Promise<SimliClientType> => {
  if (!SimliClientClass) {
    const module = await import('simli-client');
    SimliClientClass = module.SimliClient;
  }
  return new SimliClientClass();
};

// ============================================================================
// Hook Implementation
// ============================================================================

export const useLiveKitSimli = ({
  agentAudioTrack,
  enabled,
  faceId = DEFAULT_SIMLI_FACE_ID,
}: UseLiveKitSimliOptions): UseLiveKitSimliReturn => {
  const videoRef = useRef<HTMLVideoElement>(null);
  const audioRef = useRef<HTMLAudioElement>(null);

  const [state, setState] = useState<SimliState>(
    disabledForSession ? 'disabled' : 'idle',
  );

  const simliClientRef = useRef<SimliClientType | null>(null);
  const isConnectingRef = useRef(false);
  const retryCountRef = useRef(0);
  const attachedTrackIdRef = useRef<string | null>(null);
  // Guards against retry timers firing after unmount or disable
  const mountedRef = useRef(true);

  // --------------------------------------------------------------------------
  // Connect to Simli
  // --------------------------------------------------------------------------

  const connect = useCallback(async (isRetry = false) => {
    if (!mountedRef.current || disabledForSession) return;
    if (isConnectingRef.current) return;
    if (!videoRef.current || !audioRef.current) {
      prodLogWarn('LiveKitSimli', 'Refs not ready — ensure <video>/<audio> are always mounted');
      setState('error');
      return;
    }

    isConnectingRef.current = true;
    attachedTrackIdRef.current = null;

    if (!isRetry) {
      setState('connecting');
      retryCountRef.current = 0;
    }

    try {
      prodLogWarn('LiveKitSimli', 'Getting session token', { faceId });

      const { data, error } = await supabase.functions.invoke('simli-session', {
        body: { faceId },
      });

      if (!mountedRef.current) return;

      if (error) {
        if (error.message?.includes('API key') || error.message?.includes('NO_API_KEY')) {
          prodLogError('LiveKitSimli', 'No API key configured', {});
          disabledForSession = true;
          setState('disabled');
          isConnectingRef.current = false;
          return;
        }
        throw error;
      }

      if (!data?.sessionToken) {
        throw new Error('No session token received');
      }

      // Clean up previous client
      if (simliClientRef.current) {
        simliClientRef.current.close();
        await new Promise(resolve => setTimeout(resolve, CLEANUP_DELAY_MS));
        simliClientRef.current = null;
      }

      if (!mountedRef.current) return;

      const simliClient = await getSimliClient();
      simliClientRef.current = simliClient;

      // Mute Simli's audio element — LiveKit RoomAudioRenderer handles audio
      if (audioRef.current) {
        audioRef.current.volume = 0;
      }

      simliClient.Initialize({
        apiKey: '',
        faceID: faceId,
        handleSilence: true,
        maxSessionLength: 3600,
        maxIdleTime: 300,
        session_token: data.sessionToken,
        videoRef: videoRef.current,
        audioRef: audioRef.current,
        enableConsoleLogs: false,
        SimliURL: 'wss://api.simli.ai',
        // Disable SDK-level retries — hook handles retries to avoid doubling
        maxRetryAttempts: 0,
        retryDelay_ms: 0,
        videoReceivedTimeout: 15000,
        enableSFU: false,
        model: 'fasttalk',
      });

      simliClient.on('connected', () => {
        if (!mountedRef.current) return;
        prodLogWarn('LiveKitSimli', 'Connected');
        setState('connected');
        retryCountRef.current = 0;
        isConnectingRef.current = false;
      });

      simliClient.on('disconnected', () => {
        if (!mountedRef.current) return;
        prodLogWarn('LiveKitSimli', 'Disconnected');
        setState('idle');
        isConnectingRef.current = false;
        attachedTrackIdRef.current = null;
      });

      simliClient.on('failed', (reason?: string) => {
        if (!mountedRef.current) return;
        prodLogError('LiveKitSimli', 'Connection failed', { reason });
        isConnectingRef.current = false;
        attachedTrackIdRef.current = null;

        retryCountRef.current++;
        if (retryCountRef.current < MAX_RETRY_ATTEMPTS) {
          prodLogWarn('LiveKitSimli', 'Retrying', {
            attempt: retryCountRef.current,
            maxAttempts: MAX_RETRY_ATTEMPTS,
          });
          setState('connecting');
          setTimeout(() => {
            if (mountedRef.current && !disabledForSession) {
              connect(true);
            }
          }, RETRY_DELAY_MS);
        } else {
          prodLogError('LiveKitSimli', 'Disabled after max retries', {});
          disabledForSession = true;
          setState('disabled');
        }
      });

      prodLogWarn('LiveKitSimli', 'Starting connection');
      await simliClient.start();
    } catch (err) {
      if (!mountedRef.current) return;
      prodLogError('LiveKitSimli', 'Connect error', {
        error: err instanceof Error ? err.message : String(err),
      });
      isConnectingRef.current = false;

      retryCountRef.current++;
      if (retryCountRef.current < MAX_RETRY_ATTEMPTS) {
        setState('connecting');
        setTimeout(() => {
          if (mountedRef.current && !disabledForSession) {
            connect(true);
          }
        }, RETRY_DELAY_MS);
      } else {
        prodLogError('LiveKitSimli', 'Disabled after max retries (catch)', {});
        disabledForSession = true;
        setState('disabled');
      }
    }
  }, [faceId]);

  // --------------------------------------------------------------------------
  // Disconnect from Simli (does NOT reset disabled state)
  // --------------------------------------------------------------------------

  const disconnect = useCallback(async () => {
    isConnectingRef.current = false;
    attachedTrackIdRef.current = null;

    if (simliClientRef.current) {
      simliClientRef.current.close();
      simliClientRef.current = null;
      await new Promise(resolve => setTimeout(resolve, CLEANUP_DELAY_MS));
    }

    if (videoRef.current) videoRef.current.srcObject = null;
    if (audioRef.current) audioRef.current.srcObject = null;

    // Preserve 'disabled' — don't reset to idle if permanently failed
    setState(prev => (prev === 'disabled' ? 'disabled' : 'idle'));
  }, []);

  // --------------------------------------------------------------------------
  // Lifecycle: connect/disconnect based on enabled flag
  // --------------------------------------------------------------------------

  useEffect(() => {
    mountedRef.current = true;

    if (enabled && !disabledForSession) {
      connect();
    } else if (!enabled) {
      disconnect();
    }

    return () => {
      mountedRef.current = false;
      disconnect();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [enabled, faceId]);

  // --------------------------------------------------------------------------
  // Attach agent audio track to Simli when both are ready.
  // Re-attaches when the track object changes (e.g. after resubscribe).
  // --------------------------------------------------------------------------

  useEffect(() => {
    if (
      state !== 'connected' ||
      !agentAudioTrack ||
      !simliClientRef.current
    ) {
      return;
    }

    const trackId = agentAudioTrack.id;
    if (attachedTrackIdRef.current === trackId) {
      return; // Same track already attached
    }

    prodLogWarn('LiveKitSimli', 'Attaching agent audio track to Simli', {
      trackId,
      trackLabel: agentAudioTrack.label,
      previousTrackId: attachedTrackIdRef.current,
    });

    try {
      simliClientRef.current.listenToMediastreamTrack(agentAudioTrack);
      attachedTrackIdRef.current = trackId;
      prodLogWarn('LiveKitSimli', 'Audio track attached');
    } catch (err) {
      prodLogError('LiveKitSimli', 'Failed to attach audio track', {
        error: err instanceof Error ? err.message : String(err),
      });
    }
  }, [state, agentAudioTrack]);

  return { videoRef, audioRef, state };
};
