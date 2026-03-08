import { ConnectionState, Track } from './livekit-client';
import { __replaceLiveKitMockState } from './livekit-components-react.jsx';

export const LIVEKIT_SCENARIOS = {
  connectedHost: {
    participants: [{ identity: 'host-user' }, { identity: 'guest-user' }],
    tracks: [
      { participant: { identity: 'host-user' }, source: Track.Source.Camera },
      { participant: { identity: 'guest-user' }, source: Track.Source.Camera },
    ],
    trackState: {
      [Track.Source.Microphone]: true,
      [Track.Source.Camera]: true,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Connected,
  },
  connectedGuest: {
    participants: [{ identity: 'guest-user' }, { identity: 'host-user' }],
    tracks: [{ participant: { identity: 'host-user' }, source: Track.Source.Camera }],
    trackState: {
      [Track.Source.Microphone]: true,
      [Track.Source.Camera]: false,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Connected,
  },
  connecting: {
    participants: [],
    tracks: [],
    trackState: {
      [Track.Source.Microphone]: false,
      [Track.Source.Camera]: false,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Connecting,
  },
  reconnecting: {
    participants: [{ identity: 'host-user' }, { identity: 'guest-user' }],
    tracks: [
      { participant: { identity: 'host-user' }, source: Track.Source.Camera },
      { participant: { identity: 'guest-user' }, source: Track.Source.Camera },
    ],
    trackState: {
      [Track.Source.Microphone]: true,
      [Track.Source.Camera]: true,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Reconnecting,
  },
  error: {
    participants: [],
    tracks: [],
    trackState: {
      [Track.Source.Microphone]: false,
      [Track.Source.Camera]: false,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Disconnected,
    error: 'LiveKit mock: connection failed',
  },
  connectionError: {
    participants: [],
    tracks: [],
    trackState: {
      [Track.Source.Microphone]: false,
      [Track.Source.Camera]: false,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Disconnected,
    error: 'LiveKit mock: connection failed',
  },
  disconnected: {
    participants: [],
    tracks: [],
    trackState: {
      [Track.Source.Microphone]: false,
      [Track.Source.Camera]: false,
      [Track.Source.ScreenShare]: false,
    },
    connectionState: ConnectionState.Disconnected,
  },
};

export function applyLiveKitScenario(name = 'connectedHost') {
  __replaceLiveKitMockState(LIVEKIT_SCENARIOS[name] || LIVEKIT_SCENARIOS.connectedHost);
}
