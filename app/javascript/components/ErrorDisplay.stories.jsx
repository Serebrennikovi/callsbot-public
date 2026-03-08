import React from 'react';
import { fn } from '@storybook/test';
import ErrorDisplay from './ErrorDisplay';

const meta = {
  title: 'Room UI/Base/ErrorDisplay',
  component: ErrorDisplay,
  args: {
    message: 'Unable to connect to the room. Please check your connection and try again.',
    onRetry: fn(),
  },
};

export default meta;

export const Default = {};

export const DetailedServerError = {
  name: 'Detailed Server Error',
  args: {
    message:
      'LiveKit token request failed (503 Service Unavailable). Retry in a few seconds or contact support if the issue persists.',
  },
};
