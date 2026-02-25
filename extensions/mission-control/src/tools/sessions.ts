import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const SessionsListSchema = Type.Object({});

const SessionsPreviewSchema = Type.Object({
  session_id: Type.String({
    description: "Session ID to peek at (usually the OpenClaw session ID of another agent)",
  }),
  lines: Type.Optional(
    Type.String({ description: "Number of recent lines to return (default 20)" }),
  ),
});

const SessionsCompactSchema = Type.Object({
  session_id: Type.String({ description: "Session ID to compact" }),
});

const SessionsResetSchema = Type.Object({
  session_id: Type.String({ description: "Session ID to reset" }),
});

const SessionsPatchSchema = Type.Object({
  session_key: Type.String({ description: "Session key to update" }),
  label: Type.Optional(Type.String({ description: "New session label" })),
  agent_id: Type.Optional(Type.String({ description: "Agent to assign session to" })),
});

const SessionsDeleteSchema = Type.Object({
  session_key: Type.String({ description: "Session key to delete" }),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerSessionTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_sessions_list",
      label: "MC Sessions List",
      description:
        "List all sessions on the gateway — see which agents have active sessions, their last activity, and session counts.",
      parameters: SessionsListSchema,
      async execute() {
        const res = await gatewayRpc("sessions.list", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_sessions_preview",
      label: "MC Session Preview",
      description:
        "Peek at another session's recent activity. Use to check on a sub-agent's progress, see what they're working on, or verify they're not stuck.",
      parameters: SessionsPreviewSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SessionsPreviewSchema>;
        const res = await gatewayRpc("sessions.preview", {
          session_id: p.session_id,
          lines: p.lines ? Number.parseInt(p.lines, 10) : undefined,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_sessions_compact",
      label: "MC Session Compact",
      description:
        "Compact a session's history to save context window. Use on long-running sessions that are approaching context limits.",
      parameters: SessionsCompactSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SessionsCompactSchema>;
        const res = await gatewayRpc("sessions.compact", {
          session_id: p.session_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_sessions_reset",
      label: "MC Session Reset",
      description:
        "Reset a stuck session. Use when a session is in a bad state, unresponsive, or needs a clean restart. This clears the session's conversation history.",
      parameters: SessionsResetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SessionsResetSchema>;
        const res = await gatewayRpc("sessions.reset", {
          session_id: p.session_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_sessions_patch",
      label: "MC Session Patch",
      description:
        "Update session metadata — label, agent assignment. Use to organize sessions or reassign work.",
      parameters: SessionsPatchSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SessionsPatchSchema>;
        const res = await gatewayRpc("sessions.patch", {
          key: p.session_key,
          label: p.label,
          agentId: p.agent_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_sessions_delete",
      label: "MC Session Delete",
      description:
        "Delete a session permanently. Use to clean up old, finished, or broken sessions.",
      parameters: SessionsDeleteSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SessionsDeleteSchema>;
        const res = await gatewayRpc("sessions.delete", {
          key: p.session_key,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 6 session tools");
}
