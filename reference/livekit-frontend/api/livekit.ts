import { supabase } from '@/integrations/supabase/client';

export interface CreateRoomResponse {
  roomName: string;
  token: string;
  serverUrl: string;
  shareUrl: string;
  hostId: string;
  hostName: string;
}

export interface CreateRoomError {
  error: string;
}

export interface GetTokenResponse {
  token: string;
  serverUrl: string;
}

export interface GuestJoinResponse {
  token: string;
  serverUrl: string;
  identity: string;
}

export interface RoomStatusResponse {
  status: 'active' | 'ended';
  participantCount: number;
}

/**
 * Create a new LiveKit room and get host token
 */
export async function createLiveKitRoom(topic: string): Promise<CreateRoomResponse> {
  const { data, error } = await supabase.functions.invoke<CreateRoomResponse>('livekit-room', {
    body: { topic },
  });

  if (error) {
    throw new Error(error.message || 'Failed to create room');
  }

  if (!data) {
    throw new Error('No data returned from server');
  }

  return data;
}

/**
 * Get a token to join an existing LiveKit room
 * Returns 404 if room doesn't exist or has ended
 */
export async function getLiveKitToken(roomName: string): Promise<GetTokenResponse> {
  const { data, error } = await supabase.functions.invoke<GetTokenResponse>('livekit-token', {
    body: { roomName },
  });

  if (error) {
    // Check if it's a 404 error
    const errorMessage = error.message || '';
    if (errorMessage.includes('404') || errorMessage.includes('not found')) {
      const notFoundError = new Error('Room not found') as Error & { status: number };
      notFoundError.status = 404;
      throw notFoundError;
    }
    throw new Error(error.message || 'Failed to get token');
  }

  if (!data) {
    throw new Error('No data returned from server');
  }

  return data;
}

/**
 * Join a LiveKit room as a guest (no auth required)
 * Returns 404 if room doesn't exist
 * Returns 429 if rate limited
 */
export async function joinLiveKitAsGuest(roomName: string, guestName: string): Promise<GuestJoinResponse> {
  // Call edge function without auth header
  const response = await fetch(
    `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/livekit-join`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'apikey': import.meta.env.VITE_SUPABASE_ANON_KEY,
      },
      body: JSON.stringify({ roomName, guestName }),
    }
  );

  const data = await response.json();

  if (!response.ok) {
    if (response.status === 404) {
      const notFoundError = new Error('Room not found') as Error & { status: number };
      notFoundError.status = 404;
      throw notFoundError;
    }
    if (response.status === 429) {
      const rateLimitError = new Error('Too many requests') as Error & { status: number };
      rateLimitError.status = 429;
      throw rateLimitError;
    }
    throw new Error(data.error || 'Failed to join room');
  }

  return data;
}

/**
 * Get the status of a LiveKit room (active/ended and participant count)
 */
export async function getLiveKitRoomStatus(roomName: string): Promise<RoomStatusResponse> {
  const { data, error } = await supabase.functions.invoke<RoomStatusResponse>('livekit-room-status', {
    body: { roomName },
  });

  if (error) {
    throw new Error(error.message || 'Failed to get room status');
  }

  if (!data) {
    throw new Error('No data returned from server');
  }

  return data;
}

/**
 * End a LiveKit room (host only)
 * Deletes the room and kicks all participants
 */
export async function endLiveKitRoom(roomName: string): Promise<void> {
  const { error } = await supabase.functions.invoke('livekit-end-room', {
    body: { roomName },
  });

  if (error) {
    throw new Error(error.message || 'Failed to end room');
  }
}
