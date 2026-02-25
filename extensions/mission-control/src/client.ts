// Mission Control HTTP client for Agent API and gateway RPC proxy.
// Uses built-in fetch (Node 22+). No external deps.

export type McClientConfig = {
  apiUrl: string;
  agentToken: string;
};

export type McResponse<T = unknown> =
  | { ok: true; data: T; status: number }
  | { ok: false; error: string; status: number };

function buildConfig(): McClientConfig {
  const apiUrl = process.env.MC_API_URL ?? "http://localhost:8000";
  const agentToken = process.env.MC_AGENT_TOKEN ?? "";
  return { apiUrl, agentToken };
}

let _config: McClientConfig | undefined;

export function getConfig(): McClientConfig {
  if (!_config) {
    _config = buildConfig();
  }
  return _config;
}

// Reset cached config (for tests).
export function resetConfig(): void {
  _config = undefined;
}

function headers(config: McClientConfig): Record<string, string> {
  return {
    "X-Agent-Token": config.agentToken,
    "Content-Type": "application/json",
    Accept: "application/json",
  };
}

async function request<T = unknown>(
  method: string,
  path: string,
  body?: unknown,
  query?: Record<string, string | undefined>,
): Promise<McResponse<T>> {
  const config = getConfig();
  if (!config.agentToken) {
    return { ok: false, error: "MC_AGENT_TOKEN not set", status: 0 };
  }

  let url = `${config.apiUrl}${path}`;

  if (query) {
    const params = new URLSearchParams();
    for (const [k, v] of Object.entries(query)) {
      if (v !== undefined && v !== "") {
        params.set(k, v);
      }
    }
    const qs = params.toString();
    if (qs) {
      url += `?${qs}`;
    }
  }

  try {
    const res = await fetch(url, {
      method,
      headers: headers(config),
      body: body !== undefined ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(15_000),
    });

    const text = await res.text();
    let data: T;
    try {
      data = JSON.parse(text) as T;
    } catch {
      // Non-JSON response
      data = text as unknown as T;
    }

    if (!res.ok) {
      const detail =
        typeof data === "object" && data !== null && "detail" in data
          ? String((data as Record<string, unknown>).detail)
          : text;
      return { ok: false, error: detail, status: res.status };
    }

    return { ok: true, data, status: res.status };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (msg.includes("TimeoutError") || msg.includes("aborted")) {
      return { ok: false, error: "MC request timed out (15s)", status: 0 };
    }
    if (msg.includes("ECONNREFUSED") || msg.includes("fetch failed")) {
      return { ok: false, error: "MC unreachable — is the backend running?", status: 0 };
    }
    return { ok: false, error: msg, status: 0 };
  }
}

// ── Agent API helpers ──────────────────────────────────────────────

export function agentGet<T = unknown>(
  path: string,
  query?: Record<string, string | undefined>,
): Promise<McResponse<T>> {
  return request<T>("GET", `/api/v1/agent${path}`, undefined, query);
}

export function agentPost<T = unknown>(path: string, body?: unknown): Promise<McResponse<T>> {
  return request<T>("POST", `/api/v1/agent${path}`, body);
}

export function agentPatch<T = unknown>(path: string, body?: unknown): Promise<McResponse<T>> {
  return request<T>("PATCH", `/api/v1/agent${path}`, body);
}

export function agentDelete<T = unknown>(path: string): Promise<McResponse<T>> {
  return request<T>("DELETE", `/api/v1/agent${path}`);
}

// ── Gateway RPC proxy helpers (Phase 2) ────────────────────────────
// These call the agent-authenticated MC backend proxy that forwards to
// gateway WebSocket RPC.
// Endpoint: POST /api/v1/agent/gateway-rpc/{method}

export function gatewayRpc<T = unknown>(method: string, params?: unknown): Promise<McResponse<T>> {
  return request<T>("POST", `/api/v1/agent/gateway-rpc/${method}`, { params: params ?? {} });
}
