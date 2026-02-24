import React from 'react';
import {
  useLocalParticipant,
  useTrackToggle,
  useDisconnectButton,
  useRoomContext,
  useTracks,
} from '@livekit/components-react';
import { Track } from 'livekit-client';
import { Mic, MicOff, Video, VideoOff, PhoneOff, Loader2, MonitorUp, MonitorOff, AudioLines, Check } from 'lucide-react';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils';
import { useLiveKitAgentAI } from '../hooks/useLiveKitAgentAI';
import type { AgentAIState } from '../hooks/useLiveKitAgentAI';
import { toast } from 'sonner';
import { prodLogError, prodLogWarn } from '@/utils/prodLogger';

interface LiveKitControlsProps {
  onLeave?: () => void;
  /** Whether current user is the host (can control AI) */
  isHost?: boolean;
  /** Conversation ID for AI tools (e.g., get_chat_history) */
  conversationId?: string;
}

// AI state to icon/color mapping (same style as other control buttons)
const AI_STATE_CONFIG: Record<AgentAIState, { color: string; spinning?: boolean }> = {
  disconnected: { color: 'bg-gray-800/80 hover:bg-gray-700/80' },
  dispatching: { color: 'bg-gray-800/80 hover:bg-gray-700/80', spinning: true },
  connected: { color: 'bg-green-500 hover:bg-green-600 shadow-[0_0_12px_rgba(34,197,94,0.6)]' },
  speaking: { color: 'bg-purple-500 hover:bg-purple-600 shadow-[0_0_12px_rgba(168,85,247,0.6)]' },
};

export const LiveKitControls: React.FC<LiveKitControlsProps> = ({ onLeave, isHost = false, conversationId }) => {
  const { t } = useLanguage();
  const { localParticipant } = useLocalParticipant();
  const room = useRoomContext();

  // Track if we've shown the "AI connected" toast to avoid showing it on every speaking→connected transition
  const hasShownConnectedToast = React.useRef(false);

  // DEBUG: Log isHost value on mount and changes
  React.useEffect(() => {
    prodLogWarn('LiveKitControls', 'isHost value', {
      operation: 'controls_is_host',
      isHost,
      conversationId: conversationId || '(none)',
      hasConversationId: !!conversationId,
      roomName: room?.name,
    });
  }, [isHost, conversationId, room?.name]);

  // NEW: Use server-side agent dispatch instead of browser WebRTC
  const {
    state: aiState,
    dispatch: dispatchAI,
    disconnect: disconnectAI,
    error: aiError,
    isAgentConnected,
  } = useLiveKitAgentAI({
    room,
    conversationId,
    onStateChange: (newState) => {
      // Reset toast flag when agent disconnects
      if (newState === 'disconnected') {
        hasShownConnectedToast.current = false;
      }
      // Only show toast ONCE when agent first connects (not on speaking→connected transitions)
      if (newState === 'connected' && !hasShownConnectedToast.current) {
        hasShownConnectedToast.current = true;
        toast.success(t('livekit_ai_connected'), {
          description: t('livekit_ai_connected_desc'),
          duration: 2000
        });
      }
    },
    onError: (error) => {
      toast.error(t('livekit_ai_error'), { description: error.message, duration: 3000 });
      prodLogError('LiveKitControls', 'AI dispatch error', {
        error: error.message,
        error_type: 'ai_dispatch',
      });
    },
  });

  const { buttonProps: micButtonProps, enabled: micEnabled } = useTrackToggle({
    source: Track.Source.Microphone,
  });

  const { buttonProps: camButtonProps, enabled: camEnabled } = useTrackToggle({
    source: Track.Source.Camera,
  });

  const { buttonProps: screenShareButtonProps, enabled: screenShareEnabled, toggle: toggleScreenShare } = useTrackToggle({
    source: Track.Source.ScreenShare,
  });

  // Explicit screen share click handler with logging
  const handleScreenShareClick = React.useCallback(async (e: React.MouseEvent<HTMLButtonElement>) => {
    prodLogWarn('LiveKitControls', 'Screen share button clicked', {
      operation: 'screen_share_click',
      currentEnabled: screenShareEnabled,
      roomName: room?.name,
    });

    try {
      await toggleScreenShare();
      prodLogWarn('LiveKitControls', 'Screen share toggle completed', {
        operation: 'screen_share_toggle_done',
        newEnabled: !screenShareEnabled,
      });
    } catch (error) {
      prodLogError('LiveKitControls', 'Screen share toggle failed', {
        operation: 'screen_share_toggle_error',
        error: error instanceof Error ? error.message : String(error),
      });
      toast.error(t('livekit_screen_share_error') || 'Screen share failed');
    }
  }, [screenShareEnabled, toggleScreenShare, room?.name, t]);

  // Track all screen share tracks in the room
  const screenShareTracks = useTracks([
    { source: Track.Source.ScreenShare, withPlaceholder: false },
  ], { onlySubscribed: false });

  // Log screen share state changes for debugging
  React.useEffect(() => {
    prodLogWarn('LiveKitControls', 'Screen share state', {
      operation: 'screen_share_state',
      enabled: screenShareEnabled,
      roomName: room?.name,
      localParticipantSid: localParticipant?.sid,
      screenShareTracksCount: screenShareTracks.length,
      screenShareTracksSources: screenShareTracks.map(t => ({
        participantSid: t.participant?.sid,
        participantIdentity: t.participant?.identity,
        trackSid: t.publication?.trackSid,
        isSubscribed: t.publication?.isSubscribed,
        isEnabled: t.publication?.isEnabled,
      })),
    });
  }, [screenShareEnabled, room?.name, localParticipant?.sid, screenShareTracks]);

  const { buttonProps: disconnectProps } = useDisconnectButton({
    stopTracks: true,
  });

  const handleLeave = (e: React.MouseEvent<HTMLButtonElement>) => {
    disconnectProps.onClick?.(e);
    onLeave?.();
  };

  const handleAIToggle = async () => {
    if (aiState === 'disconnected') {
      await dispatchAI();
    } else if (aiState === 'dispatching') {
      // Cancel dispatch - just reset state (agent may or may not have joined yet)
      prodLogWarn('LiveKitControls', 'Canceling dispatch', { aiState });
      // If agent did join, disconnect it
      disconnectAI();
    } else {
      // connected or speaking - disconnect
      disconnectAI();
    }
  };

  const aiConfig = AI_STATE_CONFIG[aiState];

  const baseButtonClass =
    'flex items-center justify-center rounded-full transition-all duration-200 min-w-[44px] min-h-[44px] w-12 h-12 md:w-14 md:h-14 focus:outline-none focus:ring-2 focus:ring-white/30';

  return (
    <div className="livekit-controls fixed bottom-0 left-0 right-0 z-[100001] pb-safe">
      <div className="flex items-center justify-center gap-4 p-4 bg-gradient-to-t from-black/90 to-black/50 backdrop-blur-sm">
        {/* AI button - only visible to host */}
        {isHost && (
          <button
            onClick={handleAIToggle}
            className={cn(
              baseButtonClass,
              aiConfig.color,
              'relative'
            )}
            aria-label={aiState === 'disconnected' ? t('livekit_add_ai') : t('livekit_remove_ai')}
            title={`AI: ${aiState}${aiError ? ` (Error: ${aiError.message})` : ''}`}
          >
            {aiConfig.spinning ? (
              <Loader2 className="w-6 h-6 md:w-7 md:h-7 animate-spin text-white" />
            ) : (
              <img
                src="/lovable-uploads/chatgpt-icon.png"
                alt="GPT"
                className="h-9 w-9 md:h-10 md:w-10 rounded-full object-cover"
              />
            )}
            {/* Status badge */}
            {aiState === 'connected' && (
              <span className="absolute -top-0.5 -right-0.5 w-4 h-4 bg-green-500 rounded-full flex items-center justify-center">
                <Check className="w-2.5 h-2.5 text-white" />
              </span>
            )}
            {aiState === 'speaking' && (
              <span className="absolute -top-0.5 -right-0.5 w-4 h-4 bg-green-400 rounded-full flex items-center justify-center">
                <AudioLines className="w-2.5 h-2.5 text-white" />
              </span>
            )}
          </button>
        )}

        {/* AI status indicator - visible to all when AI is active */}
        {!isHost && isAgentConnected && (
          <div
            className={cn(
              baseButtonClass,
              aiState === 'speaking'
                ? 'bg-purple-500'
                : 'bg-green-500',
              'cursor-default relative'
            )}
            title={aiState === 'speaking' ? t('livekit_ai_speaking') : t('livekit_ai_listening')}
          >
            <img
              src="/lovable-uploads/chatgpt-icon.png"
              alt="GPT"
              className="h-9 w-9 md:h-10 md:w-10 rounded-full object-cover"
            />
            {aiState === 'speaking' && (
              <span className="absolute -top-0.5 -right-0.5 w-4 h-4 bg-green-400 rounded-full flex items-center justify-center">
                <AudioLines className="w-2.5 h-2.5 text-white" />
              </span>
            )}
            {aiState !== 'speaking' && (
              <span className="absolute -top-0.5 -right-0.5 w-4 h-4 bg-green-500 rounded-full flex items-center justify-center">
                <Check className="w-2.5 h-2.5 text-white" />
              </span>
            )}
          </div>
        )}

        {/* Mute button */}
        <button
          {...micButtonProps}
          className={cn(
            baseButtonClass,
            micEnabled
              ? 'bg-gray-800/80 hover:bg-gray-700/80 text-white'
              : 'bg-red-500 hover:bg-red-600 text-white'
          )}
          aria-label={micEnabled ? 'Mute microphone' : 'Unmute microphone'}
        >
          {micEnabled ? (
            <Mic className="w-5 h-5 md:w-6 md:h-6" />
          ) : (
            <MicOff className="w-5 h-5 md:w-6 md:h-6" />
          )}
        </button>

        {/* Camera button */}
        <button
          {...camButtonProps}
          className={cn(
            baseButtonClass,
            camEnabled
              ? 'bg-gray-800/80 hover:bg-gray-700/80 text-white'
              : 'bg-red-500 hover:bg-red-600 text-white'
          )}
          aria-label={camEnabled ? 'Turn off camera' : 'Turn on camera'}
        >
          {camEnabled ? (
            <Video className="w-5 h-5 md:w-6 md:h-6" />
          ) : (
            <VideoOff className="w-5 h-5 md:w-6 md:h-6" />
          )}
        </button>

        {/* Screen Share button */}
        <button
          onClick={handleScreenShareClick}
          disabled={screenShareButtonProps.disabled}
          className={cn(
            baseButtonClass,
            screenShareEnabled
              ? 'bg-green-500 hover:bg-green-600 text-white'
              : 'bg-gray-800/80 hover:bg-gray-700/80 text-white'
          )}
          aria-label={screenShareEnabled ? t('livekit_stop_screen_share') : t('livekit_screen_share')}
          title={screenShareEnabled ? t('livekit_stop_screen_share') : t('livekit_screen_share_tooltip')}
        >
          {screenShareEnabled ? (
            <MonitorOff className="w-5 h-5 md:w-6 md:h-6" />
          ) : (
            <MonitorUp className="w-5 h-5 md:w-6 md:h-6" />
          )}
        </button>

        {/* Leave button */}
        <button
          onClick={handleLeave}
          className={cn(
            baseButtonClass,
            'bg-red-600 hover:bg-red-700 text-white'
          )}
          aria-label={t('livekit_leave_call')}
        >
          <PhoneOff className="w-5 h-5 md:w-6 md:h-6" />
        </button>
      </div>
    </div>
  );
};

export default LiveKitControls;
