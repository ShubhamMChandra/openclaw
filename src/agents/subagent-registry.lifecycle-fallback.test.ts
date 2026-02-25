import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";

const noop = () => {};

const harness = vi.hoisted(() => {
  type WaitResult = {
    status?: string;
    startedAt?: number;
    endedAt?: number;
    error?: string;
  };
  type LifecycleEvent = {
    stream?: string;
    runId: string;
    data?: {
      phase?: string;
      startedAt?: number;
      endedAt?: number;
      aborted?: boolean;
      error?: string;
    };
  };

  let pendingWait: { promise: Promise<WaitResult>; resolve: (value: WaitResult) => void } | null =
    null;
  let lifecycleHandler: ((evt: LifecycleEvent) => void) | undefined;
  const announceSpy = vi.fn(async () => true);

  return {
    announceSpy,
    beginPendingWait() {
      let resolve!: (value: WaitResult) => void;
      const promise = new Promise<WaitResult>((res) => {
        resolve = res;
      });
      pendingWait = { promise, resolve };
    },
    getPendingWait() {
      return pendingWait;
    },
    resolvePendingWait(value: WaitResult) {
      pendingWait?.resolve(value);
      pendingWait = null;
    },
    clearPendingWait() {
      pendingWait = null;
    },
    setLifecycleHandler(handler: (evt: LifecycleEvent) => void) {
      lifecycleHandler = handler;
    },
    getLifecycleHandler() {
      return lifecycleHandler;
    },
    clearLifecycleHandler() {
      lifecycleHandler = undefined;
    },
  };
});

vi.mock("../gateway/call.js", () => ({
  callGateway: vi.fn(async (request: unknown) => {
    const method = (request as { method?: string }).method;
    if (method === "agent.wait") {
      const pending = harness.getPendingWait();
      if (pending) {
        return await pending.promise;
      }
      return { status: "pending" };
    }
    return {};
  }),
}));

vi.mock("../infra/agent-events.js", () => ({
  onAgentEvent: vi.fn((handler: (evt: { runId: string }) => void) => {
    harness.setLifecycleHandler(handler as Parameters<typeof harness.setLifecycleHandler>[0]);
    return noop;
  }),
}));

vi.mock("../config/config.js", () => ({
  loadConfig: vi.fn(() => ({
    agents: { defaults: { subagents: { archiveAfterMinutes: 60 } } },
  })),
}));

vi.mock("./subagent-announce.js", () => ({
  runSubagentAnnounceFlow: harness.announceSpy,
}));

vi.mock("../plugins/hook-runner-global.js", () => ({
  getGlobalHookRunner: vi.fn(() => null),
}));

vi.mock("./subagent-registry.store.js", () => ({
  loadSubagentRegistryFromDisk: vi.fn(() => new Map()),
  saveSubagentRegistryToDisk: vi.fn(() => {}),
}));

describe("subagent registry lifecycle fallback behavior", () => {
  let mod: typeof import("./subagent-registry.js");

  beforeAll(async () => {
    mod = await import("./subagent-registry.js");
  });

  afterEach(() => {
    mod.resetSubagentRegistryForTests({ persist: false });
    harness.announceSpy.mockClear();
    harness.clearPendingWait();
    harness.clearLifecycleHandler();
    vi.useRealTimers();
  });

  it("uses agent.wait terminal status instead of provisional lifecycle error", async () => {
    harness.beginPendingWait();
    mod.registerSubagentRun({
      runId: "run-wait-source-of-truth",
      childSessionKey: "agent:main:subagent:wait-source-of-truth",
      requesterSessionKey: "agent:main:main",
      requesterDisplayKey: "main",
      task: "wait source of truth",
      cleanup: "keep",
    });

    const lifecycleHandler = harness.getLifecycleHandler();
    expect(lifecycleHandler).toBeTypeOf("function");
    lifecycleHandler?.({
      stream: "lifecycle",
      runId: "run-wait-source-of-truth",
      data: { phase: "error", endedAt: 10, error: "attempt-1 failed" },
    });

    await Promise.resolve();
    expect(harness.announceSpy).not.toHaveBeenCalled();

    harness.resolvePendingWait({
      status: "ok",
      startedAt: 20,
      endedAt: 30,
    });
    await vi.waitFor(() => {
      expect(harness.announceSpy).toHaveBeenCalledTimes(1);
    });
    const announceParams = harness.announceSpy.mock.calls[0]?.[0] as {
      outcome?: { status?: string };
    };
    expect(announceParams.outcome?.status).toBe("ok");
  });

  it("falls back to provisional lifecycle outcome when agent.wait never resolves", async () => {
    vi.useFakeTimers();
    harness.beginPendingWait();
    mod.registerSubagentRun({
      runId: "run-provisional-fallback",
      childSessionKey: "agent:main:subagent:provisional-fallback",
      requesterSessionKey: "agent:main:main",
      requesterDisplayKey: "main",
      task: "provisional fallback",
      cleanup: "keep",
    });

    const lifecycleHandler = harness.getLifecycleHandler();
    expect(lifecycleHandler).toBeTypeOf("function");
    lifecycleHandler?.({
      stream: "lifecycle",
      runId: "run-provisional-fallback",
      data: { phase: "error", endedAt: 100, error: "gateway disconnected" },
    });

    await Promise.resolve();
    expect(harness.announceSpy).not.toHaveBeenCalled();

    await vi.advanceTimersByTimeAsync(30_001);
    await Promise.resolve();
    await Promise.resolve();

    expect(harness.announceSpy).toHaveBeenCalledTimes(1);
    const announceParams = harness.announceSpy.mock.calls[0]?.[0] as {
      outcome?: { status?: string; error?: string };
    };
    expect(announceParams.outcome?.status).toBe("error");
    expect(announceParams.outcome?.error).toBe("gateway disconnected");
  });
});
