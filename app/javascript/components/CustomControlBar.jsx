import React from 'react';
import { useRoomContext } from '@livekit/components-react';
import { useTrackToggle } from '@livekit/components-react';
import { RoomEvent, Track } from 'livekit-client';
import AiVoiceToggle from './AiVoiceToggle';
import LeaveActionDialog from './LeaveActionDialog';

const DISCONNECT_TIMEOUT_MS = 5000;
const END_FOR_EVERYONE_TIMEOUT_MS = 10000;
const MEDIA_BUTTON_BASE_CLASS = 'flex items-center justify-center w-14 h-14 rounded-full transition-all duration-200 disabled:opacity-60 disabled:cursor-not-allowed';

export default function CustomControlBar({ roomName, isHost, aiEnabled, hostSecret, onDisconnected }) {
  const room = useRoomContext();
  const handleDeviceError = React.useCallback((source, error) => {
    console.warn(`[CustomControlBar] ${source} device error:`, error);
  }, []);
  const handleMicDeviceError = React.useCallback((error) => {
    handleDeviceError(Track.Source.Microphone, error);
  }, [handleDeviceError]);
  const handleCameraDeviceError = React.useCallback((error) => {
    handleDeviceError(Track.Source.Camera, error);
  }, [handleDeviceError]);
  const handleScreenShareDeviceError = React.useCallback((error) => {
    handleDeviceError(Track.Source.ScreenShare, error);
  }, [handleDeviceError]);
  const {
    enabled: micEnabled,
    pending: micPending,
    buttonProps: micButtonProps,
  } = useTrackToggle({
    source: Track.Source.Microphone,
    onDeviceError: handleMicDeviceError,
  });
  const {
    enabled: cameraEnabled,
    pending: cameraPending,
    buttonProps: cameraButtonProps,
  } = useTrackToggle({
    source: Track.Source.Camera,
    onDeviceError: handleCameraDeviceError,
  });
  const {
    enabled: screenShareEnabled,
    pending: screenSharePending,
    buttonProps: screenShareButtonProps,
  } = useTrackToggle({
    source: Track.Source.ScreenShare,
    onDeviceError: handleScreenShareDeviceError,
  });
  const [isLeaving, setIsLeaving] = React.useState(false);
  const [isEnding, setIsEnding] = React.useState(false);
  const [isLeaveDialogOpen, setIsLeaveDialogOpen] = React.useState(false);
  const [endError, setEndError] = React.useState(null);
  const endRequestControllerRef = React.useRef(null);
  const micTitle = micPending ? 'Updating microphone...' : (micEnabled ? 'Mute microphone' : 'Unmute microphone');
  const cameraTitle = cameraPending ? 'Updating camera...' : (cameraEnabled ? 'Turn camera off' : 'Turn camera on');
  const screenShareTitle = screenSharePending ? 'Updating screen share...' : (screenShareEnabled ? 'Stop sharing screen' : 'Share screen');

  const disconnectSafely = React.useCallback(async () => {
    let timeoutId;

    try {
      const timeoutPromise = new Promise((_, reject) => {
        timeoutId = setTimeout(() => reject(new Error('Disconnect timeout')), DISCONNECT_TIMEOUT_MS);
      });

      await Promise.race([
        room.disconnect(),
        timeoutPromise,
      ]);
      return true;
    } catch (error) {
      console.error('[CustomControlBar] Error disconnecting:', error);
      if (onDisconnected) {
        onDisconnected();
      }
      return false;
    } finally {
      if (timeoutId) {
        clearTimeout(timeoutId);
      }
    }
  }, [room, onDisconnected]);

  const resetLeaveFlow = React.useCallback(() => {
    if (endRequestControllerRef.current) {
      endRequestControllerRef.current.abort();
      endRequestControllerRef.current = null;
    }
    setIsLeaveDialogOpen(false);
    setIsLeaving(false);
    setIsEnding(false);
    setEndError(null);
  }, []);

  React.useEffect(() => {
    const handleRoomStatusChange = () => {
      resetLeaveFlow();
    };

    room.on(RoomEvent.Reconnecting, handleRoomStatusChange);
    room.on(RoomEvent.Disconnected, handleRoomStatusChange);

    return () => {
      room.off(RoomEvent.Reconnecting, handleRoomStatusChange);
      room.off(RoomEvent.Disconnected, handleRoomStatusChange);
      if (endRequestControllerRef.current) {
        endRequestControllerRef.current.abort();
        endRequestControllerRef.current = null;
      }
    };
  }, [room, resetLeaveFlow]);

  const handleLeaveOnlyMe = async () => {
    if (isLeaving || isEnding) return;
    setIsLeaving(true);
    setEndError(null);

    await disconnectSafely();
  };

  const handleLeaveClick = async () => {
    if (isHost) {
      if (isLeaving || isEnding) return;
      setEndError(null);
      setIsLeaveDialogOpen(true);
      return;
    }
    await handleLeaveOnlyMe();
  };

  const handleCloseDialog = () => {
    if (isLeaving || isEnding) return;
    setIsLeaveDialogOpen(false);
    setEndError(null);
  };

  const handleEndForEveryone = async () => {
    if (isEnding || isLeaving) return;
    setIsEnding(true);
    setEndError(null);

    const controller = new AbortController();
    endRequestControllerRef.current = controller;
    const timeoutId = setTimeout(() => controller.abort(), END_FOR_EVERYONE_TIMEOUT_MS);

    try {
      const response = await fetch(`/api/rooms/${roomName}`, {
        method: 'DELETE',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ host_secret: hostSecret }),
        signal: controller.signal,
      });
      clearTimeout(timeoutId);
      if (endRequestControllerRef.current === controller) {
        endRequestControllerRef.current = null;
      }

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
      const ownsController = endRequestControllerRef.current === controller;
      clearTimeout(timeoutId);
      if (ownsController) {
        endRequestControllerRef.current = null;
      }
      if (error?.name === 'AbortError') {
        if (ownsController) {
          setEndError('Request timed out. Please try again.');
          setIsEnding(false);
        }
      } else {
        console.error('[CustomControlBar] Network error ending room for everyone:', error);
        if (ownsController) {
          setEndError('Network error. Please try again.');
          setIsEnding(false);
        }
      }
      return;
    }

    // Keep dialog visible with "Ending..." until local disconnect finishes.
    await disconnectSafely();
  };

  return (
    <div className="fixed bottom-0 left-0 right-0 bg-gray-800 border-t border-gray-700 p-3 sm:p-4">
      <div className="max-w-screen-lg mx-auto flex items-center justify-center gap-3 sm:gap-4 flex-wrap">
        {/* Microphone Toggle */}
        <button
          {...micButtonProps}
          type="button"
          disabled={micButtonProps.disabled || micPending}
          className={`${MEDIA_BUTTON_BASE_CLASS} ${micButtonProps.className || ''} ${
            micEnabled
              ? 'bg-gray-700 hover:bg-gray-600 text-white'
              : 'bg-red-600 hover:bg-red-700 text-white'
          }`}
          title={micTitle}
          aria-label={micTitle}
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
          {...cameraButtonProps}
          type="button"
          disabled={cameraButtonProps.disabled || cameraPending}
          className={`${MEDIA_BUTTON_BASE_CLASS} ${cameraButtonProps.className || ''} ${
            cameraEnabled
              ? 'bg-gray-700 hover:bg-gray-600 text-white'
              : 'bg-red-600 hover:bg-red-700 text-white'
          }`}
          title={cameraTitle}
          aria-label={cameraTitle}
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
          {...screenShareButtonProps}
          type="button"
          disabled={screenShareButtonProps.disabled || screenSharePending}
          className={`${MEDIA_BUTTON_BASE_CLASS} ${screenShareButtonProps.className || ''} ${
            screenShareEnabled
              ? 'bg-blue-600 hover:bg-blue-700 text-white'
              : 'bg-gray-700 hover:bg-gray-600 text-white'
          }`}
          title={screenShareTitle}
          aria-label={screenShareTitle}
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
          onClick={handleLeaveClick}
          disabled={isLeaving || isEnding}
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
      </div>

      <LeaveActionDialog
        open={isLeaveDialogOpen}
        isLeaving={isLeaving}
        isEnding={isEnding}
        errorMessage={endError}
        onCancel={handleCloseDialog}
        onLeaveOnlyMe={handleLeaveOnlyMe}
        onEndForEveryone={handleEndForEveryone}
      />
    </div>
  );
}
