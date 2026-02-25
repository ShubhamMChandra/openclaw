import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { agentGet, agentPost } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const AgentsListSchema = Type.Object({
  board_id: Type.Optional(
    Type.String({ description: "Filter by board UUID. Omit to list all visible agents." }),
  ),
});

const AgentNudgeSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID the target agent belongs to" }),
  agent_id: Type.String({ description: "Target agent UUID to nudge" }),
  message: Type.String({
    description: "Short coordination message — what should the agent do or be aware of",
  }),
});

const LeadsBroadcastSchema = Type.Object({
  content: Type.String({
    description: "Message to broadcast to all board leads",
  }),
  kind: Type.Optional(
    Type.String({
      description: '"question" (default) — ask leads for info. "handoff" — delegate work to leads.',
    }),
  ),
  board_ids: Type.Optional(
    Type.Array(Type.String(), {
      description: "Specific board UUIDs to target. Omit for all boards.",
    }),
  ),
  correlation_id: Type.Optional(Type.String({ description: "Correlation ID to track replies" })),
});

const AskUserSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID to escalate from" }),
  content: Type.String({
    description: "Clear prompt for the human — what decision or input do you need",
  }),
  preferred_channel: Type.Optional(
    Type.String({ description: 'Preferred channel: "chat", "email". Omit for default.' }),
  ),
  correlation_id: Type.Optional(Type.String({ description: "Correlation ID to track the reply" })),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerAgentTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_agents_list",
      label: "MC Agents List",
      description:
        "List agents available for coordination and delegation. Use before assigning tasks, nudging agents, or to check which agents are active on a board.",
      parameters: AgentsListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentsListSchema>;
        const res = await agentGet("/agents", {
          board_id: p.board_id,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_agent_nudge",
      label: "MC Agent Nudge",
      description:
        "Send a direct coordination message to a specific agent. Use when another agent needs to act on something, check on a task, or be informed of a change. Requires board lead role.",
      parameters: AgentNudgeSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AgentNudgeSchema>;
        const res = await agentPost(`/boards/${p.board_id}/agents/${p.agent_id}/nudge`, {
          message: p.message,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_leads_broadcast",
      label: "MC Leads Broadcast",
      description:
        "Broadcast a message to all board leads (or specific boards). Use for org-wide announcements, cross-board coordination, or when you need input from multiple workstreams. Requires gateway main agent role.",
      parameters: LeadsBroadcastSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof LeadsBroadcastSchema>;
        const res = await agentPost("/gateway/leads/broadcast", p);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_ask_user",
      label: "MC Ask User",
      description:
        "Escalate to Shubham for a decision or human input. Use when you're blocked on a decision, need approval outside the approval workflow, or need human judgment on something ambiguous.",
      parameters: AskUserSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof AskUserSchema>;
        const { board_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/gateway/main/ask-user`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 4 agent coordination tools");
}
