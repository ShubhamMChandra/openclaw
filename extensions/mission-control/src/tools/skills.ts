import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const SkillsStatusSchema = Type.Object({
  agent_id: Type.Optional(
    Type.String({ description: "Agent ID to check skills for. Omit for gateway-level skills." }),
  ),
});

const SkillsInstallSchema = Type.Object({
  skill_id: Type.String({ description: "Skill ID to install (e.g. 'web-search', 'code-exec')" }),
  agent_id: Type.Optional(
    Type.String({ description: "Agent ID to install skill on. Omit for gateway-level." }),
  ),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerSkillsTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_skills_status",
      label: "MC Skills Status",
      description:
        "Check installed skills on the gateway or a specific agent. Use to verify capabilities before attempting skill-dependent actions.",
      parameters: SkillsStatusSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SkillsStatusSchema>;
        const res = await gatewayRpc("skills.status", {
          agent_id: p.agent_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_skills_install",
      label: "MC Skills Install",
      description:
        "Install a skill on the gateway or a specific agent. Use when a new capability is needed that isn't currently available.",
      parameters: SkillsInstallSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof SkillsInstallSchema>;
        const res = await gatewayRpc("skills.install", {
          skill_id: p.skill_id,
          agent_id: p.agent_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 2 skills tools");
}
