import React from 'react';
import {
  useTracks,
  useLocalParticipant,
  GridLayout,
  FocusLayout,
  FocusLayoutContainer,
  CarouselLayout,
  LayoutContextProvider,
  useCreateLayoutContext,
  usePinnedTracks,
  isTrackReference,
} from '@livekit/components-react';
import { AgentParticipantTile } from './AgentParticipantTile';
import { Track, RoomEvent } from 'livekit-client';
import { isEqualTrackRef } from '@livekit/components-core';
import { prodLogWarn } from '@/utils/prodLogger';

/**
 * Custom VideoLayout that properly handles screen share.
 * Unlike the default VideoConference, this updates on TrackPublished events.
 */
export const CustomVideoLayout: React.FC = () => {
  const { localParticipant } = useLocalParticipant();
  const lastAutoFocusedScreenShareTrack = React.useRef<any>(null);

  // Get all tracks - important: don't limit updateOnlyOn to ActiveSpeakersChanged
  // This ensures we catch screen share publications
  const tracks = useTracks(
    [
      { source: Track.Source.Camera, withPlaceholder: true },
      { source: Track.Source.ScreenShare, withPlaceholder: false },
    ],
    {
      updateOnlyOn: [
        RoomEvent.ActiveSpeakersChanged,
        RoomEvent.TrackPublished,
        RoomEvent.TrackUnpublished,
        RoomEvent.LocalTrackPublished,
        RoomEvent.LocalTrackUnpublished,
        RoomEvent.TrackSubscribed,
        RoomEvent.TrackUnsubscribed,
      ],
      onlySubscribed: false,
    },
  );

  const layoutContext = useCreateLayoutContext();

  // Filter screen share tracks
  const screenShareTracks = tracks
    .filter(isTrackReference)
    .filter((track) => track.publication.source === Track.Source.ScreenShare);

  const focusTrack = usePinnedTracks(layoutContext)?.[0];
  const carouselTracks = tracks.filter((track) => !isEqualTrackRef(track, focusTrack));

  // Log for debugging
  React.useEffect(() => {
    prodLogWarn('CustomVideoLayout', 'Tracks update', {
      operation: 'tracks_update',
      totalTracks: tracks.length,
      screenShareTracks: screenShareTracks.length,
      focusTrackSid: focusTrack?.publication?.trackSid,
      localParticipantSid: localParticipant?.sid,
      tracksSummary: tracks.map(t => ({
        source: t.source,
        participantIdentity: t.participant?.identity,
        isLocal: t.participant?.sid === localParticipant?.sid,
      })),
    });
  }, [tracks, screenShareTracks, focusTrack, localParticipant]);

  // Auto-focus screen share when it appears
  React.useEffect(() => {
    if (
      screenShareTracks.length > 0 &&
      lastAutoFocusedScreenShareTrack.current === null
    ) {
      prodLogWarn('CustomVideoLayout', 'Auto-focusing screen share', {
        operation: 'auto_focus_screen_share',
        trackSid: screenShareTracks[0]?.publication?.trackSid,
      });
      layoutContext.pin.dispatch?.({ msg: 'set_pin', trackReference: screenShareTracks[0] });
      lastAutoFocusedScreenShareTrack.current = screenShareTracks[0];
    } else if (
      lastAutoFocusedScreenShareTrack.current &&
      !screenShareTracks.some(
        (track) =>
          track.publication.trackSid ===
          lastAutoFocusedScreenShareTrack.current?.publication?.trackSid,
      )
    ) {
      prodLogWarn('CustomVideoLayout', 'Clearing screen share focus', {
        operation: 'clear_screen_share_focus',
      });
      layoutContext.pin.dispatch?.({ msg: 'clear_pin' });
      lastAutoFocusedScreenShareTrack.current = null;
    }
  }, [screenShareTracks, layoutContext.pin]);

  return (
    <LayoutContextProvider value={layoutContext}>
      <div className="lk-video-conference-inner h-full">
        {!focusTrack ? (
          <div className="lk-grid-layout-wrapper h-full">
            <GridLayout tracks={tracks}>
              <AgentParticipantTile />
            </GridLayout>
          </div>
        ) : (
          <div className="lk-focus-layout-wrapper h-full">
            <FocusLayoutContainer>
              <CarouselLayout tracks={carouselTracks}>
                <AgentParticipantTile />
              </CarouselLayout>
              {focusTrack && <FocusLayout trackRef={focusTrack} />}
            </FocusLayoutContainer>
          </div>
        )}
      </div>
    </LayoutContextProvider>
  );
};

export default CustomVideoLayout;
