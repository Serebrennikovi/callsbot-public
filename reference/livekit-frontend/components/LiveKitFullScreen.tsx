import React, { useEffect, useState, useRef, useCallback } from 'react';
import { LiveKitRoom, RoomAudioRenderer, useConnectionState } from '@livekit/components-react';
import { CustomVideoLayout } from './CustomVideoLayout';
import { ConnectionState, DisconnectReason } from 'livekit-client';
import '@livekit/components-styles';
import '../styles/livekit.css';
import { X, Monitor, Tablet, Smartphone } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';
import { LiveKitControls } from './LiveKitControls';
import { ConnectionError, ConnectionErrorType } from './ConnectionError';
import { PermissionDenied } from './PermissionDenied';
import { useMediaPermissions } from '../hooks/useMediaPermissions';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils';

// View modes for the call window
type DeviceViewMode = 'mobile' | 'tablet' | 'desktop';

const DEVICE_SIZES: Record<DeviceViewMode, { width: number; height: number } | null> = {
  mobile: { width: 280, height: 600 },
  tablet: { width: 526, height: 380 },
  desktop: null, // fullscreen
};

const LIVEKIT_VIEW_MODE_KEY = 'livekit-device-view';

// Detect if on mobile device (hide view switcher on mobile)
const isMobileDevice = typeof window !== 'undefined' && window.innerWidth < 768;

interface LiveKitFullScreenProps {
  token: string;
  serverUrl: string;
  onClose: () => void;
  /** Call title for the header (e.g., host name or topic) */
  callTitle?: string;
  /** Whether current user is the host (can control AI) */
  isHost?: boolean;
  /** Conversation ID for AI tools (e.g., get_chat_history) */
  conversationId?: string;
}

type ViewState = 'checking_permissions' | 'permission_denied' | 'connecting' | 'connected' | 'reconnecting' | 'error';

// Helper component to track connection state changes inside LiveKitRoom context
const ConnectionStateHandler: React.FC<{ onStateChange: (state: ConnectionState) => void }> = ({ onStateChange }) => {
  const connectionState = useConnectionState();
  const prevState = useRef(connectionState);
  
  useEffect(() => {
    if (prevState.current !== connectionState) {
      onStateChange(connectionState);
      prevState.current = connectionState;
    }
  }, [connectionState, onStateChange]);
  
  return null;
};

export const LiveKitFullScreen: React.FC<LiveKitFullScreenProps> = ({
  token,
  serverUrl,
  onClose,
  callTitle,
  isHost = false,
  conversationId,
}) => {
  const { t } = useLanguage();
  const [viewState, setViewState] = useState<ViewState>('checking_permissions');
  const [errorType, setErrorType] = useState<ConnectionErrorType>('connection_failed');
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const hasConnectedOnce = useRef(false);
  const { camera, microphone, requestPermissions, loading: permissionsLoading } = useMediaPermissions();

  // View mode state with localStorage persistence
  const [viewMode, setViewMode] = useState<DeviceViewMode>(() => {
    if (typeof window === 'undefined') return 'desktop';
    const saved = localStorage.getItem(LIVEKIT_VIEW_MODE_KEY);
    if (saved && ['mobile', 'tablet', 'desktop'].includes(saved)) {
      return saved as DeviceViewMode;
    }
    return 'desktop';
  });

  // Save view mode to localStorage when changed
  useEffect(() => {
    localStorage.setItem(LIVEKIT_VIEW_MODE_KEY, viewMode);
  }, [viewMode]);

  // Check permissions on mount
  useEffect(() => {
    const checkAndRequestPermissions = async () => {
      prodLogWarn('LiveKit', 'Checking media permissions', {
        operation: 'check_permissions',
        camera,
        microphone,
      });

      // If permissions are already granted or unknown (can't check), proceed
      if (camera === 'granted' || microphone === 'granted' || camera === 'unknown') {
        setViewState('connecting');
        return;
      }

      // If denied, show permission denied screen
      if (camera === 'denied' || microphone === 'denied') {
        setViewState('permission_denied');
        return;
      }

      // If prompt, try to request permissions
      if (camera === 'prompt' || microphone === 'prompt') {
        const granted = await requestPermissions();
        if (granted) {
          setViewState('connecting');
        } else {
          setViewState('permission_denied');
        }
      }
    };

    if (!permissionsLoading) {
      checkAndRequestPermissions();
    }
  }, [camera, microphone, permissionsLoading, requestPermissions]);

  useEffect(() => {
    prodLogWarn('LiveKit', 'FullScreen mounted', {
      operation: 'mount',
      serverUrl,
      tokenLength: token?.length || 0,
      tokenPrefix: token?.substring(0, 30) || 'empty',
    });

    return () => {
      prodLogWarn('LiveKit', 'FullScreen unmounted', {
        operation: 'unmount',
        viewState,
        hasConnectedOnce: hasConnectedOnce.current,
      });
    };
  }, []);

  const handleError = useCallback((error: Error) => {
    prodLogError('LiveKit', 'Connection error', {
      error: error.message,
      errorName: error.name,
      serverUrl,
      viewState,
    });

    // Check if it's a permission error
    if (error.message.toLowerCase().includes('permission') ||
        error.message.toLowerCase().includes('notallowed')) {
      setViewState('permission_denied');
      return;
    }

    setErrorType('connection_failed');
    setErrorMessage(error.message);
    setViewState('error');
  }, [serverUrl, viewState]);

  const handleDisconnected = useCallback((reason?: DisconnectReason) => {
    prodLogWarn('LiveKit', 'Disconnected from room', {
      operation: 'disconnect',
      reason: reason?.toString(),
      serverUrl,
      hasConnectedOnce: hasConnectedOnce.current,
    });

    // If user initiated disconnect, just close
    if (reason === DisconnectReason.CLIENT_INITIATED) {
      onClose();
      return;
    }

    // If room was deleted (host ended the meeting)
    if (reason === DisconnectReason.ROOM_DELETED) {
      // Only show "meeting ended" if we were actually connected
      // Otherwise it's likely a "room not found" situation
      if (hasConnectedOnce.current) {
        setErrorType('room_ended');
        setErrorMessage(null);
        setViewState('error');
      } else {
        setErrorType('connection_failed');
        setErrorMessage(null);
        setViewState('error');
      }
      return;
    }

    // If was connected and got disconnected unexpectedly
    if (hasConnectedOnce.current) {
      setErrorType('disconnected');
      setErrorMessage(null);
      setViewState('error');
    } else {
      // Initial connection failure
      setErrorType('connection_failed');
      setErrorMessage('Failed to connect to the room');
      setViewState('error');
    }
  }, [serverUrl, onClose]);

  const handleConnected = useCallback(() => {
    prodLogWarn('LiveKit', 'Connected to room successfully', {
      operation: 'connected',
      serverUrl,
    });
    hasConnectedOnce.current = true;
    setViewState('connected');
  }, [serverUrl]);

  const handleConnectionStateChange = useCallback((state: ConnectionState) => {
    prodLogWarn('LiveKit', 'Connection state changed', {
      operation: 'state_change',
      state,
    });

    if (state === ConnectionState.Reconnecting) {
      setViewState('reconnecting');
    } else if (state === ConnectionState.Connected) {
      setViewState('connected');
    }
  }, []);

  const handleRetryPermissions = async () => {
    const granted = await requestPermissions();
    if (granted) {
      setViewState('connecting');
    }
  };

  const handleRetryConnection = () => {
    setViewState('connecting');
    setErrorMessage(null);
  };

  const handleLeave = () => {
    onClose();
  };

  // Checking permissions state
  if (viewState === 'checking_permissions') {
    return (
      <div className="livekit-loading">
        <div className="livekit-loading-spinner" />
      </div>
    );
  }

  // Permission denied state
  if (viewState === 'permission_denied') {
    return (
      <PermissionDenied
        type="both"
        onClose={onClose}
        onRetry={handleRetryPermissions}
      />
    );
  }

  // Error state (not connection error inside room)
  if (viewState === 'error') {
    return (
      <ConnectionError
        type={errorType}
        message={errorMessage || undefined}
        onClose={onClose}
        onRetry={errorType === 'room_ended' ? undefined : handleRetryConnection}
      />
    );
  }

  // Reconnecting overlay
  const showReconnecting = viewState === 'reconnecting';

  // Get current size based on view mode
  const currentSize = DEVICE_SIZES[viewMode];
  const isFullscreen = viewMode === 'desktop' || isMobileDevice;

  // Header component with call title
  const renderHeader = () => {
    if (!callTitle) return null;

    return (
      <div className="absolute top-4 left-4 z-[100001] max-w-[60%]">
        <div className="bg-black/70 backdrop-blur-sm rounded-lg px-3 py-2">
          <h2 className="text-white text-sm font-medium truncate">
            {t('livekit_call_title').replace('{name}', callTitle)}
          </h2>
        </div>
      </div>
    );
  };

  // View mode switcher component
  const renderViewModeSwitcher = () => {
    // Hide switcher on mobile devices
    if (isMobileDevice) return null;

    return (
      <div
        className="absolute top-4 left-1/2 -translate-x-1/2 z-[100001] flex items-center gap-1 bg-black/70 backdrop-blur-sm rounded-full px-2 py-1.5"
        title={t('livekit_view_mode_tooltip')}
      >
        <button
          onClick={() => setViewMode('desktop')}
          className={cn(
            "p-1.5 rounded-full transition-colors",
            viewMode === 'desktop'
              ? "bg-white text-black"
              : "hover:bg-white/20 text-white/70 hover:text-white"
          )}
          aria-label={t('livekit_view_desktop')}
          title={t('livekit_view_desktop')}
        >
          <Monitor className="w-4 h-4" />
        </button>
        <button
          onClick={() => setViewMode('tablet')}
          className={cn(
            "p-1.5 rounded-full transition-colors",
            viewMode === 'tablet'
              ? "bg-white text-black"
              : "hover:bg-white/20 text-white/70 hover:text-white"
          )}
          aria-label={t('livekit_view_tablet')}
          title={t('livekit_view_tablet')}
        >
          <Tablet className="w-4 h-4" />
        </button>
        <button
          onClick={() => setViewMode('mobile')}
          className={cn(
            "p-1.5 rounded-full transition-colors",
            viewMode === 'mobile'
              ? "bg-white text-black"
              : "hover:bg-white/20 text-white/70 hover:text-white"
          )}
          aria-label={t('livekit_view_mobile')}
          title={t('livekit_view_mobile')}
        >
          <Smartphone className="w-4 h-4" />
        </button>
      </div>
    );
  };

  // Container styles based on view mode
  const containerStyle: React.CSSProperties = isFullscreen
    ? {
        position: 'fixed',
        top: 0,
        left: 0,
        right: 0,
        bottom: 0,
        width: '100vw',
        height: '100vh',
        zIndex: 100000,
        backgroundColor: '#000',
      }
    : {
        position: 'fixed',
        top: '50%',
        left: '50%',
        transform: 'translate(-50%, -50%)',
        width: currentSize!.width,
        height: currentSize!.height,
        zIndex: 100000,
        backgroundColor: '#000',
        borderRadius: '12px',
        overflow: 'hidden',
        boxShadow: '0 25px 50px -12px rgba(0, 0, 0, 0.5)',
      };

  return (
    <>
      {/* Backdrop for non-fullscreen modes */}
      {!isFullscreen && (
        <div
          className="fixed inset-0 bg-black/60 z-[99999]"
          onClick={onClose}
        />
      )}

      <div
        className="livekit-room-container"
        style={containerStyle}
      >
        {/* Header with call title */}
        {renderHeader()}

        {/* View mode switcher */}
        {renderViewModeSwitcher()}

        {/* Close button */}
        <div className="absolute top-4 right-4 z-[100001]">
          <Button
            variant="ghost"
            size="icon"
            onClick={onClose}
            className="bg-black/50 hover:bg-black/70 text-white rounded-full"
          >
            <X className="h-5 w-5" />
          </Button>
        </div>

        {/* Reconnecting overlay */}
        {showReconnecting && (
          <ConnectionError
            type="reconnecting"
            onClose={onClose}
          />
        )}

        {/* LiveKit Room */}
        <LiveKitRoom
          token={token}
          serverUrl={serverUrl}
          connect={viewState === 'connecting' || viewState === 'connected' || viewState === 'reconnecting'}
          video={true}
          audio={true}
          onError={handleError}
          onDisconnected={handleDisconnected}
          onConnected={handleConnected}
          data-lk-theme="default"
          style={{ height: '100%' }}
        >
          <ConnectionStateHandler onStateChange={handleConnectionStateChange} />
          <div className="lk-video-conference" style={{ height: '100%' }}>
            <CustomVideoLayout />
          </div>
          <RoomAudioRenderer />
          <LiveKitControls onLeave={handleLeave} isHost={isHost} conversationId={conversationId} />
        </LiveKitRoom>
      </div>
    </>
  );
};

export default LiveKitFullScreen;
