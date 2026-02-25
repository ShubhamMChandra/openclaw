#!/usr/bin/env node
// Claude Code Host Bridge — runs on macOS host, exposes claude -p over HTTP
// for the Docker container's deepwork agent to call via host.docker.internal.
// Zero npm dependencies: node:http, node:child_process, node:fs, node:path only.

const http = require("node:http");
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

// --- Config ---
const PORT = 18791;
const HOST = "127.0.0.1";
const CLAUDE_BIN = "/opt/homebrew/bin/claude";
const AUTH_TOKEN = process.env.CLAUDE_BRIDGE_TOKEN || "";
const DAILY_CAP = 20;
const DEFAULT_TIMEOUT_SEC = 300;
const MAX_TIMEOUT_SEC = 600;
const DEFAULT_MODEL = "sonnet";
const DEFAULT_MAX_BUDGET = 1;
const TZ = "America/Chicago";
const OPEN_HOUR = 22; // 10 PM CT — prompts accepted from here
const MAX_RETRIES_ON_RATE_LIMIT = 1; // retry once after waiting for midnight

const DATA_DIR = path.join(process.env.HOME || "/Users/shubhamc", ".openclaw", "bridge");
const USAGE_FILE = path.join(DATA_DIR, "usage.json");
const LOG_FILE = path.join(DATA_DIR, "bridge.log");

// --- Ensure data dir ---
fs.mkdirSync(DATA_DIR, { recursive: true });

// --- Logging (NDJSON) ---
function log(obj) {
  const entry = { ts: new Date().toISOString(), ...obj };
  fs.appendFileSync(LOG_FILE, JSON.stringify(entry) + "\n");
}

// --- Usage tracking ---
function todayKey() {
  return new Date().toISOString().slice(0, 10);
}

function loadUsage() {
  try {
    return JSON.parse(fs.readFileSync(USAGE_FILE, "utf8"));
  } catch {
    return {};
  }
}

function saveUsage(data) {
  fs.writeFileSync(USAGE_FILE, JSON.stringify(data, null, 2));
}

function getDailyCount() {
  const usage = loadUsage();
  return usage[todayKey()] || 0;
}

function incrementDailyCount() {
  const usage = loadUsage();
  const key = todayKey();
  usage[key] = (usage[key] || 0) + 1;
  // Prune old days (keep last 7)
  const keys = Object.keys(usage).toSorted().slice(-7);
  const pruned = {};
  for (const k of keys) {
    pruned[k] = usage[k];
  }
  saveUsage(pruned);
  return pruned[key];
}

// --- Time gate: only accept prompts during off-hours (10 PM – 12 PM CT next day) ---
function nowInTZ() {
  return new Date(new Date().toLocaleString("en-US", { timeZone: TZ }));
}

function isOffHours() {
  const h = nowInTZ().getHours();
  // Open from 10 PM (22) through midnight and all morning until noon (12)
  return h >= OPEN_HOUR || h < 12;
}

function msUntilMidnightCT() {
  const now = nowInTZ();
  const midnight = new Date(now);
  midnight.setDate(midnight.getDate() + 1);
  midnight.setHours(0, 0, 10, 0); // 10s past midnight for safety
  return midnight - now;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// --- Serial execution lock ---
let busy = false;

// --- HTTP helpers ---
function sendJson(res, status, body) {
  res.writeHead(status, { "Content-Type": "application/json" });
  res.end(JSON.stringify(body));
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString()));
      } catch {
        reject(new Error("Invalid JSON body"));
      }
    });
    req.on("error", reject);
  });
}

function checkAuth(req) {
  if (!AUTH_TOKEN) {
    return true;
  } // no token configured = no auth
  const header = req.headers["authorization"] || "";
  return header === `Bearer ${AUTH_TOKEN}`;
}

// --- Health endpoint ---
function handleHealth(res) {
  const offHours = isOffHours();
  const ctHour = nowInTZ().getHours();
  sendJson(res, 200, {
    status: "ok",
    uptime: Math.floor(process.uptime()),
    dailyUsage: getDailyCount(),
    dailyCap: DAILY_CAP,
    busy,
    offHours,
    ctHour,
    gate: offHours ? "open" : `closed until ${OPEN_HOUR}:00 CT`,
  });
}

// --- Rate limit detection ---
function isRateLimited(result) {
  const combined = result.stdout + result.stderr;
  return result.exitCode !== 0 && /hit your limit|rate.?limit|resets?\s+\d/i.test(combined);
}

// --- Prompt endpoint ---
async function handlePrompt(req, res) {
  if (!checkAuth(req)) {
    return sendJson(res, 401, { error: "unauthorized" });
  }

  // Time gate: only accept prompts during off-hours (10 PM – noon CT)
  if (!isOffHours()) {
    const ctHour = nowInTZ().getHours();
    return sendJson(res, 429, {
      error: "time_gate",
      message: `Bridge only accepts prompts ${OPEN_HOUR}:00 PM – 12:00 PM CT. Current CT hour: ${ctHour}.`,
      ctHour,
      opensAt: `${OPEN_HOUR}:00 CT`,
    });
  }

  if (busy) {
    return sendJson(res, 429, {
      error: "busy",
      message: "Another prompt is running. Try again later.",
    });
  }

  const dailyCount = getDailyCount();
  if (dailyCount >= DAILY_CAP) {
    return sendJson(res, 429, {
      error: "daily_cap",
      message: `Daily cap reached (${DAILY_CAP}).`,
      dailyUsage: dailyCount,
    });
  }

  let body;
  try {
    body = await readBody(req);
  } catch (e) {
    return sendJson(res, 400, { error: "bad_request", message: e.message });
  }

  const { prompt, model, maxBudget, timeout, label } = body || {};
  if (!prompt || typeof prompt !== "string") {
    return sendJson(res, 400, {
      error: "bad_request",
      message: 'Missing or invalid "prompt" field.',
    });
  }

  const useModel = model || DEFAULT_MODEL;
  const useBudget = Math.min(Math.max(Number(maxBudget) || DEFAULT_MAX_BUDGET, 0.01), 5);
  const useTimeout = Math.min(
    Math.max(Number(timeout) || DEFAULT_TIMEOUT_SEC, 10),
    MAX_TIMEOUT_SEC,
  );

  busy = true;
  const startTime = Date.now();
  const reqLabel = label || "unlabeled";

  log({
    event: "prompt_start",
    label: reqLabel,
    model: useModel,
    budget: useBudget,
    timeout: useTimeout,
  });

  const args = ["-p", prompt, "--output-format", "text", "--model", useModel];

  try {
    let result = await runClaude(args, useTimeout);

    // If rate-limited, wait for midnight CT reset and retry once
    if (isRateLimited(result) && MAX_RETRIES_ON_RATE_LIMIT > 0) {
      const waitMs = msUntilMidnightCT();
      log({ event: "rate_limited", label: reqLabel, waitMs, retrying: true });

      if (waitMs > 0 && waitMs < 4 * 3600 * 1000) {
        // Only wait if midnight is less than 4 hours away (sanity bound)
        await sleep(waitMs);
        log({ event: "retry_after_midnight", label: reqLabel });
        result = await runClaude(args, useTimeout);
      }
    }

    const durationSec = ((Date.now() - startTime) / 1000).toFixed(1);
    const newCount = incrementDailyCount();

    log({
      event: "prompt_done",
      label: reqLabel,
      exitCode: result.exitCode,
      durationSec,
      dailyUsage: newCount,
    });

    // Still rate-limited after retry
    if (isRateLimited(result)) {
      sendJson(res, 429, {
        error: "claude_rate_limit",
        message: "Claude Max rate limit hit and retry failed. Will work next off-hours window.",
        output: result.stdout.trim(),
        exitCode: result.exitCode,
        dailyUsage: newCount,
      });
      // Auth errors
    } else if (
      result.exitCode !== 0 &&
      /auth|login|token|credential|keychain/i.test(result.stderr)
    ) {
      sendJson(res, 503, {
        error: "claude_auth",
        message:
          "Claude authentication expired. Run `claude` interactively on the host to re-auth.",
        exitCode: result.exitCode,
        dailyUsage: newCount,
      });
    } else {
      sendJson(res, 200, {
        output: result.stdout.trim(),
        exitCode: result.exitCode,
        durationSec: parseFloat(durationSec),
        dailyUsage: newCount,
      });
    }
  } catch (err) {
    const durationSec = ((Date.now() - startTime) / 1000).toFixed(1);
    log({ event: "prompt_error", label: reqLabel, error: err.message, durationSec });

    if (err.message === "timeout") {
      sendJson(res, 504, { error: "timeout", message: `Prompt timed out after ${useTimeout}s.` });
    } else {
      sendJson(res, 500, { error: "internal", message: err.message });
    }
  } finally {
    busy = false;
  }
}

function runClaude(args, timeoutSec) {
  return new Promise((resolve, reject) => {
    const child = spawn(CLAUDE_BIN, args, {
      env: { ...process.env, NO_COLOR: "1" },
      stdio: ["ignore", "pipe", "pipe"],
      timeout: timeoutSec * 1000,
    });

    const stdoutChunks = [];
    const stderrChunks = [];

    child.stdout.on("data", (c) => stdoutChunks.push(c));
    child.stderr.on("data", (c) => stderrChunks.push(c));

    const timer = setTimeout(() => {
      child.kill("SIGTERM");
      setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {}
      }, 5000);
      reject(new Error("timeout"));
    }, timeoutSec * 1000);

    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({
        stdout: Buffer.concat(stdoutChunks).toString(),
        stderr: Buffer.concat(stderrChunks).toString(),
        exitCode: code ?? 1,
      });
    });

    child.on("error", (err) => {
      clearTimeout(timer);
      reject(err);
    });
  });
}

// --- Server ---
const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${HOST}:${PORT}`);

  if (req.method === "GET" && url.pathname === "/health") {
    return handleHealth(res);
  }

  if (req.method === "POST" && url.pathname === "/prompt") {
    return handlePrompt(req, res);
  }

  sendJson(res, 404, { error: "not_found" });
});

server.listen(PORT, HOST, () => {
  log({ event: "server_start", port: PORT, host: HOST, pid: process.pid });
  console.log(`Claude bridge listening on ${HOST}:${PORT}`);
});

process.on("SIGTERM", () => {
  log({ event: "server_stop", reason: "SIGTERM" });
  server.close(() => process.exit(0));
});

process.on("SIGINT", () => {
  log({ event: "server_stop", reason: "SIGINT" });
  server.close(() => process.exit(0));
});
