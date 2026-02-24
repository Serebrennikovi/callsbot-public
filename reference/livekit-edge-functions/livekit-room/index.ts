import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { AccessToken, RoomServiceClient } from 'npm:livekit-server-sdk';
import { nanoid } from 'npm:nanoid';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(
        JSON.stringify({ error: 'Unauthorized' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Auth client for user verification
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      { global: { headers: { Authorization: authHeader } } }
    );

    // Service role client for livekit_rooms insert
    const supabaseAdmin = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    );

    const { data: { user }, error: authError } = await supabase.auth.getUser();
    if (authError || !user) {
      return new Response(
        JSON.stringify({ error: 'Unauthorized' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('display_name, avatar_url')
      .eq('id', user.id)
      .single();

    const displayName = profile?.display_name || user.email?.split('@')[0] || 'Host';
    const { topic, devappId } = await req.json();

    const apiKey = Deno.env.get('LIVEKIT_API_KEY');
    const apiSecret = Deno.env.get('LIVEKIT_API_SECRET');
    const livekitUrl = Deno.env.get('LIVEKIT_URL');

    if (!apiKey || !apiSecret || !livekitUrl) {
      return new Response(
        JSON.stringify({ error: 'LiveKit not configured' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    const roomName = `room_${nanoid(12)}`;
    const serverUrl = livekitUrl.replace('https://', 'wss://').replace('http://', 'ws://');

    // Explicitly create room with emptyTimeout (5 min = 300 sec)
    // Room stays alive for 5 minutes after last participant leaves
    const roomService = new RoomServiceClient(livekitUrl, apiKey, apiSecret);
    try {
      await roomService.createRoom({
        name: roomName,
        emptyTimeout: 300, // 5 minutes
      });
    } catch (e) {
      console.error('[livekit-room] Failed to create room explicitly:', e);
      // Continue anyway - room will be created on first join
    }

    console.log('[livekit-room] Creating room', {
      roomName,
      serverUrl,
      livekitUrl,
      apiKeyPrefix: apiKey?.substring(0, 10) || 'empty',
      apiKeyLength: apiKey?.length || 0,
      apiSecretLength: apiSecret?.length || 0,
      userId: user.id,
      displayName,
    });

    const at = new AccessToken(apiKey, apiSecret, {
      identity: user.id,
      name: displayName,
    });

    at.addGrant({
      room: roomName,
      roomJoin: true,
      roomAdmin: true,
      canPublish: true,
      canSubscribe: true,
    });

    const token = await at.toJwt();
    const appBaseUrl = Deno.env.get('APP_BASE_URL') || 'https://bizdev-flows.lovable.app';
    const shareUrl = `${appBaseUrl}/call/${roomName}`;

    // Persist room ownership in livekit_rooms table
    const { error: insertError } = await supabaseAdmin
      .from('livekit_rooms')
      .insert({
        room_name: roomName,
        host_id: user.id,
        devapp_id: devappId || null,
      });

    if (insertError) {
      console.error('[livekit-room] Failed to persist room ownership:', insertError);
      // Continue anyway - room still works, just won't have host re-join support
    }

    console.log('[livekit-room] Room created successfully', {
      roomName,
      tokenLength: token?.length || 0,
      serverUrl,
      hostId: user.id,
      persisted: !insertError,
    });

    return new Response(
      JSON.stringify({ roomName, token, serverUrl, shareUrl, hostId: user.id, hostName: displayName }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    return new Response(
      JSON.stringify({ error: error instanceof Error ? error.message : 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
