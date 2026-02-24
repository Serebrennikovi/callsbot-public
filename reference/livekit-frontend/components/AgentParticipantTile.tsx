/**
 * AgentParticipantTile - Custom ParticipantTile wrapper for LiveKit GridLayout.
 *
 * For the AI agent (bizzy-ai): renders Simli animated avatar overlay on top of
 * the standard ParticipantTile (which provides name label, speaking indicator, etc.)
 *
 * For all other participants: renders the standard ParticipantTile unchanged.
 *
 * IMPORTANT: <video> and <audio> elements are ALWAYS in the DOM (hidden via CSS
 * when not connected). Simli requires refs to be present before start() is called.
 */

import React, { useState, useEffect } from 'react';
import {
  ParticipantTile,
  useMaybeTrackRefContext,
  useRoomContext,
} from '@livekit/components-react';
import { RoomEvent, RemoteParticipant } from 'livekit-client';
import { Loader2 } from 'lucide-react';
import { useLiveKitSimli } from '../hooks/useLiveKitSimli';
import { SIMLI_AVATARS, DEFAULT_SIMLI_FACE_ID } from '@/data/simliAvatars';
import { prodLogWarn } from '@/utils/prodLogger';

const AGENT_IDENTITY = 'bizzy-ai';
const AGENT_DISPLAY_NAME = 'GPT';
const AGENT_ATTRIBUTE_KEY = 'bizzy_agent';

/** Same flexible check as useLiveKitAgentAI.isBizzyAgent */
const isBizzyAgent = (participant: { identity: string; name?: string; attributes?: Record<string, string> } | undefined) => {
  if (!participant) return false;
  if (participant.identity === AGENT_IDENTITY) return true;
  if (participant.name?.toLowerCase() === AGENT_DISPLAY_NAME.toLowerCase()) return true;
  if (participant.attributes?.[AGENT_ATTRIBUTE_KEY] === 'true') return true;
  return false;
};

const defaultThumbnail = SIMLI_AVATARS.find(
  (a) => a.faceId === DEFAULT_SIMLI_FACE_ID,
)?.thumbnailUrl;

export const AgentParticipantTile: React.FC = () => {
  const trackRef = useMaybeTrackRefContext();
  const room = useRoomContext();
  const participant = trackRef?.participant;
  const isAgent = isBizzyAgent(participant as any);

  // Log agent detection for debugging
  React.useEffect(() => {
    if (participant) {
      prodLogWarn('AgentParticipantTile', 'Participant check', {
        identity: participant.identity,
        name: participant.name || '(none)',
        isAgent,
      });
    }
  }, [participant?.identity, isAgent]);

  // Track agent's audio MediaStreamTrack reactively via room events
  const [agentAudioTrack, setAgentAudioTrack] = useState<MediaStreamTrack | null>(null);

  useEffect(() => {
    if (!isAgent || !room) {
      setAgentAudioTrack(null);
      return;
    }

    const findAgentAudioTrack = (): MediaStreamTrack | null => {
      // Search by exact identity first, then flexible match
      let agentParticipant = room.remoteParticipants.get(AGENT_IDENTITY);
      if (!agentParticipant) {
        for (const p of room.remoteParticipants.values()) {
          if (isBizzyAgent(p)) {
            agentParticipant = p;
            break;
          }
        }
      }
      if (!agentParticipant) return null;
      for (const pub of agentParticipant.audioTrackPublications.values()) {
        if (pub.track?.mediaStreamTrack && pub.isSubscribed) {
          return pub.track.mediaStreamTrack;
        }
      }
      return null;
    };

    // Check immediately
    setAgentAudioTrack(findAgentAudioTrack());

    // Listen for track subscription changes
    const handleTrackSubscribed = (
      _track: any,
      _pub: any,
      participant: RemoteParticipant,
    ) => {
      if (isBizzyAgent(participant)) {
        setAgentAudioTrack(findAgentAudioTrack());
      }
    };

    const handleTrackUnsubscribed = (
      _track: any,
      _pub: any,
      participant: RemoteParticipant,
    ) => {
      if (isBizzyAgent(participant)) {
        setAgentAudioTrack(findAgentAudioTrack());
      }
    };

    room.on(RoomEvent.TrackSubscribed, handleTrackSubscribed);
    room.on(RoomEvent.TrackUnsubscribed, handleTrackUnsubscribed);

    return () => {
      room.off(RoomEvent.TrackSubscribed, handleTrackSubscribed);
      room.off(RoomEvent.TrackUnsubscribed, handleTrackUnsubscribed);
    };
  }, [isAgent, room]);

  const { videoRef, audioRef, state } = useLiveKitSimli({
    agentAudioTrack,
    enabled: isAgent,
    faceId: DEFAULT_SIMLI_FACE_ID,
  });

  // Non-agent participants: standard tile
  if (!isAgent) {
    return <ParticipantTile />;
  }

  // Agent participant: ParticipantTile + Simli overlay
  return (
    <div className="lk-participant-tile relative">
      {/* Base tile provides: name label, connection quality, speaking border */}
      <ParticipantTile />

      {/*
        Simli <video> — ALWAYS mounted so ref is available before connect().
        Visibility controlled via CSS (opacity + pointer-events).
      */}
      <video
        ref={videoRef}
        autoPlay
        playsInline
        className={`absolute inset-0 w-full h-full object-cover rounded-[inherit] z-10 pointer-events-none transition-opacity duration-300 ${
          state === 'connected' ? 'opacity-100' : 'opacity-0'
        }`}
      />

      {/* Simli internal audio element — ALWAYS mounted, muted (LiveKit handles audio) */}
      <audio ref={audioRef} autoPlay style={{ display: 'none' }} />

      {/* Loading overlay */}
      {state === 'connecting' && (
        <div className="absolute inset-0 flex items-center justify-center bg-black/50 z-10 pointer-events-none">
          <Loader2 className="w-8 h-8 animate-spin text-white" />
        </div>
      )}

      {/* Fallback: static avatar thumbnail when Simli failed or disabled */}
      {(state === 'error' || state === 'disabled') && defaultThumbnail && (
        <div className="absolute inset-0 flex items-center justify-center bg-black/80 z-10 pointer-events-none">
          <img
            src={defaultThumbnail}
            alt="AI Avatar"
            className="w-24 h-24 rounded-full object-cover"
          />
        </div>
      )}
    </div>
  );
};

export default AgentParticipantTile;
