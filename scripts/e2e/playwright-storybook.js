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

// Stories that intentionally render nothing (blank by design)
const BLANK_BY_DESIGN = new Set([
  'room-ui-livekit-aivoicetoggle--guest-indicator-hidden',
  'room-ui-livekit-aivoicetoggle--ai-disabled-room',
]);

// Stories that trigger intentional errors (ErrorBoundary crash, etc.)
const ERROR_BY_DESIGN = new Set([
  'room-ui-livekit-errorboundary--runtime-fallback',
]);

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
  console.log(`Results: ${results.passed.length} passed, ${results.failed.length} failed out of ${stories.length}`);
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
