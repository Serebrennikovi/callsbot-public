import React from 'react';
import { expect, within } from '@storybook/test';
import ErrorBoundary from './ErrorBoundary';
import { withStaticMockedFetch } from '../../../.storybook/decorators/withMockedFetch.jsx';

function HealthyChild() {
  return (
    <div className="min-h-[220px] bg-gray-800 border border-gray-700 rounded-lg p-6 text-white">
      Child component rendered successfully.
    </div>
  );
}

function CrashingChild() {
  throw new Error('Storybook runtime crash');
}

const meta = {
  title: 'Room UI/LiveKit/ErrorBoundary',
  component: ErrorBoundary,
  decorators: [
    withStaticMockedFetch(async () => ({
      ok: true,
      status: 204,
      json: async () => ({}),
      text: async () => '',
    })),
  ],
  parameters: {
    layout: 'fullscreen',
  },
  render: (args) => (
    <ErrorBoundary {...args}>
      <HealthyChild />
    </ErrorBoundary>
  ),
};

export default meta;

export const HealthyTree = {
  name: 'Healthy Child Tree',
  globals: {
    livekitScenario: 'connectedHost',
  },
};

export const RuntimeFallback = {
  name: 'Runtime Error Fallback',
  globals: {
    livekitScenario: 'connectedHost',
  },
  render: (args) => (
    <ErrorBoundary {...args}>
      <CrashingChild />
    </ErrorBoundary>
  ),
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);

    await expect(canvas.getByText(/something went wrong/i)).toBeInTheDocument();
    await expect(canvas.getByText(/storybook runtime crash/i)).toBeInTheDocument();
  },
};
