import React, { useState } from 'react';
import { Video } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { useLanguage } from '@/contexts/LanguageContext';

interface GuestJoinFormProps {
  onJoin: (guestName: string) => void;
  joining: boolean;
}

export const GuestJoinForm: React.FC<GuestJoinFormProps> = ({ onJoin, joining }) => {
  const { t } = useLanguage();
  const [name, setName] = useState('');

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const trimmedName = name.trim();
    if (trimmedName) {
      onJoin(trimmedName);
    }
  };

  const isValid = name.trim().length > 0;

  return (
    <Card className="w-full">
      <CardHeader className="text-center">
        <div className="mx-auto mb-4 w-16 h-16 rounded-full bg-primary/10 flex items-center justify-center">
          <Video className="w-8 h-8 text-primary" />
        </div>
        <CardTitle>{t('call_join_as_guest')}</CardTitle>
      </CardHeader>
      <CardContent>
        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <Input
              type="text"
              placeholder={t('call_enter_your_name')}
              value={name}
              onChange={(e) => setName(e.target.value)}
              maxLength={30}
              disabled={joining}
              autoFocus
            />
          </div>
          <Button
            type="submit"
            className="w-full"
            disabled={!isValid || joining}
          >
            {joining ? t('call_joining') : t('call_join')}
          </Button>
        </form>
      </CardContent>
    </Card>
  );
};

export default GuestJoinForm;
