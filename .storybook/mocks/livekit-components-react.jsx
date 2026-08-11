import React from 'react';
import { ConnectionState, DataPacket_Kind, RoomEvent, Track } from './livekit-client';

const storeListeners = new Set();
const textEncoder = new TextEncoder();

const defaultTrackState = {
  [Track.Source.Microphone]: true,
  [Track.Source.Camera]: true,
  [Track.Source.ScreenShare]: false,
};

const defaultPendingState = {
  [Track.Source.Microphone]: false,
  [Track.Source.Camera]: false,
  [Track.Source.ScreenShare]: false,
};

const defaultParticipants = () => [{ identity: 'host-user' }, { identity: 'guest-user' }];
const defaultTracks = () => [
  { participant: { identity: 'host-user' }, source: Track.Source.Camera },
  { participant: { identity: 'guest-user' }, source: Track.Source.Camera },
];

function cloneParticipants(participants) {
  return participants.map((participant) => ({ ...participant }));
}

function cloneTracks(tracks) {
  return tracks.map((track) => ({
    ...track,
    participant: track?.participant ? { ...track.participant } : track?.participant,
  }));
}

function normalizeError(nextError) {
  if (!nextError) {
    return null;
  }
  if (nextError instanceof Error) {
    return nextError;
  }
  if (typeof nextError === 'string') {
    return new Error(nextError);
  }
  if (typeof nextError === 'object' && typeof nextError.message === 'string') {
    return new Error(nextError.message);
  }

  return new Error('LiveKit mock error');
}

const createEventBus = () => {
  const listeners = new Map();

  return {
    on(eventName, handler) {
      const handlers = listeners.get(eventName) || new Set();
      handlers.add(handler);
      listeners.set(eventName, handlers);
    },
    off(eventName, handler) {
      const handlers = listeners.get(eventName);
      if (!handlers) return;
      handlers.delete(handler);
      if (handlers.size === 0) listeners.delete(eventName);
    },
    emit(eventName, ...args) {
      const handlers = listeners.get(eventName);
      if (!handlers) return;
      handlers.forEach((handler) => {
        try {
          handler(...args);
        } catch (error) {
          console.error(`[LiveKitMock] Event handler failed for "${eventName}":`, error);
        }
      });
    },
  };
};

function createRoomMock() {
  const bus = createEventBus();

  return {
    on: bus.on,
    off: bus.off,
    emit: bus.emit,
    disconnect: async () => {
      updateStore({
        connectionState: ConnectionState.Disconnected,
        error: null,
      });
      bus.emit(RoomEvent.Disconnected);
    },
    localParticipant: {
      publishData: async (payload, options = {}) => {
        updateStore({
          lastPublishedData: {
            payload,
            options,
          },
        });
      },
    },
    __emitDataReceived(payload, participant = { identity: 'ai-agent' }, kind = DataPacket_Kind.RELIABLE) {
      bus.emit(RoomEvent.DataReceived, payload, participant, kind);
    },
  };
}

function createBaseState() {
  return {
    participants: defaultParticipants(),
    tracks: defaultTracks(),
    room: createRoomMock(),
    trackState: { ...defaultTrackState },
    pendingState: { ...defaultPendingState },
    connectionState: ConnectionState.Connected,
    error: null,
    lastPublishedData: null,
  };
}

let storeState = createBaseState();

function subscribeStore(listener) {
  storeListeners.add(listener);
  return () => {
    storeListeners.delete(listener);
  };
}

function getStoreState() {
  return storeState;
}

function notifyStoreUpdated() {
  storeListeners.forEach((listener) => listener());
}

function updateStore(nextPartialState) {
  if (!nextPartialState || Object.keys(nextPartialState).length === 0) {
    return;
  }

  storeState = {
    ...storeState,
    ...nextPartialState,
  };
  notifyStoreUpdated();
}

function buildPatchFromState(nextState = {}) {
  const nextPartialState = {};

  if (Array.isArray(nextState.participants)) {
    nextPartialState.participants = cloneParticipants(nextState.participants);
  }
  if (Array.isArray(nextState.tracks)) {
    nextPartialState.tracks = cloneTracks(nextState.tracks);
  }
  if (nextState.trackState && typeof nextState.trackState === 'object') {
    nextPartialState.trackState = { ...defaultTrackState, ...nextState.trackState };
  }
  if (nextState.pendingState && typeof nextState.pendingState === 'object') {
    nextPartialState.pendingState = { ...defaultPendingState, ...nextState.pendingState };
  }
  if (typeof nextState.connectionState === 'string') {
    nextPartialState.connectionState = nextState.connectionState;
  }
  if (Object.prototype.hasOwnProperty.call(nextState, 'error')) {
    nextPartialState.error = normalizeError(nextState.error);
  }
  if (Object.prototype.hasOwnProperty.call(nextState, 'lastPublishedData')) {
    nextPartialState.lastPublishedData = nextState.lastPublishedData;
  }
  if (nextState.room) {
    nextPartialState.room = nextState.room;
  }

  return nextPartialState;
}

function useMockStoreState() {
  return React.useSyncExternalStore(subscribeStore, getStoreState, getStoreState);
}

export function __setLiveKitMockState(nextState = {}) {
  updateStore(buildPatchFromState(nextState));
}

export function __replaceLiveKitMockState(nextState = {}) {
  const baseState = createBaseState();
  const patch = buildPatchFromState(nextState);

  updateStore({
    ...baseState,
    ...patch,
  });
}

export function __resetLiveKitMockState() {
  __replaceLiveKitMockState();
}

export function __getLiveKitMockState() {
  return getStoreState();
}

export function __emitLiveKitRoomEvent(eventName, ...args) {
  const room = getStoreState().room;
  if (!room || typeof room.emit !== 'function') {
    return;
  }

  room.emit(eventName, ...args);
}

export function __emitLiveKitDataMessage(message, participant = { identity: 'ai-agent' }, kind = DataPacket_Kind.RELIABLE) {
  const room = getStoreState().room;
  if (!room || typeof room.__emitDataReceived !== 'function') {
    return;
  }

  const payload = message instanceof Uint8Array
    ? message
    : textEncoder.encode(typeof message === 'string' ? message : JSON.stringify(message));

  room.__emitDataReceived(payload, participant, kind);
}

export function useRoomContext() {
  return useMockStoreState().room;
}

export function useParticipants() {
  return useMockStoreState().participants;
}

export function useConnectionState(_room) {
  return useMockStoreState().connectionState;
}

export function useTracks(definitions = [], options = {}) {
  const { participants, tracks } = useMockStoreState();
  const onlySubscribed = options?.onlySubscribed === true;

  if (!Array.isArray(definitions) || definitions.length === 0) {
    if (!onlySubscribed) {
      return tracks;
    }
    return tracks.filter((track) => track.isSubscribed !== false);
  }

  const requestedSources = new Set(
    definitions
      .map((definition) => definition?.source)
      .filter(Boolean)
  );
  const placeholderSources = new Set(
    definitions
      .filter((definition) => definition?.withPlaceholder && definition?.source)
      .map((definition) => definition.source)
  );

  let filteredTracks = tracks.filter((track) => requestedSources.has(track.source));
  if (onlySubscribed) {
    filteredTracks = filteredTracks.filter((track) => track.isSubscribed !== false);
  }

  if (placeholderSources.size === 0 || onlySubscribed) {
    return filteredTracks;
  }

  const tracksWithPlaceholders = [...filteredTracks];
  for (const source of placeholderSources) {
    const participantsWithTrack = new Set(
      filteredTracks
        .filter((track) => track.source === source)
        .map((track) => track.participant?.identity)
        .filter(Boolean)
    );

    participants.forEach((participant) => {
      const identity = participant?.identity;
      if (!identity || participantsWithTrack.has(identity)) {
        return;
      }

      tracksWithPlaceholders.push({
        participant,
        source,
        isPlaceholder: true,
      });
    });
  }

  return tracksWithPlaceholders;
}

export function useTrackToggle({ source, onChange, initialState, onDeviceError: _onDeviceError, ...rest }) {
  const { trackState, pendingState } = useMockStoreState();
  const enabled = Boolean(trackState[source]);
  const pending = Boolean(pendingState[source]);

  React.useEffect(() => {
    if (initialState === undefined) {
      return;
    }

    const currentState = getStoreState();
    updateStore({
      trackState: {
        ...currentState.trackState,
        [source]: Boolean(initialState),
      },
    });
  }, [source, initialState]);

  React.useEffect(() => {
    if (typeof onChange === 'function') {
      onChange(enabled, false);
    }
  }, [enabled, onChange]);

  const toggle = React.useCallback(async (forceState) => {
    const currentState = getStoreState();
    const nextEnabled = forceState === undefined
      ? !Boolean(currentState.trackState[source])
      : Boolean(forceState);

    updateStore({
      pendingState: {
        ...currentState.pendingState,
        [source]: true,
      },
    });

    const pendingStoreState = getStoreState();
    updateStore({
      trackState: {
        ...pendingStoreState.trackState,
        [source]: nextEnabled,
      },
      pendingState: {
        ...pendingStoreState.pendingState,
        [source]: false,
      },
    });

    return nextEnabled;
  }, [source]);
  const buttonOnClick = React.useCallback((event) => {
    void toggle();
    if (typeof rest.onClick === 'function') {
      rest.onClick(event);
    }
  }, [toggle, rest.onClick]);

  return {
    enabled,
    pending,
    track: null,
    toggle,
    buttonProps: {
      ...rest,
      'aria-pressed': enabled,
      'data-lk-source': source,
      'data-lk-enabled': enabled,
      disabled: pending,
      onClick: buttonOnClick,
    },
  };
}

export function LiveKitRoom({
  children,
  className = '',
  connect = true,
  onConnected,
  onDisconnected,
  onError,
  onReconnecting,
  ...rest
}) {
  const room = useRoomContext();
  const { connectionState, error } = useMockStoreState();
  const onConnectedRef = React.useRef(onConnected);
  const onErrorRef = React.useRef(onError);
  const previousConnectionStateRef = React.useRef(null);
  const lastDeliveredErrorRef = React.useRef(null);

  React.useEffect(() => {
    onConnectedRef.current = onConnected;
  }, [onConnected]);

  React.useEffect(() => {
    onErrorRef.current = onError;
  }, [onError]);

  React.useEffect(() => {
    if (typeof onDisconnected === 'function') {
      room.on(RoomEvent.Disconnected, onDisconnected);
    }
    if (typeof onReconnecting === 'function') {
      room.on(RoomEvent.Reconnecting, onReconnecting);
    }

    return () => {
      if (typeof onDisconnected === 'function') {
        room.off(RoomEvent.Disconnected, onDisconnected);
      }
      if (typeof onReconnecting === 'function') {
        room.off(RoomEvent.Reconnecting, onReconnecting);
      }
    };
  }, [room, onDisconnected, onReconnecting]);

  React.useEffect(() => {
    if (!connect) {
      previousConnectionStateRef.current = null;
      return;
    }

    const previousState = previousConnectionStateRef.current;
    previousConnectionStateRef.current = connectionState;

    if (connectionState !== ConnectionState.Connected || previousState === ConnectionState.Connected) {
      return;
    }

    room.emit(RoomEvent.Connected);
    if (typeof onConnectedRef.current === 'function') {
      onConnectedRef.current();
    }
  }, [connect, connectionState, room]);

  React.useEffect(() => {
    if (!connect) {
      lastDeliveredErrorRef.current = null;
      return;
    }

    if (!error) {
      lastDeliveredErrorRef.current = null;
      return;
    }

    if (lastDeliveredErrorRef.current === error) {
      return;
    }

    lastDeliveredErrorRef.current = error;
    if (typeof onErrorRef.current === 'function') {
      onErrorRef.current(error);
    }
  }, [connect, error]);

  return (
    <div className={className} data-lk-theme={rest['data-lk-theme']}>
      {children}
    </div>
  );
}

export function GridLayout({ children, tracks = [] }) {
  return (
    <div className="grid grid-cols-1 md:grid-cols-2 gap-4 p-4">
      {tracks.map((track, index) => (
        <div
          key={`${track.participant?.identity || 'participant'}-${track.source}-${index}`}
          className="rounded-lg bg-gray-800 border border-gray-700 p-4"
        >
          {React.Children.map(children, (child) =>
            React.isValidElement(child)
              ? React.cloneElement(child, { participant: track.participant, source: track.source })
              : child
          )}
        </div>
      ))}
    </div>
  );
}

export function ParticipantTile({ participant, source }) {
  return (
    <div className="h-48 bg-gray-900 rounded-md border border-gray-700 flex flex-col items-center justify-center gap-2">
      <p className="text-white font-semibold">{participant?.identity || 'participant'}</p>
      <p className="text-gray-400 text-sm">Track: {source || 'unknown'}</p>
    </div>
  );
}

export function RoomAudioRenderer() {
  return null;
}
