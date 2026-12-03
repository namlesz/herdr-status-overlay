const RECORD = "overlay/pi-background";
const CHECK_MS = 60_000;
const MAX_AGE_MS = 30 * CHECK_MS;
const JOB_ID = /^bg\d+$/;

function finishedJob(message) {
  const headline = message?.details?.headline;
  if (message?.customType !== "background-job" || typeof headline !== "string") return;
  return /^(bg\d+) (?:exited (?:-?\d+|null)|killed|failed) · /.exec(headline)?.[1];
}

export default function piBackgroundOverlay(pi) {
  if (!/^t[0-9a-z]{1,31}$/.test(process.env.HC_TERMINAL_ID ?? "") ||
      process.env.PI_SUBAGENT_CHILD === "1" || !process.stdout.isTTY) return;

  const jobs = new Map();
  let session;
  let timer;
  let reporting = false;

  function report(active) {
    reporting = active;
    // A named record leaves Pi's root status and Herdr's turn/read receipts alone.
    process.stdout.write(`\x1b]7501;state=${active ? "working" : "clear"}:id=${RECORD}${active ? ":app=pi-background" : ""}\x1b\\`);
  }

  function resume() {
    // Pi clears named records when suspended and only restores its own root.
    if (reporting) report(true);
  }

  function update() {
    const active = jobs.size > 0;
    if (active !== reporting) report(active);
    if (!active) {
      clearTimeout(timer);
      timer = undefined;
    } else if (!timer) {
      timer = setTimeout(checkHistory, CHECK_MS).unref();
    }
  }

  function checkHistory() {
    timer = undefined;
    if (!session) return;
    // Idle cancellations can bypass the message hooks but still enter the session branch.
    const branch = session.manager.getBranch();
    for (let i = branch.length - 1; i >= 0 && jobs.size; i--) {
      const entry = branch[i];
      if (entry.type !== "custom_message" || !(Date.parse(entry.timestamp) >= session.startedAt)) continue;
      jobs.delete(finishedJob(entry));
    }
    // shortcut: the package has no live snapshot; stop claiming unconfirmed activity after 30 minutes.
    const cutoff = Date.now() - MAX_AGE_MS;
    for (const [id, startedAt] of jobs) if (startedAt <= cutoff) jobs.delete(id);
    update();
  }

  function onMessage(message) {
    if (session && jobs.delete(finishedJob(message))) update();
  }

  pi.on("session_start", (_event, ctx) => {
    if (ctx.mode !== "tui") return;
    session = { manager: ctx.sessionManager, startedAt: Date.now() };
    report(false); // Remove a stale record, including after reload without pi-background.
    process.on("SIGCONT", resume);
  });

  pi.on("tool_execution_end", ({ toolName, result, isError }) => {
    if (!session || isError || (toolName !== "bg_run" && toolName !== "bash")) return;
    const source = pi.getAllTools().find(({ name }) => name === toolName)?.sourceInfo?.source;
    if (!/^npm:pi-background(?:@.+)?$/.test(source ?? "")) return;
    // A real handoff has no structured result; ordinary Bash output can imitate its text.
    if (toolName === "bash" && result?.structuredContent !== undefined) return;
    const content = result?.content?.[0];
    const id = toolName === "bg_run" ? result?.details?.id
      : content?.type === "text" && /^Still running after [^\n]+?, so it moved to the background as (bg\d+)\./.exec(content.text)?.[1];
    if (typeof id !== "string" || !JOB_ID.test(id) || jobs.has(id)) return;
    jobs.set(id, Date.now());
    update();
  });

  pi.on("before_agent_start", (event) => {
    if (event.messageType === "custom") onMessage(event.message);
  });
  pi.on("message_end", ({ message }) => {
    if (message.role === "custom") onMessage(message);
  });

  pi.on("session_shutdown", () => {
    process.off("SIGCONT", resume);
    session = undefined;
    jobs.clear();
    update();
  });
}
