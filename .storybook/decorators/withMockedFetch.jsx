import React from 'react';

function FetchMockProvider({ handler, children }) {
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

  return children;
}

export function withMockedFetch(Story, context) {
  return (
    <FetchMockProvider handler={context.parameters?.fetchHandler}>
      <Story />
    </FetchMockProvider>
  );
}

export function withStaticMockedFetch(handler) {
  return function withStaticFetchDecorator(Story) {
    return (
      <FetchMockProvider handler={handler}>
        <Story />
      </FetchMockProvider>
    );
  };
}

export function createJsonResponse(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status,
    json: async () => body,
    text: async () => JSON.stringify(body),
  };
}
