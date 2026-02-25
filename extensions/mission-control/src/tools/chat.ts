import { Type, type Static } from "@sinclair/typebox";
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { jsonResult } from "openclaw/plugin-sdk";
import { gatewayRpc } from "../client.js";

// ── Schemas ────────────────────────────────────────────────────────

const ChatSendSchema = Type.Object({
  session_key: Type.String({
    description: "Session key to send the message to (e.g. 'agent:builder:main')",
  }),
  message: Type.String({ description: "Message content to send" }),
  deliver: Type.Optional(
    Type.Boolean({
      description:
        "If true, deliver to external channel (Slack, etc.). Default false (agent-only).",
    }),
  ),
});

const ChatHistorySchema = Type.Object({
  session_key: Type.String({ description: "Session key to fetch history for" }),
  limit: Type.Optional(Type.Number({ description: "Max messages to return (default 50)" })),
});

const ChatAbortSchema = Type.Object({
  session_key: Type.String({ description: "Session key of the running agent to abort" }),
});

// ── Tool registration ──────────────────────────────────────────────

export function registerChatTools(api: OpenClawPluginApi) {
  api.registerTool(
    {
      name: "mc_chat_send",
      label: "MC Chat Send",
      description:
        "Send a message to a session. Use for agent coordination — send instructions, questions, or data to another agent's session. Set deliver=true to also push to Slack/external channel.",
      parameters: ChatSendSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ChatSendSchema>;
        const res = await gatewayRpc("chat.send", {
          sessionKey: p.session_key,
          message: p.message,
          deliver: p.deliver ?? false,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_chat_history",
      label: "MC Chat History",
      description:
        "Fetch chat history for a session. Use to review what another agent has been doing, check conversation context, or audit prior interactions.",
      parameters: ChatHistorySchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ChatHistorySchema>;
        const res = await gatewayRpc("chat.history", {
          sessionKey: p.session_key,
          limit: p.limit,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.registerTool(
    {
      name: "mc_chat_abort",
      label: "MC Chat Abort",
      description:
        "Abort a running agent's current message processing. Use when an agent is stuck, producing unwanted output, or needs to be interrupted.",
      parameters: ChatAbortSchema,
      async execute(_id, raw) {
        const p = raw as Static<typeof ChatAbortSchema>;
        const res = await gatewayRpc("chat.abort", {
          sessionKey: p.session_key,
        });
        return jsonResult(res.ok ? res.data : { error: res.error });
      },
    },
    { optional: true },
  );

  api.logger.info?.("mission-control: registered 3 chat tools");
}
