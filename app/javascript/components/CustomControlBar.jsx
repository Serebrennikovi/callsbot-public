import React from 'react';
import { useRoomContext } from '@livekit/components-react';
import { useTrackToggle } from '@livekit/components-react';
import { Track } from 'livekit-client';
import AiVoiceToggle from './AiVoiceToggle';

export default function CustomControlBar({ roomName, isHost, aiEnabled, hostSecret, onDisconnected }) {
  const room = useRoomContext();
  const { enabled: micEnabled, toggle: toggleMic } = useTrackToggle({ source: Track.Source.Microphone });
  const { enabled: cameraEnabled, toggle: toggleCamera } = useTrackToggle({ source: Track.Source.Camera });
  const { enabled: screenShareEnabled, toggle: toggleScreenShare } = useTrackToggle({ source: Track.Source.ScreenShare });
  const [isLeaving, setIsLeaving] = React.useState(false);
  const [isEnding, setIsEnding] = React.useState(false);
  const [endError, setEndError] = React.useState(null);

  const handleLeave = async () => {
    if (isLeaving) return; // Prevent double-click
    setIsLeaving(true);

    try {
      // CRITICAL FIX: Wrap disconnect() with timeout to prevent infinite hang
      // LiveKit SDK v2.0.0-v2.0.3 has bug where disconnect() can hang indefinitely if server unresponsive
      // Timeout prevents UI freeze + orphaned LiveKit sessions (cascading failure on server)
      await Promise.race([
        room.disconnect(),
        new Promise((_, reject) =>
          setTimeout(() => reject(new Error('Disconnect timeout')), 5000)
        )
      ]);
    } catch (error) {
      console.error('[CustomControlBar] Error disconnecting:', error);
      // CRITICAL: If disconnect times out, manually trigger cleanup via parent callback
      // This prevents user from being trapped on "Leaving..." screen forever
      // Parent component (VideoRoom) passes onDisconnected which updates RoomApp state to 'ended'
      if (onDisconnected) {
        onDisconnected();
      }
    }
  };

  const handleEndForEveryone = async () => {
    if (isEnding) return;
    setIsEnding(true);
    setEndError(null);

    try {
      const response = await fetch(`/api/rooms/${roomName}`, {
        method: 'DELETE',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ host_secret: hostSecret }),
      });

      if (!response.ok) {
        let errorMessage = `Failed to end room (${response.status})`;
        try {
          const data = await response.json();
          if (data.error) errorMessage = data.error;
        } catch {}
        console.error('[CustomControlBar] Error ending room for everyone:', errorMessage);
        setEndError(errorMessage);
        setIsEnding(false);
        return;
      }
    } catch (error) {
      console.error('[CustomControlBar] Network error ending room for everyone:', error);
      setEndError('Network error. Please try again.');
      setIsEnding(false);
      return;
    }

    // Disconnect locally only after successful server response
    try {
      await Promise.race([
        room.disconnect(),
        new Promise((_, reject) => setTimeout(() => reject(new Error('Disconnect timeout')), 5000))
      ]);
    } catch {
      if (onDisconnected) onDisconnected();
    }
  };

  return (
    <div className="fixed bottom-0 left-0 right-0 bg-gray-800 border-t border-gray-700 p-4">
      <div className="max-w-screen-lg mx-auto flex items-center justify-center gap-4">
        {/* Microphone Toggle */}
        <button
          onClick={toggleMic}
          className={`flex items-center justify-center w-14 h-14 rounded-full transition-all duration-200 ${
            micEnabled
              ? 'bg-gray-700 hover:bg-gray-600 text-white'
              : 'bg-red-600 hover:bg-red-700 text-white'
          }`}
          title={micEnabled ? 'Mute microphone' : 'Unmute microphone'}
        >
          {micEnabled ? (
            <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M19 11a7 7 0 01-7 7m0 0a7 7 0 01-7-7m7 7v4m0 0H8m4 0h4m-4-8a3 3 0 01-3-3V5a3 3 0 116 0v6a3 3 0 01-3 3z"
              />
            </svg>
          ) : (
            <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M5.586 15H4a1 1 0 01-1-1v-4a1 1 0 011-1h1.586l4.707-4.707C10.923 3.663 12 4.109 12 5v14c0 .891-1.077 1.337-1.707.707L5.586 15z M17 14l2-2m0 0l2-2m-2 2l-2-2m2 2l2 2"
              />
            </svg>
          )}
        </button>

        {/* Camera Toggle */}
        <button
          onClick={toggleCamera}
          className={`flex items-center justify-center w-14 h-14 rounded-full transition-all duration-200 ${
            cameraEnabled
              ? 'bg-gray-700 hover:bg-gray-600 text-white'
              : 'bg-red-600 hover:bg-red-700 text-white'
          }`}
          title={cameraEnabled ? 'Turn camera off' : 'Turn camera on'}
        >
          {cameraEnabled ? (
            <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M15 10l4.553-2.276A1 1 0 0121 8.618v6.764a1 1 0 01-1.447.894L15 14M5 18h8a2 2 0 002-2V8a2 2 0 00-2-2H5a2 2 0 00-2 2v8a2 2 0 002 2z"
              />
            </svg>
          ) : (
            <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M18.364 18.364A9 9 0 005.636 5.636m12.728 12.728A9 9 0 015.636 5.636m12.728 12.728L5.636 5.636"
              />
            </svg>
          )}
        </button>

        {/* Screen Share Toggle */}
        <button
          onClick={toggleScreenShare}
          className={`flex items-center justify-center w-14 h-14 rounded-full transition-all duration-200 ${
            screenShareEnabled
              ? 'bg-blue-600 hover:bg-blue-700 text-white'
              : 'bg-gray-700 hover:bg-gray-600 text-white'
          }`}
          title={screenShareEnabled ? 'Stop sharing screen' : 'Share screen'}
        >
          <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path
              strokeLinecap="round"
              strokeLinejoin="round"
              strokeWidth={2}
              d="M9.75 17L9 20l-1 1h8l-1-1-.75-3M3 13h18M5 17h14a2 2 0 002-2V5a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z"
            />
          </svg>
        </button>

        {/* Leave Room Button */}
        <button
          onClick={handleLeave}
          disabled={isLeaving}
          className="flex items-center justify-center px-6 h-14 bg-red-600 hover:bg-red-700 disabled:bg-red-800 disabled:cursor-not-allowed text-white font-medium rounded-full transition-all duration-200"
          title="Leave room"
        >
          {isLeaving ? (
            <>
              <svg className="animate-spin w-5 h-5 mr-2" fill="none" viewBox="0 0 24 24">
                <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"/>
                <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"/>
              </svg>
              Leaving...
            </>
          ) : (
            <>
              <svg className="w-5 h-5 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path
                  strokeLinecap="round"
                  strokeLinejoin="round"
                  strokeWidth={2}
                  d="M17 16l4-4m0 0l-4-4m4 4H7m6 4v1a3 3 0 01-3 3H6a3 3 0 01-3-3V7a3 3 0 013-3h4a3 3 0 013 3v1"
                />
              </svg>
              Leave Room
            </>
          )}
        </button>

        <AiVoiceToggle isHost={isHost} aiEnabled={aiEnabled} />

        {/* End for Everyone — host only */}
        {isHost && endError && (
          <span className="text-red-400 text-sm">{endError}</span>
        )}
        {isHost && (
          <button
            onClick={handleEndForEveryone}
            disabled={isEnding}
            className="flex items-center justify-center px-6 h-14 bg-orange-600 hover:bg-orange-700 disabled:bg-orange-800 disabled:cursor-not-allowed text-white font-medium rounded-full transition-all duration-200"
            title="End call for everyone"
          >
            {isEnding ? (
              <>
                <svg className="animate-spin w-5 h-5 mr-2" fill="none" viewBox="0 0 24 24">
                  <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"/>
                  <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"/>
                </svg>
                Ending...
              </>
            ) : (
              <>
                <svg className="w-5 h-5 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12"/>
                </svg>
                End for Everyone
              </>
            )}
          </button>
        )}
      </div>
    </div>
  );
}
