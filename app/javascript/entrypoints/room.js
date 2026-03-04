import React from 'react';
import { createRoot } from 'react-dom/client';
// Global CSS for LiveKit components (side-effect import for styling)
import '@livekit/components-styles';
import RoomApp from '../components/RoomApp';
import ErrorBoundary from '../components/ErrorBoundary';

// Store React root reference for cleanup on Turbo navigation
// This prevents memory leaks when Turbo replaces the body
let currentRoot = null;
// Track if event listeners are already registered to prevent accumulation
let eventListenersRegistered = false;

function ErrorDisplay({ message }) {
  return (
    <div style={{
      display: 'flex',
      flexDirection: 'column',
      alignItems: 'center',
      justifyContent: 'center',
      minHeight: '100vh',
      backgroundColor: '#1a1a1a',
      color: '#ff6b6b',
      fontFamily: 'system-ui, -apple-system, sans-serif',
      padding: '2rem'
    }}>
      <h1 style={{ fontSize: '1.5rem', marginBottom: '1rem' }}>
        Unable to load video room
      </h1>
      <p style={{ color: '#888', fontSize: '0.875rem', textAlign: 'center' }}>
        {message}
      </p>
      <button
        onClick={() => window.location.reload()}
        style={{
          marginTop: '1.5rem',
          padding: '0.75rem 1.5rem',
          backgroundColor: '#3b82f6',
          color: '#fff',
          border: 'none',
          borderRadius: '0.375rem',
          cursor: 'pointer',
          fontSize: '1rem'
        }}
      >
        Retry
      </button>
    </div>
  );
}

// Cleanup previous React root to prevent memory leaks on Turbo navigation
function cleanupPreviousRoot() {
  const container = document.getElementById('livekit-root');

  if (currentRoot) {
    // Store reference and clear immediately to prevent stale references
    // if unmount throws an unexpected error
    const rootToUnmount = currentRoot;
    currentRoot = null;

    try {
      rootToUnmount.unmount();
    } catch (e) {
      // Log all unmount errors but don't re-throw to prevent Turbo navigation breakage
      // React unmount errors are usually non-critical (component already unmounted, etc.)
      // Re-throwing would propagate to Turbo and potentially break page transitions
      console.warn('[room.js] Error during React root unmount:', e);

      // HIGH FIX: Force cleanup of orphaned React fibers after unmount error
      // If unmount throws, container may have orphaned React fiber nodes
      // Next createRoot() will throw "Hydration error" when it finds existing fibers
      // Solution: Force clear container innerHTML to remove all React markers
      if (container) {
        container.innerHTML = '';
        console.warn('[room.js] Forced container cleanup after unmount error');
      }
    }
  }

  // ALWAYS clear initialized flag, even if container is gone from DOM
  // This prevents Turbo cache pollution: if Turbo removes container before
  // turbo:before-render fires, flag stays in cached DOM snapshot
  // On back navigation, cached DOM restores with initialized='true' but currentRoot=null
  // Solution: also check and clear in initRoom() before early return
  if (container) {
    delete container.dataset.initialized;
  }
}

function initRoom() {
  const container = document.getElementById('livekit-root');
  if (!container) {
    // Not on room page, cleanup any existing root and skip
    cleanupPreviousRoot();
    return;
  }

  // Prevent double initialization on the same container
  // CRITICAL FIX: Also check currentRoot to handle Turbo cache resurrection
  // Scenario: Turbo caches DOM with initialized='true', but currentRoot=null after cleanup
  // Without this check: blank screen on back navigation (React never mounts)
  if (container.dataset.initialized === 'true' && currentRoot !== null) {
    return;
  }

  // Cleanup previous root before creating new one (Turbo navigation case)
  try {
    cleanupPreviousRoot();
  } catch (cleanupErr) {
    console.error('[room.js] Cleanup failed, continuing with initialization:', cleanupErr);
  }

  container.dataset.initialized = 'true';

  const roomName = container.dataset.roomName;
  const wsUrl = container.dataset.wsUrl;
  const tokenUrl = container.dataset.tokenUrl;
  const hostSecret = new URLSearchParams(window.location.search).get('hs') || null;

  let root;
  try {
    root = createRoot(container);
    currentRoot = root; // Store reference for cleanup

    if (!roomName || !wsUrl || !tokenUrl) {
      console.error('[room.js] Missing required data attributes:', { roomName, wsUrl, tokenUrl });
      root.render(<ErrorDisplay message="Missing room configuration. Please try refreshing the page." />);
      return;
    }

    root.render(
      <ErrorBoundary>
        <RoomApp
          roomName={roomName}
          wsUrl={wsUrl}
          tokenUrl={tokenUrl}
          hostSecret={hostSecret}
        />
      </ErrorBoundary>
    );
  } catch (error) {
    console.error('[room.js] Failed to initialize room:', error);

    // Cleanup React root if it was created before error
    if (root) {
      try {
        root.unmount();
      } catch (unmountErr) {
        console.warn('[room.js] Failed to unmount root after error:', unmountErr);
      }
    }

    // Clear currentRoot reference to prevent orphaned React root
    currentRoot = null;

    // Use textContent instead of innerHTML to prevent XSS
    // Clear container first, then build DOM safely
    container.textContent = '';
    const errorDiv = document.createElement('div');
    errorDiv.style.cssText = 'display: flex; flex-direction: column; align-items: center; justify-content: center; min-height: 100vh; background-color: #1a1a1a; color: #ff6b6b; font-family: system-ui, sans-serif; padding: 2rem;';

    const heading = document.createElement('h1');
    heading.style.cssText = 'font-size: 1.5rem; margin-bottom: 1rem;';
    heading.textContent = 'Unable to load video room';

    const message = document.createElement('p');
    message.style.cssText = 'color: #888; font-size: 0.875rem;';
    message.textContent = 'An unexpected error occurred. Please refresh the page.';

    errorDiv.appendChild(heading);
    errorDiv.appendChild(message);
    container.appendChild(errorDiv);
  }
}

// HIGH FIX: Removed dead Turbo event listeners (CLB-T010 review pass 4)
// show.html.erb:6 sets <meta name="turbo-visit-control" content="reload"> which forces
// full page reload on ALL navigation FROM this page. Turbo does NOT intercept links,
// so turbo:before-render and turbo:load events NEVER fire.
// Full page reload automatically unmounts React (new page = new DOM = old root gone).
// No manual cleanup needed.

// With defer attribute, script always executes after DOM parsing completes.
// document.readyState will be 'interactive' or 'complete', never 'loading'.
initRoom();
