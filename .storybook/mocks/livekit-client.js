export const RoomEvent = {
  DataReceived: 'dataReceived',
  Reconnecting: 'reconnecting',
  Disconnected: 'disconnected',
  Connected: 'connected',
};

export const Track = {
  Source: {
    Microphone: 'microphone',
    Camera: 'camera',
    ScreenShare: 'screenShare',
  },
};

export const ConnectionState = {
  Disconnected: 'disconnected',
  Connecting: 'connecting',
  Connected: 'connected',
  Reconnecting: 'reconnecting',
};

export const DataPacket_Kind = {
  RELIABLE: 0,
  LOSSY: 1,
};
