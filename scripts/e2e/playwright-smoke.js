#!/usr/bin/env node
"use strict";

const fs = require("fs/promises");
const path = require("path");
const { chromium } = require("playwright");

const BASE_URL = (process.env.BASE_URL || "https://clbcalls.ngrok.app").replace(/\/$/, "");
const HEALTH_URL = process.env.HEALTH_URL || `${BASE_URL}/health`;
const OUTPUT_DIR = process.env.SMOKE_OUTPUT_DIR || "tmp/playwright-smoke";
const ATTEMPTS = Number(process.env.SMOKE_ATTEMPTS || "3");
const NAV_TIMEOUT_MS = Number(process.env.SMOKE_NAV_TIMEOUT_MS || "30000");
const HEALTH_WAIT_TIMEOUT_MS = Number(process.env.SMOKE_HEALTH_TIMEOUT_MS || "120000");
const HEALTH_POLL_INTERVAL_MS = Number(process.env.SMOKE_HEALTH_POLL_MS || "5000");

const CONSOLE_ERROR_IGNORE_PATTERNS = [
  "favicon.ico",
  "unchecked runtime.lasterror",
  "lockdown-install.js",
  "inject.bundle.js",
];

async function ensureDir(dir) {
  await fs.mkdir(dir, { recursive: true });
}

async function saveJson(filePath, data) {
  await fs.writeFile(filePath, JSON.stringify(data, null, 2), "utf8");
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function isIgnoredConsoleError(line) {
  const normalized = line.toLowerCase();
  return CONSOLE_ERROR_IGNORE_PATTERNS.some((pattern) => normalized.includes(pattern));
}

async function waitForHealth(outputPath) {
  const startedAt = Date.now();
  let lastError = null;

  while (Date.now() - startedAt < HEALTH_WAIT_TIMEOUT_MS) {
    try {
      const response = await fetch(HEALTH_URL, {
        method: "GET",
        redirect: "follow",
        signal: AbortSignal.timeout(10000),
      });

      const body = await response.text();
      if (response.ok && body.toLowerCase().includes("ok")) {
        await saveJson(path.join(outputPath, "health.json"), {
          status: "ok",
          checkedAt: new Date().toISOString(),
          healthUrl: HEALTH_URL,
          httpStatus: response.status,
          body,
        });
        return;
      }

      lastError = `Health endpoint responded with ${response.status}: ${body}`;
    } catch (err) {
      lastError = err.message || String(err);
    }

    await sleep(HEALTH_POLL_INTERVAL_MS);
  }

  throw new Error(`Health check did not become ready in ${HEALTH_WAIT_TIMEOUT_MS}ms: ${lastError}`);
}

async function runAttempt(outputPath, attempt, totalAttempts) {
  const startedAt = new Date().toISOString();
  const baseOrigin = new URL(BASE_URL).origin;
  const runtimeErrors = [];
  const consoleErrors = [];
  const requestFailures = [];
  const serverErrors = [];

  const browser = await chromium.launch({
    headless: true,
    args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream"],
  });

  let context = null;
  let page = null;

  try {
    context = await browser.newContext({
      ignoreHTTPSErrors: false,
      viewport: { width: 1440, height: 900 },
    });
    await context.grantPermissions(["camera", "microphone"], {
      origin: baseOrigin,
    });

    page = await context.newPage();

    page.on("pageerror", (err) => {
      runtimeErrors.push({
        message: err.message || String(err),
        stack: err.stack || null,
      });
    });

    page.on("console", (msg) => {
      if (msg.type() === "error") {
        consoleErrors.push(msg.text());
      }
    });

    page.on("requestfailed", (req) => {
      const reqUrl = req.url();
      if (reqUrl.startsWith(baseOrigin)) {
        requestFailures.push({
          url: reqUrl,
          method: req.method(),
          failure: req.failure()?.errorText || "unknown",
        });
      }
    });

    page.on("response", (resp) => {
      const respUrl = resp.url();
      if (respUrl.startsWith(baseOrigin) && resp.status() >= 500) {
        serverErrors.push({
          url: respUrl,
          status: resp.status(),
          method: resp.request().method(),
        });
      }
    });

    const shot = async (name, fullPage = true) => {
      await page.screenshot({
        path: path.join(outputPath, `a${attempt}_${name}.png`),
        fullPage,
      });
    };

    await page.goto(`${BASE_URL}/`, {
      waitUntil: "networkidle",
      timeout: NAV_TIMEOUT_MS,
    });
    await shot("01_home");

    const topicInput = page.locator('input[name="room[topic]"]');
    await topicInput.waitFor({ timeout: NAV_TIMEOUT_MS });
    await topicInput.fill(`playwright-smoke-${Date.now()}`);
    await page.getByRole("button", { name: "Create Room" }).click();

    await page.waitForURL(/\/rooms\/room_[A-Za-z0-9]+/, { timeout: NAV_TIMEOUT_MS });
    const createdRoomUrl = new URL(page.url());
    const roomPath = createdRoomUrl.pathname;
    const hostSecret = createdRoomUrl.searchParams.get("hs");
    if (createdRoomUrl.searchParams.get("join") !== "1") {
      throw new Error(`Expected create redirect to include join=1, got URL: ${createdRoomUrl.toString()}`);
    }

    // Landing regression check: open room URL without join=1.
    const landingSearch = hostSecret ? `?hs=${encodeURIComponent(hostSecret)}` : "";
    await page.goto(`${BASE_URL}${roomPath}${landingSearch}`, {
      waitUntil: "networkidle",
      timeout: NAV_TIMEOUT_MS,
    });
    await page.getByRole("heading", { name: /video call|playwright-smoke/i }).first().waitFor({ timeout: NAV_TIMEOUT_MS });
    await page.getByRole("link", { name: "Join Call" }).waitFor({ timeout: NAV_TIMEOUT_MS });
    await shot("02_landing");

    await page.getByRole("link", { name: "Join Call" }).click();
    await page.waitForURL(/\/rooms\/room_[A-Za-z0-9]+.*join=1/, { timeout: NAV_TIMEOUT_MS });
    await page.waitForSelector("#livekit-root", { timeout: NAV_TIMEOUT_MS });

    await page.locator("#name").waitFor({ timeout: NAV_TIMEOUT_MS });
    await shot("03_join_flow");
    await page.fill("#name", "Playwright Smoke");
    await page.getByRole("button", { name: "Join Room" }).click();

    const tokenResponse = await page.waitForResponse(
      (resp) =>
        resp.url().includes("/api/rooms/") &&
        resp.url().includes("/token") &&
        resp.request().method() === "POST",
      { timeout: NAV_TIMEOUT_MS }
    );
    if (!tokenResponse.ok()) {
      throw new Error(`Token endpoint failed with status ${tokenResponse.status()}`);
    }

    await page.waitForTimeout(5000);
    await shot("04_room_active");

    // Host flow must expose AI control in control bar.
    const aiControl = page.locator(
      'button:has-text("AI Off"), button:has-text("AI On"), button:has-text("AI ...")'
    );
    await aiControl.first().waitFor({ timeout: NAV_TIMEOUT_MS });

    const bodyText = await page.locator("body").innerText();
    if (bodyText.includes("Something went wrong")) {
      throw new Error("ErrorBoundary fallback is rendered on room page");
    }
    if (bodyText.includes("Cannot read properties of undefined")) {
      throw new Error("Detected undefined-property crash text in rendered page");
    }

    // Storybook static build check
    await page.goto(`${BASE_URL}/storybook/index.html`, {
      waitUntil: "domcontentloaded",
      timeout: NAV_TIMEOUT_MS,
    });
    await shot("05_storybook_index");

    const sbTitle = await page.title();
    if (!sbTitle || sbTitle.includes("404") || sbTitle.includes("Not Found")) {
      throw new Error(`Storybook not accessible: page title="${sbTitle}"`);
    }

    const badConsoleErrors = consoleErrors.filter((line) => !isIgnoredConsoleError(line));
    if (
      runtimeErrors.length > 0 ||
      badConsoleErrors.length > 0 ||
      requestFailures.length > 0 ||
      serverErrors.length > 0
    ) {
      throw new Error("Smoke detected frontend/runtime/network errors");
    }

    return {
      status: "ok",
      attempt,
      totalAttempts,
      startedAt,
      finishedAt: new Date().toISOString(),
      baseUrl: BASE_URL,
      runtimeErrorCount: runtimeErrors.length,
      consoleErrorCount: consoleErrors.length,
      requestFailureCount: requestFailures.length,
      serverErrorCount: serverErrors.length,
    };
  } catch (err) {
    if (page) {
      await page.screenshot({
        path: path.join(outputPath, `a${attempt}_99_failure.png`),
        fullPage: true,
      }).catch(() => {});
    }

    const details = {
      status: "failed",
      attempt,
      totalAttempts,
      startedAt,
      finishedAt: new Date().toISOString(),
      baseUrl: BASE_URL,
      error: err.message || String(err),
      stack: err.stack || null,
      runtimeErrors,
      consoleErrors: consoleErrors.filter((line) => !isIgnoredConsoleError(line)),
      requestFailures,
      serverErrors,
    };
    await saveJson(path.join(outputPath, `attempt_${attempt}_errors.json`), details);
    throw err;
  } finally {
    if (context) {
      await context.close();
    }
    await browser.close();
  }
}

async function run() {
  const outputPath = path.resolve(OUTPUT_DIR);
  await ensureDir(outputPath);
  const startedAt = new Date().toISOString();
  await waitForHealth(outputPath);

  let finalResult = null;
  let lastError = null;

  for (let attempt = 1; attempt <= ATTEMPTS; attempt += 1) {
    try {
      finalResult = await runAttempt(outputPath, attempt, ATTEMPTS);
      break;
    } catch (err) {
      lastError = err;
      if (attempt < ATTEMPTS) {
        await sleep(3000);
      }
    }
  }

  if (!finalResult) {
    throw lastError || new Error("Playwright smoke failed without explicit error");
  }

  await saveJson(path.join(outputPath, "result.json"), {
    ...finalResult,
    startedAt,
    finishedAt: new Date().toISOString(),
    healthUrl: HEALTH_URL,
  });
}

run().catch(async (err) => {
  const outputPath = path.resolve(OUTPUT_DIR);
  await ensureDir(outputPath);
  await saveJson(path.join(outputPath, "fatal.json"), {
    status: "failed",
    error: err.message || String(err),
    stack: err.stack || null,
    finishedAt: new Date().toISOString(),
    baseUrl: BASE_URL,
  });
  console.error(err);
  process.exit(1);
});
