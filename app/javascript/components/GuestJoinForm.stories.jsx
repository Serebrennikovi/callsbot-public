import React from 'react';
import { expect, userEvent, within } from '@storybook/test';
import GuestJoinForm from './GuestJoinForm';

const meta = {
  title: 'Room UI/Base/GuestJoinForm',
  component: GuestJoinForm,
  args: {
    onJoin: async () => {},
  },
};

export default meta;

export const Idle = {};

export const ValidationError = {
  name: 'Validation Error',
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    const nameInput = canvas.getByLabelText(/your name/i);
    const joinButton = canvas.getByRole('button', { name: /join room/i });

    await userEvent.type(nameInput, '###');
    await userEvent.click(joinButton);

    await expect(
      canvas.getByText(/name can only contain letters, numbers, and spaces/i)
    ).toBeInTheDocument();
  },
};

export const SubmittingState = {
  name: 'Submitting State',
  args: {
    onJoin: () => new Promise(() => {}),
  },
  play: async ({ canvasElement }) => {
    const canvas = within(canvasElement);
    const nameInput = canvas.getByLabelText(/your name/i);
    const joinButton = canvas.getByRole('button', { name: /join room/i });

    await userEvent.type(nameInput, 'Alice');
    await userEvent.click(joinButton);

    await expect(canvas.getByRole('button', { name: /connecting/i })).toBeInTheDocument();
  },
};
