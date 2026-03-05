import React from 'react';
import {
  LiveKitRoom,
  GridLayout,
  ParticipantTile,
  RoomAudioRenderer,
  useParticipants,
  useTracks,
} from '@livekit/components-react';
import { Track } from 'livekit-client';
import CustomControlBar from './CustomControlBar';

function ParticipantGrid() {
  const participants = useParticipants();
  const tracks = useTracks(
    [
      { source: Track.Source.Camera, withPlaceholder: true },
      { source: Track.Source.ScreenShare, withPlaceholder: false },
    ],
    { onlySubscribed: false }
  );
  const [connectionTimeout, setConnectionTimeout] = React.useState(false);

  // Set timeout to show error if participants don't load within 10 seconds
  React.useEffect(() => {
    // HIGH FIX: Reset connectionTimeout when participants load
    // Without this: error shows immediately after disconnect (no grace period)
    // Scenario: timeout fires at T=11s, participants load at T=15s (error hidden),
    // participant disconnects at T=60s → error shows immediately (connectionTimeout still true)
    if (participants && participants.length > 0) {
      setConnectionTimeout(false);
      return;
    }

    const timer = setTimeout(() => {
      if (!participants || participants.length === 0) {
        setConnectionTimeout(true);
      }
    }, 10000);

    return () => clearTimeout(timer);
  }, [participants]);

  // Guard against undefined/null participants (defensive)
  const safeParticipants = participants || [];
  const safeTracks = tracks || [];

  // Show loading state if no participants yet and not timed out
  if (safeParticipants.length === 0 && !connectionTimeout) {
    return (
      <div className="flex-1 flex items-center justify-center">
        <div className="text-center">
          <svg
            className="animate-spin h-12 w-12 text-blue-500 mx-auto mb-4"
            fill="none"
            viewBox="0 0 24 24"
          >
            <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"/>
            <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"/>
          </svg>
          <p className="text-gray-300">Connecting to video...</p>
        </div>
      </div>
    );
  }

  // Show error if timed out with no participants
  if (safeParticipants.length === 0 && connectionTimeout) {
    return (
      <div className="flex-1 flex items-center justify-center">
        <div className="text-center p-8">
          <div className="text-red-500 mb-4">
            <svg className="w-16 h-16 mx-auto" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M12 8v4m0 4h.01M21 12a9 9 0 11-18 0 9 9 0 0118 0z"/>
            </svg>
          </div>
          <h3 className="text-xl font-semibold text-white mb-2">Connection Error</h3>
          <p className="text-gray-300 mb-4">Unable to connect to the video room. Please check your connection and try again.</p>
        </div>
      </div>
    );
  }

  return (
    <div className="flex-1 overflow-hidden">
      {safeTracks.length > 0 ? (
        <GridLayout tracks={safeTracks}>
          <ParticipantTile />
        </GridLayout>
      ) : (
        <div className="flex-1 flex items-center justify-center">
          <p className="text-gray-300">Connected. Waiting for video tracks...</p>
        </div>
      )}
    </div>
  );
}

export default function VideoRoom({ wsUrl, token, roomName, isHost, aiEnabled, hostSecret, onDisconnected, onError, onReconnecting, onReconnected }) {
  return (
    <div className="h-screen w-screen flex flex-col bg-gray-900">
      <LiveKitRoom
        serverUrl={wsUrl}
        token={token}
        connect={true}
        onDisconnected={onDisconnected}
        onError={onError}
        onReconnecting={onReconnecting}
        onConnected={onReconnected}
        data-lk-theme="default"
        className="flex-1 flex flex-col"
      >
        {/* Audio Renderer - renders audio elements for all participants */}
        <RoomAudioRenderer />

        {/* Video Grid */}
        <ParticipantGrid />

        {/* Control Bar */}
        <CustomControlBar
          roomName={roomName}
          isHost={isHost}
          aiEnabled={aiEnabled}
          hostSecret={hostSecret}
          onDisconnected={onDisconnected}
        />
      </LiveKitRoom>
    </div>
  );
}
