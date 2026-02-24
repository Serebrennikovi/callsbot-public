import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { RoomServiceClient } from 'npm:livekit-server-sdk';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    // Auth check
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(
        JSON.stringify({ error: 'Unauthorized' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      { global: { headers: { Authorization: authHeader } } }
    );

    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) {
      return new Response(
        JSON.stringify({ error: 'Unauthorized' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Parse body
    const { roomName } = await req.json();
    if (!roomName) {
      return new Response(
        JSON.stringify({ error: 'roomName is required' }),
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

    // Check room status via LiveKit
    // RoomServiceClient needs HTTP URL, not WSS
    const httpUrl = livekitUrl.replace('wss://', 'https://').replace('ws://', 'http://');
    
    console.log('[livekit-room-status] Checking room', {
      roomName,
      originalUrl: livekitUrl,
      httpUrl,
      apiKeyPrefix: apiKey?.substring(0, 10),
    });
    
    const roomService = new RoomServiceClient(httpUrl, apiKey, apiSecret);

    let status: 'active' | 'ended' = 'ended';
    let participantCount = 0;

    try {
      const rooms = await roomService.listRooms([roomName]);
      console.log('[livekit-room-status] listRooms result', {
        roomName,
        roomsFound: rooms.length,
        roomNames: rooms.map(r => r.name),
      });
      
      if (rooms.length > 0) {
        status = 'active';
        participantCount = rooms[0].numParticipants || 0;
      }
    } catch (e) {
      // Room doesn't exist or error - treat as ended
      console.error('[livekit-room-status] Room check failed:', e);
    }

    return new Response(
      JSON.stringify({ status, participantCount }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    console.error('livekit-room-status error:', error);
    return new Response(
      JSON.stringify({ error: error instanceof Error ? error.message : 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
