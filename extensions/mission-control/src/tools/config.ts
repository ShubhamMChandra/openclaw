import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const ConfigGetSchema = Type.Object({
  path: Type.Optional(
    Type.String({
      description: "Dot-notation config path to read (e.g. 'agents.list'). Omit for full config.",
    }),
  ),
});

const ConfigPatchSchema = Type.Object({
  patch: Type.Object(
    {},
    {
      description:
        'JSON object with config keys to update. Uses deep merge semantics. Example: { "agents": { "list": [...] } }',
      additionalProperties: true,
    },
  ),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerConfigTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_config_get",
      label: "MC Config Get",
      description:
        "Read gateway configuration via Mission Control RPC proxy. Use before modifying settings to understand current values. Optionally specify a dot-notation path to read a specific section.",
      parameters: ConfigGetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ConfigGetSchema>;
        const res = await gatewayRpc("config.get", { path: p.path });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_config_patch",
      label: "MC Config Patch",
      description:
        "Update specific gateway config keys via Mission Control RPC proxy. Use instead of exec for config changes. Applies deep merge — only specified keys are changed.",
      parameters: ConfigPatchSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ConfigPatchSchema>;
        const res = await gatewayRpc("config.patch", { patch: p.patch });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 2 config tools");
}
