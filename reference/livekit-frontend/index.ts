// LiveKit Module
// Video calls powered by LiveKit

// Components
export { LiveKitDevappCard } from './components/LiveKitDevappCard';
export { LiveKitCardSkeleton } from './components/LiveKitCardSkeleton';
export { LiveKitFullScreen } from './components/LiveKitFullScreen';
export { LiveKitControls } from './components/LiveKitControls';
export { GuestJoinForm } from './components/GuestJoinForm';
export { JoinPreview } from './components/JoinPreview';
export { PermissionDenied } from './components/PermissionDenied';
export { ConnectionError } from './components/ConnectionError';

// Hooks
export { useMediaPermissions } from './hooks/useMediaPermissions';
export type { PermissionStatus, MediaPermissions, UseMediaPermissionsReturn } from './hooks/useMediaPermissions';

export { useLiveKitAudioMixer } from './hooks/useLiveKitAudioMixer';
// Legacy browser-based AI (kept for fallback)
export { useLiveKitAI } from './hooks/useLiveKitAI';
export type { LiveKitAIState, UseLiveKitAIOptions, UseLiveKitAIReturn } from './hooks/useLiveKitAI';
// NEW: Server-side agent dispatch (preferred)
export { useLiveKitAgentAI } from './hooks/useLiveKitAgentAI';
export type { AgentAIState, UseLiveKitAgentAIOptions, UseLiveKitAgentAIReturn } from './hooks/useLiveKitAgentAI';

// Pages
export { JoinCallPage } from './pages/JoinCallPage';

// API
export { createLiveKitRoom, getLiveKitToken, joinLiveKitAsGuest } from './api/livekit';
export type { CreateRoomResponse, GetTokenResponse, GuestJoinResponse } from './api/livekit';
