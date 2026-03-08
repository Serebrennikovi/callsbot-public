import React from 'react';
import { fn } from '@storybook/test';
import LeaveActionDialog from './LeaveActionDialog';

const meta = {
  title: 'Room UI/Base/LeaveActionDialog',
  component: LeaveActionDialog,
  args: {
    open: true,
    isLeaving: false,
    isEnding: false,
    errorMessage: null,
    onCancel: fn(),
    onLeaveOnlyMe: fn(),
    onEndForEveryone: fn(),
  },
};

export default meta;

export const Default = {};

export const ErrorState = {
  name: 'Error State',
  args: {
    errorMessage: 'Unable to end the room right now. Please try again.',
  },
};

export const LeavingOnlyMeInProgress = {
  name: 'Leaving Only Me (In Progress)',
  args: {
    isLeaving: true,
  },
};

export const EndingForEveryoneInProgress = {
  name: 'Ending For Everyone (In Progress)',
  args: {
    isEnding: true,
  },
};
