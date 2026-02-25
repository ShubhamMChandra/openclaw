import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const AgentFilesListSchema = Type.Object({
  agent_id: Type.String({ description: "Agent ID whose workspace files to list" }),
  path: Type.Optional(
    Type.String({ description: "Subdirectory path within agent workspace. Omit for root." }),
  ),
});

const AgentFilesGetSchema = Type.Object({
  agent_id: Type.String({ description: "Agent ID" }),
  path: Type.String({ description: "File path within agent workspace" }),
});

const AgentFilesSetSchema = Type.Object({
  agent_id: Type.String({ description: "Agent ID" }),
  path: Type.String({ description: "File path within agent workspace" }),
  content: Type.String({ description: "File content to write" }),
});

const AgentCreateSchema = Type.Object({
  name: Type.String({ description: "Agent display name" }),
  board_id: Type.Optional(Type.String({ description: "Board UUID to scope agent to" })),
  identity_template: Type.Optional(
    Type.String({ description: "Initial instructions/behavior template for the agent" }),
  ),
  soul_template: Type.Optional(
    Type.String({ description: "Deeper behavioral instructions for the agent" }),
  ),
});

const AgentUpdateSchema = Type.Object({
  agent_id: Type.String({ description: "Agent ID to update" }),
  name: Type.Optional(Type.String({ description: "New display name" })),
  status: Type.Optional(Type.String({ description: '"active", "paused", or "retired"' })),
  identity_template: Type.Optional(Type.String({ description: "New identity template" })),
  soul_template: Type.Optional(Type.String({ description: "New soul template" })),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerAgentLifecycleTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_agent_files_list",
      label: "MC Agent Files List",
      description:
        "List files in another agent's workspace. Use to inspect what files an agent has, check its configuration, or verify output files.",
      parameters: AgentFilesListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentFilesListSchema>;
        const res = await gatewayRpc("agents.files.list", {
          agent_id: p.agent_id,
          path: p.path,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_files_get",
      label: "MC Agent Files Get",
      description:
        "Read a file from another agent's workspace. Use to review agent output, check instructions, or read configuration files.",
      parameters: AgentFilesGetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentFilesGetSchema>;
        const res = await gatewayRpc("agents.files.get", {
          agent_id: p.agent_id,
          path: p.path,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_files_set",
      label: "MC Agent Files Set",
      description:
        "Write a file to another agent's workspace. Use to provision instructions, configuration, or data files for an agent.",
      parameters: AgentFilesSetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentFilesSetSchema>;
        const res = await gatewayRpc("agents.files.set", {
          agent_id: p.agent_id,
          path: p.path,
          content: p.content,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_create",
      label: "MC Agent Create",
      description:
        "Create a new agent via gateway RPC. Use when a new workstream needs a dedicated agent with specific instructions and board scope.",
      parameters: AgentCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentCreateSchema>;
        const res = await gatewayRpc("agents.create", p);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_update",
      label: "MC Agent Update",
      description:
        "Update an agent's config — name, status, identity, or soul template. Use to change an agent's behavior, pause/retire it, or update its instructions.",
      parameters: AgentUpdateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentUpdateSchema>;
        const { agent_id, ...params } = p;
        const res = await gatewayRpc("agents.update", { agent_id, ...params });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 5 agent lifecycle tools");
}
