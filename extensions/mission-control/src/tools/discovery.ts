import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { agentGet } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const BoardsListSchema = Type.Object({
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset" })),
});

const BoardGetSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID to fetch" }),
});

const TagsListSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
});

const HealthzSchema = Type.Object({});

// ── Tool registration ──────────────────────────────────────────────

export function registerDiscoveryTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_boards_list",
      label: "MC Boards List",
      description:
        "List available Mission Control boards. Use as a first step when you need to discover which boards exist, their objectives, and IDs before operating on tasks, memory, or agents.",
      parameters: BoardsListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof BoardsListSchema>;
        const res = await agentGet("/boards", {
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
      name: "mc_board_get",
      label: "MC Board Get",
      description:
        "Get detailed metadata for a specific board — objective, success metrics, settings, and configuration. Use to understand board context before operating on it.",
      parameters: BoardGetSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof BoardGetSchema>;
        const res = await agentGet(`/boards/${p.board_id}`);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_tags_list",
      label: "MC Tags List",
      description:
        "List available tags for a board. Use before creating tasks with tags to discover valid tag IDs and names.",
      parameters: TagsListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TagsListSchema>;
        const res = await agentGet(`/boards/${p.board_id}/tags`);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_healthz",
      label: "MC Health Check",
      description:
        "Verify Mission Control is reachable and your agent token is valid. Use on startup, after errors, or when MC tools start failing to diagnose connectivity issues.",
      parameters: HealthzSchema,
      async execute() {
        const res = await agentGet("/healthz");
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 4 discovery tools");
}
