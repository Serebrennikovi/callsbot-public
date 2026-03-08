import React from 'react';

function InfrastructureCard() {
  return (
    <div className="max-w-xl mx-auto rounded-2xl border border-emerald-400/40 bg-gray-800/70 p-8 shadow-2xl">
      <h2 className="text-2xl font-bold text-emerald-300">CallsBot Storybook</h2>
      <p className="mt-3 text-gray-200">
        Tailwind 4 and Storybook 8 are connected. Use the "LiveKit scenario" toolbar to switch mock states.
      </p>
      <div className="mt-6 inline-flex items-center rounded-full bg-emerald-500/20 px-4 py-2 text-sm font-semibold text-emerald-200">
        Infrastructure ready
      </div>
    </div>
  );
}

export default {
  title: 'Infrastructure/Storybook Setup',
  component: InfrastructureCard,
};

export const Ready = {};
