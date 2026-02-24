/**
 * useLiveKitAudioMixer - Echo-safe audio mixer for LiveKit + OpenAI Realtime
 *
 * Mixes all audio tracks from room participants EXCEPT the 'ai-assistant' track
 * to prevent feedback loop where AI hears itself.
 *
 * Architecture:
 * - Local Mic (host) ─────┐
 *                         ├──► Audio Mixer ──► Mixed Stream for OpenAI
 * - Remote Participants ──┘    (Web Audio API)
 * - AI Output ──────────X (excluded!)
 */

import { useState, useEffect, useRef, useCallback } from 'react';
import { useRoomContext, useRemoteParticipants, useLocalParticipant } from '@livekit/components-react';
import { RoomEvent, Track, RemoteTrackPublication, LocalTrackPublication } from 'livekit-client';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';

interface UseLiveKitAudioMixerOptions {
  /** Whether the mixer is enabled */
  enabled: boolean;
  /** Track name to exclude from mix (default: 'ai-assistant') */
  excludeTrackName?: string;
}

interface UseLiveKitAudioMixerReturn {
  /** Mixed audio stream ready for OpenAI */
  mixedStream: MediaStream | null;
  /** Whether mixer is active */
  isActive: boolean;
  /** Manually trigger mix rebuild */
  rebuildMix: () => void;
  /** Error if any */
  error: Error | null;
}

export const useLiveKitAudioMixer = ({
  enabled,
  excludeTrackName = 'ai-assistant',
}: UseLiveKitAudioMixerOptions): UseLiveKitAudioMixerReturn => {
  const room = useRoomContext();
  const remoteParticipants = useRemoteParticipants();
  const { localParticipant } = useLocalParticipant();

  const [mixedStream, setMixedStream] = useState<MediaStream | null>(null);
  const [isActive, setIsActive] = useState(false);
  const [error, setError] = useState<Error | null>(null);

  // Refs for cleanup
  const audioContextRef = useRef<AudioContext | null>(null);
  const destinationRef = useRef<MediaStreamAudioDestinationNode | null>(null);
  const sourceNodesRef = useRef<Map<string, MediaStreamAudioSourceNode>>(new Map());
  const gainNodesRef = useRef<Map<string, GainNode>>(new Map());

  /**
   * Get all audio tracks to mix (excluding AI track)
   */
  const getTracksForMix = useCallback((): Array<{ id: string; track: MediaStreamTrack }> => {
    const tracks: Array<{ id: string; track: MediaStreamTrack }> = [];

    // 1. Local microphone track
    if (localParticipant) {
      const micPub = localParticipant.getTrackPublication(Track.Source.Microphone);
      if (micPub?.track?.mediaStreamTrack && micPub.trackName !== excludeTrackName) {
        tracks.push({
          id: `local-mic`,
          track: micPub.track.mediaStreamTrack,
        });
      }
    }

    // 2. Remote participants' audio tracks (excluding ai-assistant)
    for (const participant of remoteParticipants) {
      for (const pub of participant.audioTrackPublications.values()) {
        // Skip AI assistant track to prevent feedback
        if (pub.trackName === excludeTrackName) {
          continue;
        }

        if (pub.track?.mediaStreamTrack && pub.isSubscribed && !pub.isMuted) {
          tracks.push({
            id: `${participant.identity}-${pub.trackSid}`,
            track: pub.track.mediaStreamTrack,
          });
        }
      }
    }

    return tracks;
  }, [localParticipant, remoteParticipants, excludeTrackName]);

  /**
   * Build or rebuild the audio mix
   */
  const rebuildMix = useCallback(() => {
    if (!enabled) {
      return;
    }

    try {
      // Create AudioContext if needed
      if (!audioContextRef.current || audioContextRef.current.state === 'closed') {
        audioContextRef.current = new AudioContext();
        destinationRef.current = audioContextRef.current.createMediaStreamDestination();
        prodLogWarn('LiveKitAudioMixer', 'AudioContext created', {
          sampleRate: audioContextRef.current.sampleRate,
        });
      }

      const audioContext = audioContextRef.current;
      const destination = destinationRef.current;

      if (!destination) {
        throw new Error('No destination node');
      }

      // Resume if suspended
      if (audioContext.state === 'suspended') {
        audioContext.resume();
      }

      // Get current tracks
      const tracks = getTracksForMix();
      const currentTrackIds = new Set(tracks.map(t => t.id));

      // Remove nodes for tracks that no longer exist
      for (const [id, sourceNode] of sourceNodesRef.current.entries()) {
        if (!currentTrackIds.has(id)) {
          sourceNode.disconnect();
          sourceNodesRef.current.delete(id);

          const gainNode = gainNodesRef.current.get(id);
          if (gainNode) {
            gainNode.disconnect();
            gainNodesRef.current.delete(id);
          }

          prodLogWarn('LiveKitAudioMixer', 'Removed track from mix', { trackId: id });
        }
      }

      // Add new tracks
      for (const { id, track } of tracks) {
        if (!sourceNodesRef.current.has(id)) {
          try {
            const stream = new MediaStream([track]);
            const source = audioContext.createMediaStreamSource(stream);
            const gain = audioContext.createGain();
            gain.gain.value = 1.0;

            source.connect(gain);
            gain.connect(destination);

            sourceNodesRef.current.set(id, source);
            gainNodesRef.current.set(id, gain);

            prodLogWarn('LiveKitAudioMixer', 'Added track to mix', { trackId: id });
          } catch (trackError) {
            prodLogError('LiveKitAudioMixer', 'Failed to add track', {
              trackId: id,
              error: trackError instanceof Error ? trackError.message : String(trackError),
            });
          }
        }
      }

      // Update mixed stream
      setMixedStream(destination.stream);
      setIsActive(tracks.length > 0);
      setError(null);

      prodLogWarn('LiveKitAudioMixer', 'Mix rebuilt', {
        trackCount: tracks.length,
        trackIds: tracks.map(t => t.id),
      });

    } catch (err) {
      const mixError = err instanceof Error ? err : new Error(String(err));
      prodLogError('LiveKitAudioMixer', 'Failed to build mix', {
        error: mixError.message,
      });
      setError(mixError);
      setIsActive(false);
    }
  }, [enabled, getTracksForMix]);

  /**
   * Subscribe to room events that require mix rebuild
   */
  useEffect(() => {
    if (!enabled || !room) {
      return;
    }

    const handleTrackSubscribed = () => {
      rebuildMix();
    };

    const handleTrackUnsubscribed = () => {
      rebuildMix();
    };

    const handleTrackMuted = () => {
      rebuildMix();
    };

    const handleTrackUnmuted = () => {
      rebuildMix();
    };

    const handleParticipantConnected = () => {
      rebuildMix();
    };

    const handleParticipantDisconnected = () => {
      rebuildMix();
    };

    const handleLocalTrackPublished = () => {
      rebuildMix();
    };

    const handleLocalTrackUnpublished = () => {
      rebuildMix();
    };

    // Subscribe to events
    room.on(RoomEvent.TrackSubscribed, handleTrackSubscribed);
    room.on(RoomEvent.TrackUnsubscribed, handleTrackUnsubscribed);
    room.on(RoomEvent.TrackMuted, handleTrackMuted);
    room.on(RoomEvent.TrackUnmuted, handleTrackUnmuted);
    room.on(RoomEvent.ParticipantConnected, handleParticipantConnected);
    room.on(RoomEvent.ParticipantDisconnected, handleParticipantDisconnected);
    room.on(RoomEvent.LocalTrackPublished, handleLocalTrackPublished);
    room.on(RoomEvent.LocalTrackUnpublished, handleLocalTrackUnpublished);

    // Initial build
    rebuildMix();

    return () => {
      room.off(RoomEvent.TrackSubscribed, handleTrackSubscribed);
      room.off(RoomEvent.TrackUnsubscribed, handleTrackUnsubscribed);
      room.off(RoomEvent.TrackMuted, handleTrackMuted);
      room.off(RoomEvent.TrackUnmuted, handleTrackUnmuted);
      room.off(RoomEvent.ParticipantConnected, handleParticipantConnected);
      room.off(RoomEvent.ParticipantDisconnected, handleParticipantDisconnected);
      room.off(RoomEvent.LocalTrackPublished, handleLocalTrackPublished);
      room.off(RoomEvent.LocalTrackUnpublished, handleLocalTrackUnpublished);
    };
  }, [enabled, room, rebuildMix]);

  /**
   * Cleanup on unmount or when disabled
   */
  useEffect(() => {
    if (!enabled) {
      // Cleanup all nodes
      for (const source of sourceNodesRef.current.values()) {
        source.disconnect();
      }
      sourceNodesRef.current.clear();

      for (const gain of gainNodesRef.current.values()) {
        gain.disconnect();
      }
      gainNodesRef.current.clear();

      if (audioContextRef.current && audioContextRef.current.state !== 'closed') {
        audioContextRef.current.close();
        audioContextRef.current = null;
      }
      destinationRef.current = null;

      setMixedStream(null);
      setIsActive(false);
    }

    return () => {
      // Final cleanup on unmount
      for (const source of sourceNodesRef.current.values()) {
        source.disconnect();
      }
      sourceNodesRef.current.clear();

      for (const gain of gainNodesRef.current.values()) {
        gain.disconnect();
      }
      gainNodesRef.current.clear();

      if (audioContextRef.current && audioContextRef.current.state !== 'closed') {
        audioContextRef.current.close();
      }
    };
  }, [enabled]);

  return {
    mixedStream,
    isActive,
    rebuildMix,
    error,
  };
};

export default useLiveKitAudioMixer;
