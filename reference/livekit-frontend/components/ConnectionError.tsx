import React from 'react';
import { AlertCircle, WifiOff, RefreshCw, X, PhoneOff } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { useLanguage } from '@/contexts/LanguageContext';

export type ConnectionErrorType = 'connection_failed' | 'disconnected' | 'reconnecting' | 'room_ended';

interface ConnectionErrorProps {
  type: ConnectionErrorType;
  message?: string;
  onClose: () => void;
  onRetry?: () => void;
}

export const ConnectionError: React.FC<ConnectionErrorProps> = ({
  type,
  message,
  onClose,
  onRetry,
}) => {
  const { t } = useLanguage();

  const getIcon = () => {
    switch (type) {
      case 'reconnecting':
        return <RefreshCw className="h-12 w-12 text-blue-500 animate-spin" />;
      case 'disconnected':
        return <WifiOff className="h-12 w-12 text-amber-500" />;
      case 'room_ended':
        return <PhoneOff className="h-12 w-12 text-gray-400" />;
      default:
        return <AlertCircle className="h-12 w-12 text-red-500" />;
    }
  };

  const getTitle = () => {
    switch (type) {
      case 'reconnecting':
        return t('livekit_reconnecting');
      case 'disconnected':
        return t('livekit_disconnected');
      case 'room_ended':
        return t('livekit_room_ended_title');
      default:
        return t('livekit_connection_failed');
    }
  };

  const getMessage = () => {
    if (message) return message;
    switch (type) {
      case 'reconnecting':
        return t('livekit_reconnecting_message');
      case 'disconnected':
        return t('livekit_disconnected_message');
      case 'room_ended':
        return t('livekit_room_ended_message');
      default:
        return t('livekit_connection_failed_message');
    }
  };

  const getBorderColor = () => {
    switch (type) {
      case 'reconnecting':
        return 'border-blue-500/50';
      case 'disconnected':
        return 'border-amber-500/50';
      case 'room_ended':
        return 'border-gray-500/50';
      default:
        return 'border-red-500/50';
    }
  };

  // Reconnecting state - just show spinner, no close button
  if (type === 'reconnecting') {
    return (
      <div className="fixed inset-0 z-[55] bg-black/80 flex items-center justify-center p-4">
        <div className={`bg-gray-900 border ${getBorderColor()} rounded-lg p-6 max-w-md w-full text-center`}>
          <div className="mx-auto mb-4">{getIcon()}</div>
          <h3 className="text-lg font-semibold text-white mb-2">{getTitle()}</h3>
          <p className="text-gray-400 text-sm">{getMessage()}</p>
        </div>
      </div>
    );
  }

  return (
    <div className="fixed inset-0 z-50 bg-black flex items-center justify-center p-4">
      {/* Close button */}
      <div className="absolute top-4 right-4 z-[60]">
        <Button
          variant="ghost"
          size="icon"
          onClick={onClose}
          className="bg-black/50 hover:bg-black/70 text-white rounded-full"
        >
          <X className="h-5 w-5" />
        </Button>
      </div>

      <div className={`bg-gray-900 border ${getBorderColor()} rounded-lg p-6 max-w-md w-full text-center`}>
        <div className="mx-auto mb-4">{getIcon()}</div>
        <h3 className="text-lg font-semibold text-white mb-2">{getTitle()}</h3>
        <p className="text-gray-400 mb-6 text-sm">{getMessage()}</p>

        <div className="flex gap-3">
          <Button onClick={onClose} variant="outline" className="flex-1">
            {t('close')}
          </Button>
          {onRetry && (
            <Button onClick={onRetry} className="flex-1">
              {t('livekit_try_again')}
            </Button>
          )}
        </div>
      </div>
    </div>
  );
};

export default ConnectionError;
