import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const CronListSchema = Type.Object({});

const CronStatusSchema = Type.Object({
  cron_id: Type.Optional(Type.String({ description: "Specific cron job ID. Omit for all." })),
});

const CronAddSchema = Type.Object({
  label: Type.String({ description: "Human-readable cron job label" }),
  schedule: Type.String({
    description: 'Cron expression or interval (e.g. "*/30 * * * *", "every 2h")',
  }),
  agent_id: Type.Optional(
    Type.String({ description: "Agent to run the cron on (default: job owner)" }),
  ),
  prompt: Type.Optional(Type.String({ description: "Prompt/instructions for the cron execution" })),
  session_key: Type.Optional(
    Type.String({ description: "Session key to run in. Auto-generated if omitted." }),
  ),
  enabled: Type.Optional(Type.Boolean({ description: "Whether cron is enabled (default true)" })),
});

const CronUpdateSchema = Type.Object({
  cron_id: Type.String({ description: "Cron job ID to update" }),
  label: Type.Optional(Type.String({ description: "New label" })),
  schedule: Type.Optional(Type.String({ description: "New schedule expression" })),
  prompt: Type.Optional(Type.String({ description: "New prompt" })),
  enabled: Type.Optional(Type.Boolean({ description: "Enable or disable" })),
});

const CronRemoveSchema = Type.Object({
  cron_id: Type.String({ description: "Cron job ID to remove" }),
});

const CronRunSchema = Type.Object({
  cron_id: Type.String({ description: "Cron job ID to trigger immediately" }),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerCronTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_cron_list",
      label: "MC Cron List",
      description:
        "List all cron jobs configured on the gateway. Use to see scheduled tasks, their status, and next run times.",
      parameters: CronListSchema,
      async execute() {
        const res = await gatewayRpc("cron.list", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_cron_status",
      label: "MC Cron Status",
      description:
        "Check status of cron jobs — last run, next run, success/failure history. Use to monitor scheduled tasks and diagnose failures.",
      parameters: CronStatusSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof CronStatusSchema>;
        const res = await gatewayRpc("cron.status", {
          id: p.cron_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_cron_add",
      label: "MC Cron Add",
      description:
        "Create a new cron job. Use to schedule recurring tasks — heartbeat checks, reports, monitoring, data syncs.",
      parameters: CronAddSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof CronAddSchema>;
        const res = await gatewayRpc("cron.add", {
          label: p.label,
          schedule: p.schedule,
          agentId: p.agent_id,
          prompt: p.prompt,
          sessionKey: p.session_key,
          enabled: p.enabled ?? true,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_cron_update",
      label: "MC Cron Update",
      description:
        "Update an existing cron job — change schedule, prompt, label, or enable/disable it.",
      parameters: CronUpdateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof CronUpdateSchema>;
        const res = await gatewayRpc("cron.update", {
          id: p.cron_id,
          label: p.label,
          schedule: p.schedule,
          prompt: p.prompt,
          enabled: p.enabled,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_cron_remove",
      label: "MC Cron Remove",
      description: "Delete a cron job permanently. Use when a scheduled task is no longer needed.",
      parameters: CronRemoveSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof CronRemoveSchema>;
        const res = await gatewayRpc("cron.remove", { id: p.cron_id });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_cron_run",
      label: "MC Cron Run",
      description:
        "Trigger a cron job to run immediately (outside its schedule). Use for manual triggers, testing, or one-off executions.",
      parameters: CronRunSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof CronRunSchema>;
        const res = await gatewayRpc("cron.run", { id: p.cron_id });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 6 cron tools");
}
