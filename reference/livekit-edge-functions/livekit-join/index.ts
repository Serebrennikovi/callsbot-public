import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { AccessToken, RoomServiceClient } from 'npm:livekit-server-sdk';
import { nanoid } from 'npm:nanoid';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

// Simple best-effort rate limiting (resets on function restart)
const rateLimitMap = new Map<string, { count: number; resetAt: number }>();

function checkRateLimit(ip: string): boolean {
  const now = Date.now();
  const record = rateLimitMap.get(ip);

  if (!record || now > record.resetAt) {
    rateLimitMap.set(ip, { count: 1, resetAt: now + 60000 });
    return true;
  }

  if (record.count >= 10) return false;
  record.count++;
  return true;
}

function sanitizeGuestName(name: string): string {
  return name
    .trim()
    .slice(0, 30)
    .replace(/[^a-zA-Z0-9\s\u0400-\u04FF]/g, ''); // Allow latin, digits, spaces, cyrillic
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    // Get client IP for rate limiting
    const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ||
               req.headers.get('cf-connecting-ip') ||
               'unknown';

    // Check rate limit
    if (!checkRateLimit(ip)) {
      return new Response(
        JSON.stringify({ error: 'Too many requests' }),
        { status: 429, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Parse body
    const { roomName, guestName } = await req.json();

    if (!roomName) {
      return new Response(
        JSON.stringify({ error: 'roomName is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (!guestName) {
      return new Response(
        JSON.stringify({ error: 'guestName is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Sanitize guest name
    const sanitizedName = sanitizeGuestName(guestName);
    if (!sanitizedName) {
      return new Response(
        JSON.stringify({ error: 'Invalid guest name' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // LiveKit config
    const apiKey = Deno.env.get('LIVEKIT_API_KEY');
    const apiSecret = Deno.env.get('LIVEKIT_API_SECRET');
    const livekitUrl = Deno.env.get('LIVEKIT_URL');

    if (!apiKey || !apiSecret || !livekitUrl) {
      return new Response(
        JSON.stringify({ error: 'LiveKit not configured' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Check room exists
    const roomService = new RoomServiceClient(livekitUrl, apiKey, apiSecret);

    try {
      const rooms = await roomService.listRooms([roomName]);
      if (rooms.length === 0) {
        return new Response(
          JSON.stringify({ error: 'Room not found' }),
          { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }
    } catch (e) {
      console.error('Error checking room:', e);
      return new Response(
        JSON.stringify({ error: 'Room not found' }),
        { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Generate unique identity for guest
    const identity = `guest_${nanoid(8)}`;

    // Generate token (participant, not admin)
    const at = new AccessToken(apiKey, apiSecret, {
      identity,
      name: sanitizedName,
    });

    at.addGrant({
      room: roomName,
      roomJoin: true,
      roomAdmin: false,
      canPublish: true,
      canSubscribe: true,
    });

    const token = await at.toJwt();

    // serverUrl for WebSocket (wss://)
    const serverUrl = livekitUrl
      .replace('https://', 'wss://')
      .replace('http://', 'ws://');

    return new Response(
      JSON.stringify({ token, serverUrl, identity }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    console.error('livekit-join error:', error);
    return new Response(
      JSON.stringify({ error: error instanceof Error ? error.message : 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
