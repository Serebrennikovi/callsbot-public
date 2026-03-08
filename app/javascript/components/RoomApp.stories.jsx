import React from 'react';
import { expect, userEvent, within } from '@storybook/test';
import RoomApp from './RoomApp';

function withMockedFetch(Story, context) {
  const handler = context.parameters?.fetchHandler;

  React.useEffect(() => {
    if (typeof handler !== 'function') {
      return undefined;
    }

    const originalFetch = globalThis.fetch;
    globalThis.fetch = (...args) => handler(...args);

    return () => {
      globalThis.fetch = originalFetch;
    };
  }, [handler]);

  return <Story />;
}

function jsonResponse(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status,
    json: async () => body,
    text: async () => JSON.stringify(body),
  };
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
};

export const Joining = {
  name: 'Joining',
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
    fetchHandler: async () => jsonResponse(200, {
      token: 'room-token-connected',
      is_host: false,
      ai_enabled: true,
    }),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.type(canvas.getByLabelText(/your name/i), 'Alice');
    await userEvent.click(canvas.getByRole('button', { name: /join room/i }));

    await expect(await canvas.findByRole('button', { name: /leave room/i })).toBeInTheDocument();
  },
};

export const Error = {
  name: 'Error',
  parameters: {
    fetchHandler: async () => jsonResponse(503, {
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

export const Ended = {
  name: 'Ended',
  globals: {
    livekitScenario: 'connectedGuest',
  },
  parameters: {
    fetchHandler: async () => jsonResponse(200, {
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
