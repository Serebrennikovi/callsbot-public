import React from 'react';
import { expect, userEvent, within } from '@storybook/test';
import { RoomEvent } from 'livekit-client';
import RoomApp from './RoomApp';
import { __emitLiveKitRoomEvent } from '../../../.storybook/mocks/livekit-components-react.jsx';
import { createJsonResponse, withMockedFetch } from '../../../.storybook/decorators/withMockedFetch.jsx';

function guestTokenResponse() {
  return createJsonResponse(200, {
    token: 'room-token-connected',
    is_host: false,
    ai_enabled: true,
  });
}

const meta = {
  title: 'Room UI/LiveKit/RoomApp',
  component: RoomApp,
  args: {
    roomName: 'story-room',
    wsUrl: 'wss://story.example.livekit.cloud',
    tokenUrl: '/api/rooms/story-room/token',
    hostSecret: null,
  },
  decorators: [withMockedFetch],
};

export default meta;

export const Idle = {
  name: 'Idle',
  globals: {
    livekitScenario: 'connectedHost',
  },
};

export const Joining = {
  name: 'Joining',
  globals: {
    livekitScenario: 'connectedHost',
  },
  parameters: {
    fetchHandler: () => new Promise(() => {}),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));

    await expect(await canvas.findByText(/connecting to room/i)).toBeInTheDocument();
  },
};

export const Connected = {
  name: 'Connected',
  globals: {
    livekitScenario: 'connectedGuest',
  },
  parameters: {
    fetchHandler: async () => guestTokenResponse(),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));

    await expect(await canvas.findByRole('button', { name: /leave room/i })).toBeInTheDocument();
  },
};

export const Reconnecting = {
  name: 'Reconnecting',
  globals: {
    livekitScenario: 'connectedGuest',
  },
  parameters: {
    fetchHandler: async () => guestTokenResponse(),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));
    await expect(await canvas.findByRole('button', { name: /leave room/i })).toBeInTheDocument();

    __emitLiveKitRoomEvent(RoomEvent.Reconnecting);

    await expect(canvas.getByRole('button', { name: /leave room/i })).toBeInTheDocument();
    await expect(canvas.queryByText(/call ended/i)).not.toBeInTheDocument();
  },
};

export const Error = {
  name: 'Error: Token API',
  globals: {
    livekitScenario: 'connectedHost',
  },
  parameters: {
    fetchHandler: async () => createJsonResponse(503, {
      error: 'LiveKit token request failed (503 Service Unavailable)',
    }),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));

    await expect(await canvas.findByText(/livekit token request failed/i)).toBeInTheDocument();
  },
};

export const LiveKitError = {
  name: 'Error: LiveKit Runtime',
  globals: {
    livekitScenario: 'error',
  },
  parameters: {
    fetchHandler: async () => guestTokenResponse(),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));

    await expect(await canvas.findByText(/livekit mock: connection failed/i)).toBeInTheDocument();
  },
};

export const Ended = {
  name: 'Ended',
  globals: {
    livekitScenario: 'connectedGuest',
  },
  parameters: {
    fetchHandler: async () => createJsonResponse(200, {
      token: 'room-token-ended',
      is_host: false,
      ai_enabled: true,
    }),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));
    await userEvent.click(await canvas.findByRole('button', { name: /leave room/i }));

    await expect(await canvas.findByText(/call ended/i)).toBeInTheDocument();
  },
};
