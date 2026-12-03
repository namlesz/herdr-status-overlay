import assert from "node:assert/strict";
import { test } from "node:test";
import adapter from "../integrations/pi-background-overlay.mjs";

const CLEAR = "\x1b]7501;state=clear:id=overlay/pi-background\x1b\\";
const WORK = "\x1b]7501;state=working:id=overlay/pi-background:app=pi-background\x1b\\";
const MINUTE = 60_000;

function mockPi() {
  const hooks = new Map();
  const branch = [];
  let reads = 0;
  let source = "npm:pi-background@0.4.8";
  const pi = {
    on: (event, fn) => hooks.set(event, fn),
    getAllTools: () => ["bg_run", "bash"].map((name) => ({ name, sourceInfo: { source } })),
  };
  function call(event, args, mode = "tui") {
    hooks.get(event)?.(args, { mode, sessionManager: { getBranch: () => { reads++; return branch; } } });
  }
  return {
    pi, hooks, branch, call, setSource: (s) => { source = s; }, get reads() { return reads; },
    start: (mode) => call("session_start", {}, mode),
    run: (id, isError = false) => call("tool_execution_end", { toolName: "bg_run", isError, result: { details: { id } } }),
  };
}

const backgroundMessage = (headline) => ({ role: "custom", customType: "background-job", details: { headline } });

test("Pi adapter publishes only active OSC, recovers missed finishes, and bounds stale work", (t) => {
  const stdout = process.stdout;
  const savedTTY = Object.getOwnPropertyDescriptor(stdout, "isTTY");
  const env = ["HC_TERMINAL_ID", "PI_SUBAGENT_CHILD"];
  const savedEnv = env.map((key) => process.env[key]);
  t.after(() => {
    if (savedTTY) Object.defineProperty(stdout, "isTTY", savedTTY);
    else delete stdout.isTTY;
    for (const [i, key] of env.entries()) {
      if (savedEnv[i] === undefined) delete process.env[key];
      else process.env[key] = savedEnv[i];
    }
  });
  const writes = [];
  const write = stdout.write.bind(stdout);
  t.mock.method(stdout, "write", (text, ...args) => {
    if (!String(text).startsWith("\x1b]7501;")) return write(text, ...args);
    writes.push(text);
    return true;
  });
  Object.defineProperty(stdout, "isTTY", { configurable: true, value: true });
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: MINUTE });
  const tick = () => t.mock.timers.tick(MINUTE);

  delete process.env.PI_SUBAGENT_CHILD;
  process.env.HC_TERMINAL_ID = "not-a-terminal";
  const ignored = mockPi();
  adapter(ignored.pi);
  assert.equal(ignored.hooks.size, 0);
  process.env.HC_TERMINAL_ID = "t7";
  process.env.PI_SUBAGENT_CHILD = "1";
  adapter(ignored.pi);
  assert.equal(ignored.hooks.size, 0);
  delete process.env.PI_SUBAGENT_CHILD;
  Object.defineProperty(stdout, "isTTY", { configurable: true, value: false });
  adapter(ignored.pi);
  assert.equal(ignored.hooks.size, 0);
  Object.defineProperty(stdout, "isTTY", { configurable: true, value: true });
  const headless = mockPi();
  adapter(headless.pi);
  headless.start("print");
  headless.run("bg1");
  headless.call("session_shutdown");
  assert.deepEqual(writes, []);

  const pi = mockPi();
  adapter(pi.pi);
  pi.start();
  pi.run("bg0", true);
  pi.run("bg0\n");
  pi.setSource("npm:pi-background-tasks");
  pi.run("bg0");
  pi.setSource("npm:pi-background");
  const spoof = "Still running after 2m00s, so it moved to the background as bg99. You will be notified when it exits.";
  pi.call("tool_execution_end", { toolName: "bash", isError: false, result: {
    content: [{ type: "text", text: spoof }], structuredContent: { output: spoof, exit_code: 0 },
  } });
  assert.deepEqual(writes, [CLEAR]);

  pi.run("bg1");
  pi.run("bg1");
  pi.call("tool_execution_end", { toolName: "bash", isError: false, result: { content: [{ type: "text",
    text: "Still running after 2m00s, so it moved to the background as bg2. You will be notified when it exits.\nprivate output" }] } });
  pi.call("message_end", { message: backgroundMessage("bg1 matched /ready/") });
  pi.call("before_agent_start", { messageType: "custom", message: backgroundMessage("bg1 exited 0 · 20s") });
  assert.deepEqual(writes, [CLEAR, WORK]);
  pi.call("message_end", { message: backgroundMessage("bg2 failed · 2m") });
  assert.deepEqual(writes, [CLEAR, WORK, CLEAR]);
  tick();
  assert.equal(pi.reads, 0);

  pi.run("bg3");
  pi.branch.push({ ...backgroundMessage("bg3 killed · 2s"), type: "custom_message", timestamp: new Date(0).toISOString() });
  tick();
  assert.deepEqual(writes.slice(-2), [CLEAR, WORK]);
  pi.branch.push({ ...backgroundMessage("bg3 killed · 20s"), type: "custom_message", timestamp: new Date().toISOString() });
  tick();
  assert.equal(writes.at(-1), CLEAR);
  assert.equal(pi.reads, 2);

  pi.run("bg4");
  for (let i = 0; i < 29; i++) tick();
  assert.equal(writes.at(-1), WORK);
  tick();
  assert.equal(writes.at(-1), CLEAR);
  pi.run("bg5");
  process.emit("SIGCONT");
  assert.deepEqual(writes.slice(-2), [WORK, WORK]);
  pi.call("session_shutdown");
  assert.deepEqual(writes.slice(-3), [WORK, WORK, CLEAR]);
  const reads = pi.reads;
  tick();
  assert.equal(pi.reads, reads);
});
