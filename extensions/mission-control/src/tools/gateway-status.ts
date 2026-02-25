import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const StatusSchema = Type.Object({});
const ChannelsStatusSchema = Type.Object({});
const LastHeartbeatSchema = Type.Object({});
const UsageCostSchema = Type.Object({});

const SetHeartbeatsSchema = Type.Object({
  agent_id: Type.Optional(
    Type.String({ description: "Agent ID to configure heartbeat for. Omit for all." }),
  ),
  every: Type.Optional(
    Type.String({
      description: 'Heartbeat interval (e.g. "30m", "1h", "disabled"). Omit to keep current.',
    }),
  ),
  model: Type.Optional(
    Type.String({ description: "Model to use for heartbeat (e.g. 'anthropic/claude-haiku-4-5')" }),
  ),
  target: Type.Optional(Type.String({ description: 'Heartbeat target: "slack", "last", etc.' })),
});

const WakeSchema = Type.Object({
  agent_id: Type.Optional(
    Type.String({ description: "Agent ID to wake. Omit for default agent." }),
  ),
  session_key: Type.Optional(Type.String({ description: "Session key to wake into." })),
  message: Type.Optional(Type.String({ description: "Wake message / prompt for the agent." })),
});

const AgentDeleteSchema = Type.Object({
  agent_id: Type.String({ description: "Gateway agent ID to delete" }),
});

const ConfigSetSchema = Type.Object({
  path: Type.String({
    description: "Dot-notation config path (e.g. 'agents.defaults.contextTokens')",
  }),
  value: Type.String({ description: "JSON value to set (will be parsed)" }),
});

const ConfigSchemaGetSchema = Type.Object({});

const SkillsBinsSchema = Type.Object({});

// ── Tool registration ──────────────────────────────────────────────

export function registerGatewayStatusTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_gateway_status",
      label: "MC Gateway Status",
      description:
        "Get full gateway status — agents, sessions, channels, heartbeats, health. Use for comprehensive system overview and diagnostics.",
      parameters: StatusSchema,
      async execute() {
        const res = await gatewayRpc("status", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_channels_status",
      label: "MC Channels Status",
      description:
        "Check channel health (Slack, etc.) — connection state, bot identity, last probe results. Use to diagnose messaging issues.",
      parameters: ChannelsStatusSchema,
      async execute() {
        const res = await gatewayRpc("channels.status", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_last_heartbeat",
      label: "MC Last Heartbeat",
      description:
        "Check the most recent heartbeat timestamp and status for each agent. Use to verify agents are alive and running on schedule.",
      parameters: LastHeartbeatSchema,
      async execute() {
        const res = await gatewayRpc("last-heartbeat", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_set_heartbeats",
      label: "MC Set Heartbeats",
      description:
        "Configure heartbeat settings — interval, model, and target. Use to adjust how frequently agents check in and which model they use.",
      parameters: SetHeartbeatsSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SetHeartbeatsSchema>;
        const res = await gatewayRpc("set-heartbeats", {
          agentId: p.agent_id,
          every: p.every,
          model: p.model,
          target: p.target,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_wake",
      label: "MC Wake Agent",
      description:
        "Force-wake an agent. Use when an agent needs to act immediately outside its heartbeat schedule, or to kick off work in a specific session.",
      parameters: WakeSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof WakeSchema>;
        const res = await gatewayRpc("wake", {
          agentId: p.agent_id,
          sessionKey: p.session_key,
          message: p.message,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_delete",
      label: "MC Agent Delete",
      description:
        "Delete an agent from the gateway. Use when an agent is no longer needed and should be fully removed.",
      parameters: AgentDeleteSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentDeleteSchema>;
        const res = await gatewayRpc("agents.delete", {
          agentId: p.agent_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_usage_cost",
      label: "MC Usage Cost",
      description:
        "Get detailed token and cost breakdown. Use for budget tracking, cost analysis, and understanding spend per model/agent.",
      parameters: UsageCostSchema,
      async execute() {
        const res = await gatewayRpc("usage.cost", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_config_set",
      label: "MC Config Set",
      description:
        "Set a specific config value by dot-notation path. Use for targeted config changes when you know the exact key.",
      parameters: ConfigSetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ConfigSetSchema>;
        let parsedValue: unknown;
        try {
          parsedValue = JSON.parse(p.value);
        } catch {
          parsedValue = p.value;
        }
        const res = await gatewayRpc("config.set", {
          path: p.path,
          value: parsedValue,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_config_schema",
      label: "MC Config Schema",
      description:
        "Get the gateway config JSON schema. Use to understand valid config keys, types, and constraints before making changes.",
      parameters: ConfigSchemaGetSchema,
      async execute() {
        const res = await gatewayRpc("config.schema", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_skills_bins",
      label: "MC Skills Bins",
      description:
        "List available safe bins (executables) on the gateway. Use to check which commands agents can run via exec.",
      parameters: SkillsBinsSchema,
      async execute() {
        const res = await gatewayRpc("skills.bins", {});
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 10 gateway status/control tools");
}
