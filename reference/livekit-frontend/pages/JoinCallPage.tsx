import React, { useState } from 'react';
import { useParams, useNavigate } from 'react-router-dom';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { getLiveKitToken, joinLiveKitAsGuest } from '../api/livekit';
import { LiveKitFullScreen } from '../components/LiveKitFullScreen';
import { GuestJoinForm } from '../components/GuestJoinForm';
import { JoinPreview } from '../components/JoinPreview';
import { prodLogWarn, prodLogError } from '@/utils/prodLogger';

interface LiveKitSession {
  token: string;
  serverUrl: string;
}

export const JoinCallPage: React.FC = () => {
  const { roomName } = useParams<{ roomName: string }>();
  const navigate = useNavigate();
  const { user, profile, loading: authLoading } = useAuth();
  const { t } = useLanguage();

  // Diagnostic log - page render
  React.useEffect(() => {
    prodLogWarn('JoinCallPage', 'Page rendered', {
      roomName,
      hasUser: !!user,
      authLoading,
      url: window.location.href
    });
  }, [roomName, user, authLoading]);

  const [session, setSession] = useState<LiveKitSession | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [joining, setJoining] = useState(false);

  // Handle auth user joining
  const handleAuthJoin = async () => {
    if (!roomName) return;

    setJoining(true);
    setError(null);

    try {
      prodLogWarn('JoinCallPage', 'Auth user joining room', { roomName, userId: user?.id });
      const { token, serverUrl } = await getLiveKitToken(roomName);
      setSession({ token, serverUrl });
    } catch (err) {
      const error = err as Error & { status?: number };
      prodLogError('JoinCallPage', 'Failed to join room', { roomName, error: error.message });

      if (error.status === 404) {
        setError(t('call_room_not_found'));
      } else {
        setError(t('call_join_error'));
      }
    } finally {
      setJoining(false);
    }
  };

  // Handle guest joining
  const handleGuestJoin = async (guestName: string) => {
    if (!roomName) return;

    setJoining(true);
    setError(null);

    try {
      prodLogWarn('JoinCallPage', 'Guest joining room', { roomName, guestName });
      const { token, serverUrl } = await joinLiveKitAsGuest(roomName, guestName);
      setSession({ token, serverUrl });
    } catch (err) {
      const error = err as Error & { status?: number };
      prodLogError('JoinCallPage', 'Guest failed to join room', { roomName, error: error.message });

      if (error.status === 404) {
        setError(t('call_room_not_found'));
      } else if (error.status === 429) {
        setError(t('call_too_many_requests'));
      } else {
        setError(t('call_join_error'));
      }
    } finally {
      setJoining(false);
    }
  };

  // Handle closing the call
  const handleClose = () => {
    setSession(null);
    if (!user) {
      window.location.href = 'https://bizdevim.com';
      return;
    }
    navigate('/');
  };

  // Show loading while checking auth
  if (authLoading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-background">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-primary" />
      </div>
    );
  }

  // If in call, show LiveKit
  if (session) {
    return (
      <LiveKitFullScreen
        token={session.token}
        serverUrl={session.serverUrl}
        onClose={handleClose}
      />
    );
  }

  // Show join UI
  return (
    <div className="min-h-screen flex items-center justify-center bg-background p-4">
      <div className="w-full max-w-md">
        {error ? (
          // Error state
          <div className="text-center space-y-4">
            <div className="text-red-500 text-lg font-medium">{error}</div>
            <button
              onClick={() => user ? navigate('/') : (window.location.href = 'https://bizdevim.com')}
              className="text-primary hover:underline"
            >
              {t('back_to_home')}
            </button>
          </div>
        ) : user ? (
          // Auth user - show preview with name/avatar
          <JoinPreview
            displayName={profile?.name || user.email?.split('@')[0] || 'User'}
            avatarUrl={profile?.avatar}
            onJoin={handleAuthJoin}
            joining={joining}
          />
        ) : (
          // Guest - show name input form
          <GuestJoinForm
            onJoin={handleGuestJoin}
            joining={joining}
          />
        )}
      </div>
    </div>
  );
};

export default JoinCallPage;
