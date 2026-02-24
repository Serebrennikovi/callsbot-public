import React from 'react';
import { Video } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { useLanguage } from '@/contexts/LanguageContext';

interface JoinPreviewProps {
  displayName: string;
  avatarUrl?: string | null;
  onJoin: () => void;
  joining: boolean;
}

export const JoinPreview: React.FC<JoinPreviewProps> = ({
  displayName,
  avatarUrl,
  onJoin,
  joining,
}) => {
  const { t } = useLanguage();

  const initials = displayName
    .split(' ')
    .map((n) => n[0])
    .join('')
    .toUpperCase()
    .slice(0, 2);

  return (
    <Card className="w-full">
      <CardHeader className="text-center">
        <div className="mx-auto mb-4 w-16 h-16 rounded-full bg-primary/10 flex items-center justify-center">
          <Video className="w-8 h-8 text-primary" />
        </div>
        <CardTitle>{t('call_ready_to_join')}</CardTitle>
      </CardHeader>
      <CardContent className="space-y-6">
        {/* User preview */}
        <div className="flex items-center justify-center gap-3">
          <Avatar className="h-12 w-12">
            <AvatarImage src={avatarUrl || undefined} alt={displayName} />
            <AvatarFallback>{initials}</AvatarFallback>
          </Avatar>
          <div className="text-lg font-medium">{displayName}</div>
        </div>

        {/* Join button */}
        <Button
          onClick={onJoin}
          className="w-full"
          disabled={joining}
        >
          {joining ? t('call_joining') : t('call_join')}
        </Button>
      </CardContent>
    </Card>
  );
};

export default JoinPreview;
