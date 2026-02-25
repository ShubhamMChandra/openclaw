import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { agentGet, agentPost } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const ApprovalsListSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  status: Type.Optional(
    Type.String({ description: 'Filter: "pending", "approved", "rejected". Omit for all.' }),
  ),
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset" })),
});

const ApprovalCreateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  action_type: Type.String({
    description:
      "What action requires approval (e.g. 'budget_spend', 'external_email', 'deploy', 'data_delete')",
  }),
  confidence: Type.Number({
    description: "Your confidence this action is correct (0-100)",
  }),
  lead_reasoning: Type.String({
    description: "Explain why this action needs approval and your assessment",
  }),
  task_id: Type.Optional(Type.String({ description: "Related task UUID" })),
  task_ids: Type.Optional(
    Type.Array(Type.String(), { description: "Multiple related task UUIDs" }),
  ),
  payload: Type.Optional(
    Type.Object(
      {},
      {
        description: "Arbitrary JSON payload with action details (amounts, recipients, etc.)",
        additionalProperties: true,
      },
    ),
  ),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerApprovalTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_approvals_list",
      label: "MC Approvals List",
      description:
        "Check pending, approved, or rejected approval requests on a board. Use before taking gated actions to see if approval already exists, or to check resolution status.",
      parameters: ApprovalsListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ApprovalsListSchema>;
        const res = await agentGet(`/boards/${p.board_id}/approvals`, {
          status: p.status,
          limit: p.limit,
          offset: p.offset,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_approval_create",
      label: "MC Approval Create",
      description:
        "Request human approval for a sensitive action. Use for budget decisions, external communications, deployments, data deletions, or any action that exceeds your autonomous authority. Include clear reasoning and confidence.",
      parameters: ApprovalCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ApprovalCreateSchema>;
        const { board_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/approvals`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 2 approval tools");
}
