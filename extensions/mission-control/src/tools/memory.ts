import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { agentGet, agentPost } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const MemoryListSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset" })),
});

const MemoryCreateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  content: Type.String({
    description:
      "Persistent context to store — decisions, preferences, findings, or learnings relevant to this board",
  }),
  tags: Type.Optional(
    Type.Array(Type.String(), {
      description: 'Categorization tags (e.g. "decision", "preference")',
    }),
  ),
  source: Type.Optional(
    Type.String({ description: "Where this context came from (e.g. agent name, task ID)" }),
  ),
});

const GroupMemoryListSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID (used to resolve the board group)" }),
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset" })),
});

const GroupMemoryCreateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID (used to resolve the board group)" }),
  content: Type.String({
    description:
      "Cross-board context to store — insights, patterns, or decisions that affect multiple workstreams",
  }),
  tags: Type.Optional(Type.Array(Type.String(), { description: "Categorization tags" })),
  source: Type.Optional(Type.String({ description: "Where this context came from" })),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerMemoryTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_memory_list",
      label: "MC Board Memory List",
      description:
        "Read board-scoped persistent context. Use to recall decisions, preferences, prior findings, or learnings associated with a board before making decisions.",
      parameters: MemoryListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof MemoryListSchema>;
        const res = await agentGet(`/boards/${p.board_id}/memory`, {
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
      name: "mc_memory_create",
      label: "MC Board Memory Create",
      description:
        "Store persistent context on a board. Use after important decisions, learnings, or preference changes that should be remembered across sessions.",
      parameters: MemoryCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof MemoryCreateSchema>;
        const { board_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/memory`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_group_memory_list",
      label: "MC Group Memory List",
      description:
        "Read cross-board group memory. Use when context spans multiple boards or you need org-wide insights, patterns, or decisions.",
      parameters: GroupMemoryListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof GroupMemoryListSchema>;
        const res = await agentGet(`/boards/${p.board_id}/group-memory`, {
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
      name: "mc_group_memory_create",
      label: "MC Group Memory Create",
      description:
        "Write cross-board context. Use for insights, patterns, or decisions that affect multiple workstreams and should be visible to agents on other boards.",
      parameters: GroupMemoryCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof GroupMemoryCreateSchema>;
        const { board_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/group-memory`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 4 memory tools");
}
