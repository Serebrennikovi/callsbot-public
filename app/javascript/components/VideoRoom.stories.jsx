import React from 'react';
import { expect, fn, within } from '@storybook/test';
import VideoRoom from './VideoRoom';

const meta = {
  title: 'Room UI/LiveKit/VideoRoom',
  component: VideoRoom,
  args: {
    wsUrl: 'wss://story.example.livekit.cloud',
    token: 'mock-livekit-token',
    roomName: 'story-room',
    isHost: false,
    aiEnabled: true,
    hostSecret: null,
    onDisconnected: fn(),
    onError: fn(),
    onReconnecting: fn(),
    onReconnected: fn(),
  },
};

export default meta;

export const Connecting = {
  name: 'Connecting',
  globals: {
    livekitScenario: 'connecting',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(canvas.getByText(/connecting to video/i)).toBeInTheDocument();
  },
};

export const ConnectedHost = {
  name: 'Connected (Host)',
  args: {
    isHost: true,
    hostSecret: 'host-secret-story',
  },
  globals: {
    livekitScenario: 'connectedHost',
  },
};

export const ConnectedGuest = {
  name: 'Connected (Guest)',
  globals: {
    livekitScenario: 'connectedGuest',
  },
};

export const Reconnecting = {
  name: 'Reconnecting',
  globals: {
    livekitScenario: 'reconnecting',
  },
};

export const Disconnected = {
  name: 'Disconnected',
  globals: {
    livekitScenario: 'disconnected',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(canvas.getByText(/connecting to video/i)).toBeInTheDocument();
  },
};
