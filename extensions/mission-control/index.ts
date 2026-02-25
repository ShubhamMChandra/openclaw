import type { OpenClawPluginApi } from "openclaw/plugin-sdk";
import { emptyPluginConfigSchema } from "openclaw/plugin-sdk";
import { registerAgentLifecycleTools } from "./src/tools/agent-lifecycle.js";
import { registerAgentTools } from "./src/tools/agents.js";
import { registerApprovalTools } from "./src/tools/approvals.js";
import { registerChatTools } from "./src/tools/chat.js";
// Phase 2: Gateway RPC tools (require MC backend proxy endpoints)
import { registerConfigTools } from "./src/tools/config.js";
import { registerCronTools } from "./src/tools/cron.js";
import { registerDiscoveryTools } from "./src/tools/discovery.js";
import { registerGatewayStatusTools } from "./src/tools/gateway-status.js";
import { registerMemoryTools } from "./src/tools/memory.js";
import { registerObservabilityTools } from "./src/tools/observability.js";
import { registerSessionTools } from "./src/tools/sessions.js";
import { registerSkillsTools } from "./src/tools/skills.js";
// Phase 1: Agent API tools
import { registerTaskTools } from "./src/tools/tasks.js";

const plugin = {
  id: "mission-control",
  name: "Mission Control",
  description: "Native tools for the Mission Control Agent API and gateway RPC",
  configSchema: emptyPluginConfigSchema(),

  register(api: OpenClawPluginApi) {
    const hasToken = Boolean(process.env.MC_AGENT_TOKEN);
    if (!hasToken) {
      api.logger.warn?.(
        "mission-control: MC_AGENT_TOKEN not set — MC tools will return auth errors. " +
          "Set MC_AGENT_TOKEN in your environment to enable Mission Control integration.",
      );
    }

    // Phase 1: Agent API (HTTP to MC backend)
    registerTaskTools(api);
    registerApprovalTools(api);
    registerMemoryTools(api);
    registerAgentTools(api);
    registerDiscoveryTools(api);

    // Phase 2: Gateway RPC (HTTP to MC proxy → WebSocket to gateway)
    registerConfigTools(api);
    registerSessionTools(api);
    registerAgentLifecycleTools(api);
    registerSkillsTools(api);
    registerObservabilityTools(api);
    registerChatTools(api);
    registerCronTools(api);
    registerGatewayStatusTools(api);

    api.logger.info?.("mission-control: loaded 57 tools (20 agent API + 37 gateway RPC)");
  },
};

export default plugin;
