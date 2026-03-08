import React from 'react';
import { expect, userEvent, within } from '@storybook/test';
import CustomControlBar from './CustomControlBar';

function RoomShell({ children }) {
  return (
    <div className="relative min-h-[520px] bg-gray-900 text-white overflow-hidden">
      <div className="h-full flex items-center justify-center text-gray-500 text-sm">
        Mock room surface
      </div>
      {children}
    </div>
  );
}

function withMockedFetch(handler) {
  return (Story) => {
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
  };
}

const meta = {
  title: 'Room UI/LiveKit/CustomControlBar',
  component: CustomControlBar,
  args: {
    roomName: 'story-room',
    isHost: false,
    aiEnabled: true,
    hostSecret: null,
    onDisconnected: () => {},
  },
  decorators: [
    (Story) => (
      <RoomShell>
        <Story />
      </RoomShell>
    ),
  ],
};

export default meta;

export const GuestConnected = {
  name: 'Guest: Connected',
  globals: {
    livekitScenario: 'connectedGuest',
  },
};

export const HostConnected = {
  name: 'Host: Connected',
  args: {
    isHost: true,
    hostSecret: 'host-secret-story',
  },
  globals: {
    livekitScenario: 'connectedHost',
  },
};

export const HostReconnecting = {
  name: 'Host: Reconnecting',
  args: {
    isHost: true,
    hostSecret: 'host-secret-story',
  },
  globals: {
    livekitScenario: 'reconnecting',
  },
};

export const GuestDisconnected = {
  name: 'Guest: Disconnected',
  globals: {
    livekitScenario: 'disconnected',
  },
};

export const HostEndForEveryoneError = {
  name: 'Host: End For Everyone Error',
  args: {
    isHost: true,
    hostSecret: 'invalid-host-secret',
  },
  globals: {
    livekitScenario: 'connectedHost',
  },
  decorators: [
    withMockedFetch(async () => ({
      ok: false,
      status: 403,
      json: async () => ({ error: 'Invalid host secret' }),
    })),
  ],
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await userEvent.click(canvas.getByRole('button', { name: /leave room/i }));
    await userEvent.click(await canvas.findByRole('button', { name: /end for everyone/i }));

    await expect(await canvas.findByText(/invalid host secret/i)).toBeInTheDocument();
  },
};
