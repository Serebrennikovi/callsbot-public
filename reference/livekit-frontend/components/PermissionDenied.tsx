import React from 'react';
import { Camera, Mic, Settings, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { useLanguage } from '@/contexts/LanguageContext';

interface PermissionDeniedProps {
  type: 'camera' | 'microphone' | 'both';
  onClose: () => void;
  onRetry?: () => void;
}

export const PermissionDenied: React.FC<PermissionDeniedProps> = ({
  type,
  onClose,
  onRetry,
}) => {
  const { t } = useLanguage();

  const getIcon = () => {
    switch (type) {
      case 'camera':
        return <Camera className="h-12 w-12 text-amber-500" />;
      case 'microphone':
        return <Mic className="h-12 w-12 text-amber-500" />;
      default:
        return (
          <div className="flex gap-2">
            <Camera className="h-10 w-10 text-amber-500" />
            <Mic className="h-10 w-10 text-amber-500" />
          </div>
        );
    }
  };

  const getTitle = () => {
    switch (type) {
      case 'camera':
        return t('livekit_permission_camera_denied');
      case 'microphone':
        return t('livekit_permission_mic_denied');
      default:
        return t('livekit_permission_both_denied');
    }
  };

  const openSettings = () => {
    // Chrome: chrome://settings/content/camera
    // Firefox: about:preferences#privacy
    // Safari: System Preferences > Security & Privacy > Privacy > Camera
    // For web, we can only guide users - can't open settings directly
    window.open('about:blank', '_blank');
  };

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

      <div className="bg-gray-900 border border-amber-500/30 rounded-lg p-6 max-w-md w-full text-center">
        <div className="mx-auto mb-4 flex justify-center">{getIcon()}</div>
        <h3 className="text-lg font-semibold text-white mb-2">{getTitle()}</h3>
        <p className="text-gray-400 mb-4 text-sm">
          {t('livekit_permission_instructions')}
        </p>

        <div className="bg-gray-800/50 rounded-lg p-4 mb-6 text-left">
          <h4 className="text-sm font-medium text-gray-300 mb-2">
            {t('livekit_permission_how_to_enable')}
          </h4>
          <ol className="text-xs text-gray-400 space-y-1.5 list-decimal list-inside">
            <li>{t('livekit_permission_step_1')}</li>
            <li>{t('livekit_permission_step_2')}</li>
            <li>{t('livekit_permission_step_3')}</li>
          </ol>
        </div>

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

export default PermissionDenied;
