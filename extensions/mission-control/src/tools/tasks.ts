import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { agentGet, agentPost, agentPatch, agentDelete } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const TasksListSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  status: Type.Optional(
    Type.String({ description: 'Filter by status: "inbox", "in_progress", "review", "done"' }),
  ),
  assigned_agent_id: Type.Optional(Type.String({ description: "Filter by assigned agent UUID" })),
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset (default 0)" })),
});

const TaskCreateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID to create the task on" }),
  title: Type.String({ description: "Task title" }),
  description: Type.Optional(Type.String({ description: "Detailed task description" })),
  status: Type.Optional(
    Type.String({
      description: 'Initial status: "inbox" (default), "in_progress", "review", "done"',
    }),
  ),
  priority: Type.Optional(
    Type.String({ description: 'Priority: "low", "medium" (default), "high", "urgent"' }),
  ),
  due_at: Type.Optional(Type.String({ description: "ISO 8601 due date" })),
  assigned_agent_id: Type.Optional(Type.String({ description: "Agent UUID to assign" })),
  depends_on_task_ids: Type.Optional(
    Type.Array(Type.String(), { description: "Task UUIDs this depends on" }),
  ),
  tag_ids: Type.Optional(Type.Array(Type.String(), { description: "Tag UUIDs to apply" })),
});

const TaskUpdateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  task_id: Type.String({ description: "Task UUID to update" }),
  title: Type.Optional(Type.String({ description: "New title" })),
  description: Type.Optional(Type.String({ description: "New description" })),
  status: Type.Optional(
    Type.String({ description: 'New status: "inbox", "in_progress", "review", "done"' }),
  ),
  priority: Type.Optional(
    Type.String({ description: 'New priority: "low", "medium", "high", "urgent"' }),
  ),
  due_at: Type.Optional(Type.String({ description: "New ISO 8601 due date" })),
  assigned_agent_id: Type.Optional(Type.String({ description: "Agent UUID to reassign to" })),
  depends_on_task_ids: Type.Optional(
    Type.Array(Type.String(), { description: "Replace dependency list" }),
  ),
  tag_ids: Type.Optional(Type.Array(Type.String(), { description: "Replace tag list" })),
  comment: Type.Optional(Type.String({ description: "Inline comment to add with the update" })),
});

const TaskDeleteSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  task_id: Type.String({ description: "Task UUID to delete" }),
});

const TaskCommentsSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  task_id: Type.String({ description: "Task UUID" }),
  limit: Type.Optional(Type.String({ description: "Max results (default 50)" })),
  offset: Type.Optional(Type.String({ description: "Pagination offset" })),
});

const TaskCommentCreateSchema = Type.Object({
  board_id: Type.String({ description: "Board UUID" }),
  task_id: Type.String({ description: "Task UUID to comment on" }),
  message: Type.String({ description: "Comment text — log progress, context, or findings" }),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerTaskTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_tasks_list",
      label: "MC Tasks List",
      description:
        "List tasks on a Mission Control board. Use when checking current work items, priorities, or what's assigned to you or other agents. Supports filtering by status and assignment.",
      parameters: TasksListSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TasksListSchema>;
        const res = await agentGet(`/boards/${p.board_id}/tasks`, {
          status: p.status,
          assigned_agent_id: p.assigned_agent_id,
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
      name: "mc_task_create",
      label: "MC Task Create",
      description:
        "Create a tracked work item on a board. Use instead of ad-hoc notes when work needs status tracking, assignment, or dependencies. Requires board lead role.",
      parameters: TaskCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TaskCreateSchema>;
        const { board_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/tasks`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_task_update",
      label: "MC Task Update",
      description:
        "Update task status, assignment, priority, or dependencies. Use when completing work, reassigning, changing priority, or adding inline comments with status changes.",
      parameters: TaskUpdateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TaskUpdateSchema>;
        const { board_id, task_id, ...body } = p;
        const res = await agentPatch(`/boards/${board_id}/tasks/${task_id}`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_task_delete",
      label: "MC Task Delete",
      description:
        "Delete a task permanently (lead-only). Use when a task is no longer relevant and should be removed, not just marked done.",
      parameters: TaskDeleteSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TaskDeleteSchema>;
        const res = await agentDelete(`/boards/${p.board_id}/tasks/${p.task_id}`);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_task_comments",
      label: "MC Task Comments",
      description:
        "Read the activity log and comments on a task. Use to understand task history, prior decisions, and context before acting on a task.",
      parameters: TaskCommentsSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TaskCommentsSchema>;
        const res = await agentGet(`/boards/${p.board_id}/tasks/${p.task_id}/comments`, {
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
      name: "mc_task_comment",
      label: "MC Task Comment",
      description:
        "Log progress or context on a task. Use after completing subtasks, when adding findings, or to communicate status to other agents and humans.",
      parameters: TaskCommentCreateSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof TaskCommentCreateSchema>;
        const { board_id, task_id, ...body } = p;
        const res = await agentPost(`/boards/${board_id}/tasks/${task_id}/comments`, body);
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 6 task tools");
}
