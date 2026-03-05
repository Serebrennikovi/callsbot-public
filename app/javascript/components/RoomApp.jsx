import React, { useState } from 'react';
import GuestJoinForm from './GuestJoinForm';
import VideoRoom from './VideoRoom';
import ErrorDisplay from './ErrorDisplay';

export default function RoomApp({ roomName, wsUrl, tokenUrl, hostSecret }) {
  // Use single state object for atomic updates (prevents race conditions between setState calls)
  const [roomState, setRoomState] = useState({
    status: 'idle', // idle | joining | connected | reconnecting | error | ended
    token: null,
    error: null,
    isHost: false,
    aiEnabled: true,
  });

  const { status, token, error, isHost, aiEnabled } = roomState;

  const handleJoin = async (name) => {
    // HIGH FIX: Guard against double-click creating duplicate tokens
    // If user double-clicks (50ms apart), prevent second call from proceeding
    // Without this: both calls reach fetch() before state updates → 2 tokens generated
    if (status === 'joining') {
      return;
    }

    setRoomState({ status: 'joining', token: null, error: null, isHost: false, aiEnabled: true });

    try {
      // Create AbortController with 30-second timeout for fetch request
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 30000);

      try {
        const response = await fetch(tokenUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ name, host_secret: hostSecret }),
          signal: controller.signal,
        });

        // CRITICAL FIX: Clear timeout IMMEDIATELY after fetch completes, BEFORE JSON parsing
        // Prevents timeout from firing during slow JSON parsing (which would abort after token already generated)
        clearTimeout(timeoutId);

        if (!response.ok) {
          // Try to extract error message from JSON response
          let errorMessage = `Server error (${response.status})`;
          try {
            const errorData = await response.json();
            if (errorData.error) {
              errorMessage = errorData.error;
            }
          } catch {
            // If JSON parsing fails, try to get text for better diagnostics
            const textBody = await response.text().catch(() => '');
            if (textBody) {
              errorMessage = `Server error (${response.status}): ${textBody.substring(0, 100)}`;
            }
          }
          throw new Error(errorMessage);
        }

        const data = await response.json();
        // Atomic state update: set token, isHost, aiEnabled and status together
        setRoomState({
          status: 'connected',
          token: data.token,
          error: null,
          isHost: !!data.is_host,
          aiEnabled: data.ai_enabled !== false,
        });
      } catch (fetchErr) {
        clearTimeout(timeoutId);
        // Check if error is AbortError (timeout)
        if (fetchErr.name === 'AbortError') {
          throw new Error('Connection timeout - server took too long to respond. Please try again.');
        }
        throw fetchErr;
      }
    } catch (err) {
      const errorMessage = err?.message || String(err) || 'Failed to connect to room';
      setRoomState({
        status: 'error',
        token: null,
        error: errorMessage,
        isHost: false,
        aiEnabled: true,
      });
    }
  };

  const handleDisconnected = () => {
    // HIGH FIX: Make idempotent - SDK fires onDisconnected on: leave, room deleted,
    // connection drop, SDK retry fail. Prevent duplicate state updates.
    if (status === 'ended') return;

    setRoomState({
      status: 'ended',
      token: null,
      error: null,
      isHost: false,
      aiEnabled: true,
    });
  };

  const handleError = (err) => {
    const errorMessage = err?.message || String(err) || 'An error occurred during the call';
    setRoomState({
      status: 'error',
      token: null,
      error: errorMessage,
      isHost: false,
      aiEnabled: true,
    });
  };

  const handleReconnecting = () => {
    // LiveKitRoom auto-reconnects, show reconnecting state to user
    setRoomState(prev => ({ ...prev, status: 'reconnecting' }));
  };

  const handleReconnected = () => {
    // Return to connected state after successful reconnection
    setRoomState(prev => ({ ...prev, status: 'connected' }));
  };

  const handleRetry = () => {
    setRoomState({ status: 'idle', token: null, error: null, isHost: false, aiEnabled: true });
  };

  // Render based on status
  if (status === 'idle') {
    return <GuestJoinForm onJoin={handleJoin} />;
  }

  if (status === 'joining') {
    const message = 'Connecting to room...';
    return (
      <div className="min-h-screen flex items-center justify-center bg-gray-900">
        <div className="text-center">
          <svg
            className="animate-spin h-12 w-12 text-blue-500 mx-auto mb-4"
            xmlns="http://www.w3.org/2000/svg"
            fill="none"
            viewBox="0 0 24 24"
          >
            <circle
              className="opacity-25"
              cx="12"
              cy="12"
              r="10"
              stroke="currentColor"
              strokeWidth="4"
            />
            <path
              className="opacity-75"
              fill="currentColor"
              d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"
            />
          </svg>
          <p className="text-gray-300 text-lg">{message}</p>
        </div>
      </div>
    );
  }

  if (status === 'error') {
    return <ErrorDisplay message={error} onRetry={handleRetry} />;
  }

  if (status === 'ended') {
    return (
      <div className="min-h-screen flex items-center justify-center bg-gray-900 p-4">
        <div className="bg-gray-800 rounded-lg shadow-xl p-8 max-w-md w-full text-center">
          <div className="mb-4">
            <svg
              className="w-16 h-16 text-gray-500 mx-auto"
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M9 12l2 2 4-4m6 2a9 9 0 11-18 0 9 9 0 0118 0z"
              />
            </svg>
          </div>
          <h1 className="text-2xl font-bold text-white mb-4">Call Ended</h1>
          <p className="text-gray-300 mb-6">You have left the video room</p>
          <a
            href="/"
            className="block w-full bg-blue-600 hover:bg-blue-700 text-white font-medium py-3 px-6 rounded-lg transition-colors duration-200 text-center"
          >
            Back to Home
          </a>
        </div>
      </div>
    );
  }

  if ((status === 'connected' || status === 'reconnecting') && token) {
    return (
      <VideoRoom
        wsUrl={wsUrl}
        token={token}
        roomName={roomName}
        isHost={isHost}
        aiEnabled={aiEnabled}
        hostSecret={hostSecret}
        onDisconnected={handleDisconnected}
        onError={handleError}
        onReconnecting={handleReconnecting}
        onReconnected={handleReconnected}
      />
    );
  }

  // Fallback - should never reach here
  return null;
}
