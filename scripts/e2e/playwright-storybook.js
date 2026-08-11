// Playwright smoke test for Storybook — verifies every story renders without errors.
// Usage: node scripts/e2e/playwright-storybook.js
//
// Env vars:
//   STORYBOOK_URL      — base URL (default: http://localhost:6006)
//   SCREENSHOT_DIR     — output dir  (default: tmp/storybook-screenshots)

const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE_URL = process.env.STORYBOOK_URL || 'http://localhost:6006';
const SCREENSHOT_DIR = process.env.SCREENSHOT_DIR || 'tmp/storybook-screenshots';
const MEDIA_TOGGLE_STORY_CANDIDATES = [
  'room-ui-livekit-customcontrolbar--host-connected',
  'room-ui-livekit-custom-control-bar--host-connected',
];

// Stories that intentionally render nothing (blank by design)
const BLANK_BY_DESIGN = new Set([
  'room-ui-livekit-aivoicetoggle--guest-indicator-hidden',
  'room-ui-livekit-aivoicetoggle--ai-disabled-room',
]);

// Stories that trigger intentional errors (ErrorBoundary crash, etc.)
const ERROR_BY_DESIGN = new Set([
  'room-ui-livekit-errorboundary--runtime-fallback',
]);

function findMediaToggleStory(stories) {
  for (const candidate of MEDIA_TOGGLE_STORY_CANDIDATES) {
    if (stories.includes(candidate)) {
      return candidate;
    }
  }

  return stories.find((storyId) =>
    storyId.includes('customcontrolbar') && storyId.endsWith('--host-connected')
  );
}

async function waitForTitle(page, pattern, label) {
  const locator = page.getByTitle(pattern).first();
  try {
    await locator.waitFor({ state: 'visible', timeout: 5000 });
  } catch (err) {
    throw new Error(`Media toggle regression failed: expected ${label}`);
  }
  return locator;
}

async function clickAndExpectTitle(page, fromPattern, toPattern, controlName, nextState) {
  const button = await waitForTitle(page, fromPattern, `${controlName} before ${nextState}`);
  await button.click();
  await waitForTitle(page, toPattern, `${controlName} ${nextState}`);
}

async function runMediaToggleRegression(page) {
  await waitForTitle(page, /^Mute microphone$/i, 'microphone initially enabled');
  await clickAndExpectTitle(page, /^Mute microphone$/i, /^Unmute microphone$/i, 'microphone', 'disabled');
  await clickAndExpectTitle(page, /^Unmute microphone$/i, /^Mute microphone$/i, 'microphone', 'enabled again');
  await clickAndExpectTitle(page, /^Mute microphone$/i, /^Unmute microphone$/i, 'microphone', 'disabled again');

  await waitForTitle(page, /^Turn camera off$/i, 'camera initially enabled');
  await clickAndExpectTitle(page, /^Turn camera off$/i, /^Turn camera on$/i, 'camera', 'disabled');
  await clickAndExpectTitle(page, /^Turn camera on$/i, /^Turn camera off$/i, 'camera', 'enabled again');
  await clickAndExpectTitle(page, /^Turn camera off$/i, /^Turn camera on$/i, 'camera', 'disabled again');

  await waitForTitle(page, /^Share screen$/i, 'screen share initially disabled');
  await clickAndExpectTitle(page, /^Share screen$/i, /^Stop sharing screen$/i, 'screen share', 'enabled');
  await clickAndExpectTitle(page, /^Stop sharing screen$/i, /^Share screen$/i, 'screen share', 'disabled');
}

async function main() {
  // 1. Fetch story list from Storybook index
  const res = await fetch(`${BASE_URL}/index.json`);
  if (!res.ok) {
    console.error(`Failed to fetch index.json: ${res.status}`);
    process.exit(1);
  }
  const index = await res.json();
  const stories = Object.entries(index.entries || {})
    .filter(([, v]) => v.type === 'story')
    .map(([id]) => id);

  console.log(`Found ${stories.length} stories to test\n`);

  // 2. Prepare output dir
  fs.mkdirSync(SCREENSHOT_DIR, { recursive: true });

  // 3. Launch browser
  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1280, height: 720 } });

  const results = { passed: [], failed: [] };
  const mediaToggleStoryId = findMediaToggleStory(stories);

  if (!mediaToggleStoryId) {
    results.failed.push({
      storyId: 'media-toggle-regression',
      reason: 'Could not find CustomControlBar host-connected story',
    });
  } else {
    const page = await context.newPage();
    try {
      await page.goto(`${BASE_URL}/iframe.html?id=${mediaToggleStoryId}&viewMode=story`, {
        waitUntil: 'networkidle',
        timeout: 15000,
      });
      await runMediaToggleRegression(page);
      await page.screenshot({
        path: path.join(SCREENSHOT_DIR, 'media-toggle-regression.png'),
        fullPage: true,
      });
      results.passed.push('media-toggle-regression');
      console.log(`  PASS  media-toggle-regression (${mediaToggleStoryId})`);
    } catch (err) {
      results.failed.push({
        storyId: 'media-toggle-regression',
        reason: err.message,
      });
      await page.screenshot({
        path: path.join(SCREENSHOT_DIR, 'media-toggle-regression-failure.png'),
        fullPage: true,
      }).catch(() => {});
      console.log('  FAIL  media-toggle-regression');
      console.log(`        ${err.message.slice(0, 200)}`);
    } finally {
      await page.close();
    }
  }

  for (const storyId of stories) {
    const page = await context.newPage();
    const consoleErrors = [];

    page.on('console', (msg) => {
      if (msg.type() === 'error') consoleErrors.push(msg.text());
    });
    page.on('pageerror', (err) => {
      consoleErrors.push(err.message);
    });

    const iframeUrl = `${BASE_URL}/iframe.html?id=${storyId}&viewMode=story`;
    const useNetworkIdle = !ERROR_BY_DESIGN.has(storyId);
    try {
      await page.goto(iframeUrl, {
        waitUntil: useNetworkIdle ? 'networkidle' : 'domcontentloaded',
        timeout: useNetworkIdle ? 15000 : 30000,
      });
      if (!useNetworkIdle) await page.waitForTimeout(2000); // let error boundary settle

      // Check for Storybook error overlay
      const errorOverlay = await page.$('#error-message, .sb-errordisplay, [class*="error"]');
      const errorText = errorOverlay ? await errorOverlay.textContent() : null;

      // Filter: ignore our own ErrorDisplay/ErrorBoundary components which render errors on purpose
      const isErrorStory = storyId.includes('error') || storyId.includes('fallback');
      const hasRealError = errorText && !isErrorStory &&
        (errorText.includes('Unexpected') || errorText.includes('Cannot read') ||
         errorText.includes('is not defined') || errorText.includes('Module not found'));

      // Check for completely blank render (no content at all)
      const bodyText = await page.evaluate(() => document.body?.innerText?.trim() || '');
      const isBlank = bodyText.length === 0 && !BLANK_BY_DESIGN.has(storyId);

      // Filter console errors: ignore React DevTools, favicon, and expected mock warnings
      const realConsoleErrors = consoleErrors.filter(e =>
        !e.includes('DevTools') &&
        !e.includes('favicon') &&
        !e.includes('Download the React DevTools') &&
        !e.includes('ERR_CONNECTION_REFUSED') // mock fetch expected in some stories
      );

      const screenshotPath = path.join(SCREENSHOT_DIR, `${storyId}.png`);
      await page.screenshot({ path: screenshotPath, fullPage: true });

      if (hasRealError || isBlank) {
        const reason = hasRealError ? `Error overlay: ${errorText.slice(0, 200)}` : 'Blank render';
        results.failed.push({ storyId, reason });
        console.log(`  FAIL  ${storyId}`);
        console.log(`        ${reason}`);
      } else {
        results.passed.push(storyId);
        console.log(`  PASS  ${storyId}`);
      }

      if (realConsoleErrors.length > 0) {
        console.log(`        console errors: ${realConsoleErrors.length}`);
        for (const e of realConsoleErrors.slice(0, 3)) {
          console.log(`          - ${e.slice(0, 150)}`);
        }
      }
    } catch (err) {
      results.failed.push({ storyId, reason: err.message });
      console.log(`  FAIL  ${storyId}`);
      console.log(`        ${err.message.slice(0, 200)}`);
    } finally {
      await page.close();
    }
  }

  await browser.close();

  // 4. Summary
  console.log(`\n${'='.repeat(60)}`);
  const totalChecks = stories.length + 1;
  console.log(`Results: ${results.passed.length} passed, ${results.failed.length} failed out of ${totalChecks}`);
  console.log(`Screenshots: ${SCREENSHOT_DIR}/`);

  if (results.failed.length > 0) {
    console.log(`\nFailed stories:`);
    for (const f of results.failed) {
      console.log(`  - ${f.storyId}: ${f.reason.slice(0, 200)}`);
    }
    process.exit(1);
  }

  console.log('\nAll stories rendered successfully!');
}

main().catch((err) => {
  console.error('Fatal error:', err);
  process.exit(1);
});
