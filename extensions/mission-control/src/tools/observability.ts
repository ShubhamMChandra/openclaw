import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const LogsTailSchema = Type.Object({
  lines: Type.Optional(
    Type.String({ description: "Number of recent log lines to return (default 50)" }),
  ),
  level: Type.Optional(
    Type.String({ description: 'Filter by log level: "debug", "info", "warn", "error"' }),
  ),
  component: Type.Optional(
    Type.String({ description: "Filter by component name (e.g. 'gateway', 'agent', 'session')" }),
  ),
});

const UsageStatusSchema = Type.Object({
  period: Type.Optional(
    Type.String({ description: 'Usage period: "today", "week", "month" (default "today")' }),
  ),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerObservabilityTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_logs_tail",
      label: "MC Logs Tail",
      description:
        "Read recent gateway logs via Mission Control RPC proxy. Use when debugging issues, investigating errors, or checking what happened recently.",
      parameters: LogsTailSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof LogsTailSchema>;
        const res = await gatewayRpc("logs.tail", {
          lines: p.lines ? Number.parseInt(p.lines, 10) : undefined,
          level: p.level,
          component: p.component,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_usage_status",
      label: "MC Usage Status",
      description:
        "Check token and cost usage via Mission Control RPC proxy. Use for budget awareness, cost tracking, and understanding resource consumption.",
      parameters: UsageStatusSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof UsageStatusSchema>;
        const res = await gatewayRpc("usage.status", {
          period: p.period,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_models_list",
      label: "MC Models List",
      description:
        "List available LLM models configured in the gateway. Use to check routing options, verify model availability, or when considering model changes.",
      parameters: Type.Object({}),
      async execute() {
        const res = await gatewayRpc("models.list", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 3 observability tools");
}
