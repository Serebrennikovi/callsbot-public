const path = require('path');

module.exports = {
  stories: [
    './stories/**/*.stories.@(js|jsx|ts|tsx)',
    '../app/javascript/**/*.stories.@(js|jsx|ts|tsx)',
  ],
  addons: [
    '@storybook/addon-essentials',
    '@storybook/addon-interactions',
  ],
  framework: {
    name: '@storybook/react-vite',
    options: {},
  },
  core: {
    disableTelemetry: true,
  },
  async viteFinal(config) {
    const plugins = Array.isArray(config.plugins)
      ? config.plugins
      : [];
    const storybookAliases = [
      {
        find: '@livekit/components-react',
        replacement: path.resolve(__dirname, './mocks/livekit-components-react.jsx'),
      },
      {
        find: 'livekit-client',
        replacement: path.resolve(__dirname, './mocks/livekit-client.js'),
      },
    ];
    const currentAlias = config.resolve?.alias;
    const alias = Array.isArray(currentAlias)
      ? [...currentAlias, ...storybookAliases]
      : {
          ...(currentAlias || {}),
          '@livekit/components-react': path.resolve(__dirname, './mocks/livekit-components-react.jsx'),
          'livekit-client': path.resolve(__dirname, './mocks/livekit-client.js'),
        };

    const { default: tailwindcss } = await import('@tailwindcss/vite');

    return {
      ...config,
      plugins: [...plugins, tailwindcss()],
      resolve: {
        ...config.resolve,
        alias,
      },
    };
  },
};
