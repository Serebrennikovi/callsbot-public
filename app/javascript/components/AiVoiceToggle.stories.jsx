import React from 'react';
import { expect, userEvent, within } from '@storybook/test';
import AiVoiceToggle from './AiVoiceToggle';
import {
  __emitLiveKitDataMessage,
  __getLiveKitMockState,
} from '../../../.storybook/mocks/livekit-components-react.jsx';

const decoder = new TextDecoder();

function StoryShell({ children }) {
  return (
    <div className="min-h-[180px] w-full bg-gray-900 text-white p-6 flex items-center justify-center">
      {children}
    </div>
  );
}

const meta = {
  title: 'Room UI/LiveKit/AiVoiceToggle',
  component: AiVoiceToggle,
  args: {
    isHost: true,
    aiEnabled: true,
  },
  decorators: [
    (Story) => (
      <StoryShell>
        <Story />
      </StoryShell>
    ),
  ],
};

export default meta;

export const HostAiOff = {
  name: 'Host: AI Off',
  globals: {
    livekitScenario: 'connectedHost',
  },
};

export const HostEnabled = {
  name: 'Host: AI On',
  globals: {
    livekitScenario: 'connectedHost',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(await canvas.findByRole('button', { name: /ai off/i })).toBeInTheDocument();
    __emitLiveKitDataMessage({ type: 'ai_speaking_state', enabled: true });

    await expect(await canvas.findByRole('button', { name: /ai on/i })).toBeInTheDocument();
  },
};

export const HostPending = {
  name: 'Host: Pending Ack',
  globals: {
    livekitScenario: 'connectedHost',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    const toggleButton = canvas.getByRole('button', { name: /ai off/i });

    await userEvent.click(toggleButton);

    await expect(canvas.getByRole('button', { name: /ai \.\.\./i })).toBeDisabled();

    const published = __getLiveKitMockState().lastPublishedData;
    const message = JSON.parse(decoder.decode(published.payload));
    await expect(message).toEqual({ type: 'set_ai_speaking', enabled: true });
  },
};

export const HostReconnecting = {
  name: 'Host: Reconnecting (Queues Click)',
  globals: {
    livekitScenario: 'reconnecting',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    const toggleButton = canvas.getByRole('button', { name: /ai off/i });

    await expect(toggleButton).toBeEnabled();
    await userEvent.click(toggleButton);
    await expect(canvas.getByRole('button', { name: /ai \.\.\./i })).toBeDisabled();
  },
};

export const HostDisconnected = {
  name: 'Host: Disconnected (Queues Click)',
  globals: {
    livekitScenario: 'disconnected',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    const toggleButton = canvas.getByRole('button', { name: /ai off/i });

    await expect(toggleButton).toBeEnabled();
    await userEvent.click(toggleButton);
    await expect(canvas.getByRole('button', { name: /ai \.\.\./i })).toBeDisabled();
  },
};

export const GuestIndicatorActive = {
  name: 'Guest: AI Active Indicator',
  args: {
    isHost: false,
  },
  globals: {
    livekitScenario: 'connectedGuest',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    __emitLiveKitDataMessage({ type: 'ai_speaking_state', enabled: true });

    await expect(await canvas.findByText(/ai active/i)).toBeInTheDocument();
  },
};

export const GuestIndicatorHidden = {
  name: 'Guest: AI Inactive',
  args: {
    isHost: false,
  },
  globals: {
    livekitScenario: 'connectedGuest',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(canvas.queryByText(/ai active/i)).not.toBeInTheDocument();
  },
};

export const AiDisabledRoom = {
  name: 'AI Disabled Room',
  args: {
    aiEnabled: false,
    isHost: true,
  },
  globals: {
    livekitScenario: 'connectedHost',
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(canvas.queryByRole('button', { name: /ai/i })).not.toBeInTheDocument();
    await expect(canvas.queryByText(/ai active/i)).not.toBeInTheDocument();
  },
};
