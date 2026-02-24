import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { AgentDispatchClient } from 'npm:livekit-server-sdk';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-internal-secret',
};

// Agent identity (must match Python agent and frontend hook)
const AGENT_IDENTITY = 'bizzy-ai';

/**
 * Dispatch Bizzy AI Agent to a LiveKit room.
 *
 * Security:
 * - Requires valid JWT (user must be authenticated)
 * - User must be the host of the room (checked via livekit_rooms table)
 *
 * The Python livekit-agents worker running on EC2 will receive
 * this dispatch request and join the room as a participant.
 */
serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    // 1. Validate JWT
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      console.log('[dispatch-agent] No authorization header');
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
      console.log('[dispatch-agent] Invalid JWT', { error: authError?.message });
      return new Response(
        JSON.stringify({ error: 'Unauthorized' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 2. Parse body
    const { roomName, conversationId, botProfileId } = await req.json();

    if (!roomName) {
      return new Response(
        JSON.stringify({ error: 'roomName is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 3. Check user is host of the room
    const { data: roomData, error: roomError } = await supabase
      .from('livekit_rooms')
      .select('host_id')
      .eq('room_name', roomName)
      .single();

    if (roomError || !roomData) {
      console.log('[dispatch-agent] Room not found', { roomName, error: roomError?.message });
      return new Response(
        JSON.stringify({ error: 'Room not found' }),
        { status: 404, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    if (roomData.host_id !== user.id) {
      console.log('[dispatch-agent] User is not host', {
        userId: user.id,
        hostId: roomData.host_id,
        roomName,
      });
      return new Response(
        JSON.stringify({ error: 'Only the host can add AI to the call' }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 4. Check LiveKit config
    const apiKey = Deno.env.get('LIVEKIT_API_KEY');
    const apiSecret = Deno.env.get('LIVEKIT_API_SECRET');
    const livekitUrl = Deno.env.get('LIVEKIT_URL');

    if (!apiKey || !apiSecret || !livekitUrl) {
      console.error('[dispatch-agent] LiveKit credentials not configured');
      return new Response(
        JSON.stringify({ error: 'LiveKit not configured' }),
        { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // 5. Build metadata contract for agent
    const metadata = {
      userId: user.id,
      roomName,
      conversationId: conversationId || null,
      botProfileId: botProfileId || null,
      dispatchedAt: new Date().toISOString(),
    };

    console.log('[dispatch-agent] Dispatching agent', {
      roomName,
      agentIdentity: AGENT_IDENTITY,
      userId: user.id,
      hasConversationId: !!conversationId,
      hasBotProfileId: !!botProfileId,
    });

    // 5.1. Add Bizzy to conversation participants if conversationId provided
    if (conversationId) {
      const BIZZY_USER_ID = '00000000-0000-0000-0000-000000000001';

      // Check if Bizzy is already a participant
      const { data: existingParticipant } = await supabase
        .from('conversation_participants')
        .select('id')
        .eq('conversation_id', conversationId)
        .eq('user_id', BIZZY_USER_ID)
        .maybeSingle();

      if (!existingParticipant) {
        // Add Bizzy as participant so agent can read chat history
        const { error: participantError } = await supabase
          .from('conversation_participants')
          .insert({
            conversation_id: conversationId,
            user_id: BIZZY_USER_ID,
            joined_at: new Date().toISOString(),
            is_archived: false,
          });

        if (participantError) {
          console.error('[dispatch-agent] Failed to add Bizzy to conversation', {
            conversationId,
            error: participantError.message,
          });
          // Non-fatal error - continue with dispatch
        } else {
          console.log('[dispatch-agent] Added Bizzy to conversation', { conversationId });
        }
      }
    }

    // 6. Create dispatch client and dispatch agent
    const dispatchClient = new AgentDispatchClient(livekitUrl, apiKey, apiSecret);

    const dispatch = await dispatchClient.createDispatch(roomName, AGENT_IDENTITY, {
      metadata: JSON.stringify(metadata),
    });

    console.log('[dispatch-agent] Agent dispatched successfully', {
      roomName,
      agentIdentity: AGENT_IDENTITY,
      dispatchId: dispatch?.id,
    });

    return new Response(
      JSON.stringify({
        success: true,
        roomName,
        agentIdentity: AGENT_IDENTITY,
        dispatchId: dispatch?.id,
      }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error) {
    console.error('[dispatch-agent] Error:', error);
    return new Response(
      JSON.stringify({ error: error instanceof Error ? error.message : 'Internal server error' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
