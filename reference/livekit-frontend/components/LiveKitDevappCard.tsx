import React, { useState, useEffect, useRef, useCallback } from 'react';
import { createPortal } from 'react-dom';
import { Video, Copy, Check, User, Loader2, PhoneOff } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LiveKitDevappData } from '@/types/devapp';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { toast } from 'sonner';
import { useQueryClient } from '@tanstack/react-query';
import { prodLogWarn } from '@/utils/prodLogger';
import { getLiveKitToken, getLiveKitRoomStatus, endLiveKitRoom } from '../api/livekit';
import { LiveKitFullScreen } from './LiveKitFullScreen';
import { LiveKitCardSkeleton } from './LiveKitCardSkeleton';

interface LiveKitDevappCardProps {
  data: LiveKitDevappData;
  currentUserId: string;
  isOwnMessage: boolean;
  messageId: string;
  conversationId: string;
  onUpdate?: (data: LiveKitDevappData) => void;
}

export const LiveKitDevappCard: React.FC<LiveKitDevappCardProps> = ({
  data,
  currentUserId,
  isOwnMessage,
  messageId,
  conversationId,
  onUpdate,
}) => {
  const { t } = useLanguage();
  const { user } = useAuth();
  const queryClient = useQueryClient();
  const [localData, setLocalData] = useState(data);
  const [copied, setCopied] = useState(false);
  const [isJoining, setIsJoining] = useState(false);
  const [showFullScreen, setShowFullScreen] = useState(false);
  const [connectionData, setConnectionData] = useState<{
    token: string;
    serverUrl: string;
  } | null>(null);
  const [participantCount, setParticipantCount] = useState<number | null>(null);
  const [isEndingRoom, setIsEndingRoom] = useState(false);
  const fallbackRefetchTriggered = useRef(false);
  const pollingIntervalRef = useRef<NodeJS.Timeout | null>(null);

  const isHost = user?.id === localData.hostId;

  // DEBUG: Log isHost calculation
  useEffect(() => {
    prodLogWarn('LiveKit', 'isHost check', {
      operation: 'livekit_is_host_check',
      userId: user?.id || '(no user)',
      hostId: localData.hostId || '(no hostId)',
      isHost,
      roomName: localData.roomName || '(no room)',
      messageId,
    });
  }, [user?.id, localData.hostId, isHost, localData.roomName, messageId]);

  // Sync props to local state
  useEffect(() => {
    const dataChanged = data.roomName !== localData.roomName ||
                        data.isCreating !== localData.isCreating;
    if (dataChanged) {
      prodLogWarn('LiveKit', 'Card data updated from props', {
        operation: 'livekit_card_props_update',
        prevRoomName: localData.roomName || '(empty)',
        newRoomName: data.roomName || '(empty)',
        prevIsCreating: localData.isCreating,
        newIsCreating: data.isCreating,
        messageId,
      });
    }
    setLocalData(data);
  }, [data]);

  const isCreating = !!localData.isCreating;
  const hasRoomData = !!localData.roomName && !!localData.shareUrl;

  // Fallback refetch if stuck in "creating" state for too long
  useEffect(() => {
    const isStuckCreating = localData.isCreating || (!localData.roomName && !localData.shareUrl);

    if (!isStuckCreating || fallbackRefetchTriggered.current) {
      return;
    }

    const timeout = setTimeout(() => {
      if (fallbackRefetchTriggered.current) return;

      prodLogWarn('LiveKit', 'Triggering fallback refetch for stuck card', {
        operation: 'livekit_card_fallback_refetch',
        messageId,
        conversationId,
        isCreating: localData.isCreating,
        hasRoomName: !!localData.roomName,
      });

      fallbackRefetchTriggered.current = true;
      queryClient.invalidateQueries({ queryKey: ['messages', conversationId] });
    }, 5000);

    return () => clearTimeout(timeout);
  }, [localData.isCreating, localData.roomName, localData.shareUrl, messageId, conversationId, queryClient]);

  // Poll for room status (every 20 seconds)
  useEffect(() => {
    const isEnded = localData.status === 'ended';
    const hasRoom = !!localData.roomName && !localData.isCreating;

    // Don't poll if no room, still creating, or already ended
    if (!hasRoom || isEnded) {
      if (pollingIntervalRef.current) {
        clearInterval(pollingIntervalRef.current);
        pollingIntervalRef.current = null;
      }
      return;
    }

    const fetchStatus = async () => {
      try {
        const response = await getLiveKitRoomStatus(localData.roomName);
        setParticipantCount(response.participantCount);

        // Update local status if changed
        if (response.status === 'ended' && localData.status !== 'ended') {
          setLocalData(prev => ({ ...prev, status: 'ended' }));
          onUpdate?.({ ...localData, status: 'ended' });
        }
      } catch (error) {
        // Silently handle errors - don't spam console
      }
    };

    // Initial fetch
    fetchStatus();

    // Set up polling interval
    pollingIntervalRef.current = setInterval(fetchStatus, 20000);

    return () => {
      if (pollingIntervalRef.current) {
        clearInterval(pollingIntervalRef.current);
        pollingIntervalRef.current = null;
      }
    };
  }, [localData.roomName, localData.isCreating, localData.status, onUpdate]);

  // Show skeleton while creating
  if (isCreating || !hasRoomData) {
    prodLogWarn('LiveKit', 'Skeleton shown', {
      operation: 'livekit_card_skeleton',
      isCreating,
      hasRoomData,
      roomName: localData.roomName || '(empty)',
      hasShareUrl: !!localData.shareUrl,
      messageId,
    });
    return <LiveKitCardSkeleton />;
  }

  const isEnded = localData.status === 'ended';

  const handleCopyLink = async () => {
    try {
      await navigator.clipboard.writeText(localData.shareUrl);
      setCopied(true);
      toast.success(t('livekit_link_copied'));
      setTimeout(() => setCopied(false), 2000);
    } catch (error) {
      console.error('Failed to copy:', error);
      toast.error(t('livekit_copy_failed'));
    }
  };

  const handleJoin = async () => {
    if (isEnded) return;

    if (!user) {
      toast.error(t('auth_required'));
      return;
    }

    setIsJoining(true);

    try {
      const response = await getLiveKitToken(localData.roomName);
      setConnectionData({ token: response.token, serverUrl: response.serverUrl });
      setShowFullScreen(true);
    } catch (error: any) {
      console.error('Join error:', error);
      if (error?.status === 404 || error?.message?.includes('not found')) {
        toast.error(t('livekit_room_not_found'));
      } else {
        toast.error(t('livekit_join_error'));
      }
    } finally {
      setIsJoining(false);
    }
  };

  const handleClose = () => {
    setShowFullScreen(false);
    setConnectionData(null);
  };

  const handleEndRoom = async () => {
    if (!isHost) {
      toast.error(t('livekit_only_host_can_end'));
      return;
    }

    setIsEndingRoom(true);
    try {
      await endLiveKitRoom(localData.roomName);
      const updated = { ...localData, status: 'ended' as const };
      setLocalData(updated);
      onUpdate?.(updated);
      toast.success(t('livekit_room_ended'));
    } catch (error) {
      console.error('End room error:', error);
      toast.error(t('livekit_end_room_failed'));
    } finally {
      setIsEndingRoom(false);
    }
  };

  // Render fullscreen in portal to ensure it's above everything
  const fullscreenPortal = showFullScreen && connectionData
    ? createPortal(
        <LiveKitFullScreen
          token={connectionData.token}
          serverUrl={connectionData.serverUrl}
          onClose={handleClose}
          callTitle={localData.hostName}
          isHost={isHost}
          conversationId={conversationId}
        />,
        document.body
      )
    : null;

  const getStatusBadge = () => {
    switch (localData.status) {
      case 'active':
        return (
          <span className="flex items-center gap-1 text-xs px-2 py-0.5 rounded-full bg-green-500/20 text-green-400">
            <span className="w-1.5 h-1.5 rounded-full bg-green-400 animate-pulse" />
            {t('livekit_status_active')}
          </span>
        );
      case 'ended':
        return (
          <span className="text-xs px-2 py-0.5 rounded-full bg-gray-500/20 text-gray-400">
            {t('livekit_status_ended')}
          </span>
        );
      default:
        return (
          <span className="text-xs px-2 py-0.5 rounded-full bg-blue-500/20 text-blue-400">
            {t('livekit_status_waiting')}
          </span>
        );
    }
  };

  return (
    <>
      {/* Fullscreen portal - renders at document.body level */}
      {fullscreenPortal}

      <div className="space-y-3">
        {/* Topic */}
        <div className="flex items-start justify-between gap-2">
          <div className="flex-1 min-w-0">
            <h4 className="font-medium text-foreground truncate">
              {t('livekit_call_title').replace('{name}', localData.hostName)}
            </h4>
            <div className="flex items-center gap-2 mt-1 text-sm text-muted-foreground">
              <User className="w-3.5 h-3.5" />
              <span>{localData.topic || t('livekit_call')}</span>
              {participantCount !== null && participantCount > 0 && (
                <span className="text-xs px-1.5 py-0.5 rounded bg-muted">
                  {participantCount} {t('livekit_participants')}
                </span>
              )}
            </div>
          </div>
          {getStatusBadge()}
        </div>

        {/* Actions */}
        <div className="flex gap-2">
          <Button
            variant="outline"
            size="sm"
            onClick={handleCopyLink}
            className="flex-1"
            disabled={isEnded}
          >
            {copied ? (
              <>
                <Check className="w-4 h-4 mr-2 text-green-500" />
                {t('livekit_link_copied')}
              </>
            ) : (
              <>
                <Copy className="w-4 h-4 mr-2" />
                {t('livekit_copy_link')}
              </>
            )}
          </Button>

          {!isEnded && (
            <Button
              size="sm"
              onClick={handleJoin}
              disabled={isJoining}
              className="flex-1 bg-blue-600 hover:bg-blue-700"
            >
              {isJoining ? (
                <>
                  <Loader2 className="w-4 h-4 mr-2 animate-spin" />
                  {t('livekit_joining')}
                </>
              ) : (
                <>
                  <Video className="w-4 h-4 mr-2" />
                  {t('livekit_join')}
                </>
              )}
            </Button>
          )}

          {!isEnded && isHost && (
            <Button
              size="sm"
              variant="destructive"
              onClick={handleEndRoom}
              disabled={isEndingRoom}
            >
              {isEndingRoom ? (
                <Loader2 className="w-4 h-4 animate-spin" />
              ) : (
                <>
                  <PhoneOff className="w-4 h-4 mr-2" />
                  {t('livekit_end_meeting')}
                </>
              )}
            </Button>
          )}
        </div>
      </div>
    </>
  );
};

export default LiveKitDevappCard;
