import React from 'react';
import '../app/assets/stylesheets/application.tailwind.css';
import '@livekit/components-styles';
import { applyLiveKitScenario } from './mocks/scenarios';

function LiveKitScenarioShell({ scenarioName, children }) {
  React.useEffect(() => {
    applyLiveKitScenario(scenarioName);
  }, [scenarioName]);

  return (
    <div className="min-h-screen bg-gray-900 text-white p-6">
      {children}
    </div>
  );
}

const withLiveKitScenario = (Story, context) => {
  const scenarioName = context.globals.livekitScenario || 'connectedHost';

  return (
    <LiveKitScenarioShell scenarioName={scenarioName}>
      <Story />
    </LiveKitScenarioShell>
  );
};

const preview = {
  parameters: {
    controls: {
      matchers: {
        color: /(background|color)$/i,
        date: /Date$/i,
      },
    },
    layout: 'fullscreen',
  },
  initialGlobals: {
    livekitScenario: 'connectedHost',
  },
  globalTypes: {
    livekitScenario: {
      name: 'LiveKit scenario',
      description: 'Mocked LiveKit room state for stories',
      toolbar: {
        icon: 'transfer',
        items: [
          { value: 'connectedHost', title: 'Connected host' },
          { value: 'connectedGuest', title: 'Connected guest' },
          { value: 'connecting', title: 'Connecting' },
          { value: 'reconnecting', title: 'Reconnecting' },
          { value: 'error', title: 'Error' },
          { value: 'disconnected', title: 'Disconnected' },
        ],
      },
    },
  },
  decorators: [withLiveKitScenario],
};

export default preview;
