#!/usr/bin/env node
"use strict";

const fs = require("fs/promises");
const path = require("path");
const { chromium } = require("playwright");

const BASE_URL = (process.env.BASE_URL || "https://clbcalls.ngrok.app").replace(/\/$/, "");
const OUTPUT_DIR = process.env.AI_TOGGLE_OUTPUT_DIR || "tmp/playwright-ai-toggle";
const NAV_TIMEOUT_MS = Number(process.env.AI_TOGGLE_NAV_TIMEOUT_MS || "30000");
const ACK_TIMEOUT_MS = Number(process.env.AI_TOGGLE_ACK_TIMEOUT_MS || "10000");
const PRECLICK_WAIT_MS = Number(process.env.AI_TOGGLE_PRECLICK_WAIT_MS || "0");

async function ensureDir(dir) {
  await fs.mkdir(dir, { recursive: true });
}

async function saveJson(filePath, data) {
  await fs.writeFile(filePath, JSON.stringify(data, null, 2), "utf8");
}

function nowIso() {
  return new Date().toISOString();
}

async function run() {
  const outputPath = path.resolve(OUTPUT_DIR);
  await ensureDir(outputPath);

  const result = {
    startedAt: nowIso(),
    baseUrl: BASE_URL,
    tokenResponse: null,
    aiToggle: {
      initialText: null,
      afterClickText: null,
      finalText: null,
      enabledBeforeClick: null,
      acknowledged: false,
      durationMs: null,
    },
    console: {
      errors: [],
      warnings: [],
    },
    requestFailures: [],
    pageErrors: [],
  };

  const browser = await chromium.launch({
    headless: true,
    args: ["--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream"],
  });

  let context;
  let page;
  try {
    const baseOrigin = new URL(BASE_URL).origin;
    context = await browser.newContext({
      viewport: { width: 1440, height: 900 },
    });
    await context.grantPermissions(["camera", "microphone"], { origin: baseOrigin });
    page = await context.newPage();

    page.on("pageerror", (err) => {
      result.pageErrors.push(err.message || String(err));
    });
    page.on("console", (msg) => {
      if (msg.type() === "error") {
        result.console.errors.push(msg.text());
      }
      if (msg.type() === "warning") {
        result.console.warnings.push(msg.text());
      }
    });
    page.on("requestfailed", (req) => {
      result.requestFailures.push({
        url: req.url(),
        method: req.method(),
        failure: req.failure()?.errorText || "unknown",
      });
    });

    await page.goto(`${BASE_URL}/`, { waitUntil: "domcontentloaded", timeout: NAV_TIMEOUT_MS });
    await page.screenshot({ path: path.join(outputPath, "01_home.png"), fullPage: true });

    const topicInput = page.locator('input[name="room[topic]"]');
    await topicInput.waitFor({ timeout: NAV_TIMEOUT_MS });
    await topicInput.fill(`playwright-ai-toggle-${Date.now()}`);
    await page.getByRole("button", { name: "Create Room" }).click();

    await page.waitForURL(/\/rooms\/room_[A-Za-z0-9]+/, { timeout: NAV_TIMEOUT_MS });
    await page.waitForSelector("#livekit-root", { timeout: NAV_TIMEOUT_MS });
    await page.screenshot({ path: path.join(outputPath, "02_room_created.png"), fullPage: true });

    await page.locator("#name").waitFor({ timeout: NAV_TIMEOUT_MS });
    await page.fill("#name", "Playwright AI Toggle");
    await page.getByRole("button", { name: "Join Room" }).click();

    const tokenResponse = await page.waitForResponse(
      (resp) =>
        resp.url().includes("/api/rooms/") &&
        resp.url().includes("/token") &&
        resp.request().method() === "POST",
      { timeout: NAV_TIMEOUT_MS }
    );
    const tokenJson = await tokenResponse.json();
    result.tokenResponse = {
      status: tokenResponse.status(),
      is_host: tokenJson.is_host,
      ai_enabled: tokenJson.ai_enabled,
      room_name: tokenJson.room_name,
      participant_name: tokenJson.participant_name,
    };

    const aiControl = page.locator(
      'button:has-text("AI Off"), button:has-text("AI On"), button:has-text("AI ...")'
    ).first();
    await aiControl.waitFor({ timeout: NAV_TIMEOUT_MS });
    result.aiToggle.initialText = (await aiControl.innerText()).trim();
    await page.waitForFunction(
      () => {
        const btn = [...document.querySelectorAll("button")].find((el) => {
          const txt = (el.textContent || "").trim();
          return txt === "AI Off" || txt === "AI On" || txt === "AI ...";
        });
        return !!btn && !btn.disabled;
      },
      { timeout: NAV_TIMEOUT_MS }
    );
    if (PRECLICK_WAIT_MS > 0) {
      await page.waitForTimeout(PRECLICK_WAIT_MS);
    }
    result.aiToggle.enabledBeforeClick = await aiControl.isEnabled();

    const clickStarted = Date.now();
    await aiControl.click();
    await page.waitForTimeout(700);
    result.aiToggle.afterClickText = (await aiControl.innerText()).trim();

    try {
      await page.waitForFunction(
        () => {
          const btn = [...document.querySelectorAll("button")].find((el) => {
            const txt = (el.textContent || "").trim();
            return txt === "AI Off" || txt === "AI On" || txt === "AI ...";
          });
          return !!btn && (btn.textContent || "").trim() === "AI On";
        },
        { timeout: ACK_TIMEOUT_MS }
      );
      result.aiToggle.acknowledged = true;
    } catch {
      result.aiToggle.acknowledged = false;
    }

    result.aiToggle.durationMs = Date.now() - clickStarted;
    result.aiToggle.finalText = (await aiControl.innerText()).trim();

    await page.waitForTimeout(1000);
    await page.screenshot({ path: path.join(outputPath, "03_after_toggle.png"), fullPage: true });
    result.finishedAt = nowIso();
    result.status = "ok";
    await saveJson(path.join(outputPath, "result.json"), result);
  } catch (err) {
    if (page) {
      await page
        .screenshot({ path: path.join(outputPath, "99_failure.png"), fullPage: true })
        .catch(() => {});
    }
    result.finishedAt = nowIso();
    result.status = "failed";
    result.error = err.message || String(err);
    result.stack = err.stack || null;
    await saveJson(path.join(outputPath, "result.json"), result);
    throw err;
  } finally {
    if (context) {
      await context.close();
    }
    await browser.close();
  }
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
