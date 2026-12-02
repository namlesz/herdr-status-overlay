# Pi background jobs

In a Herdr-managed terminal, start Pi with the adapter enabled:

```sh
pi -e /absolute/path/to/herdr-status-overlay/integrations/pi-background-overlay.mjs
```

Enable it on each machine where Pi runs. The terminal must be managed by Herdr and `hc` must be on Pi's `PATH`.

The adapter listens to `pi-background-tasks` and `pi-subagents`. On changes it writes only aggregate counts to its own terminal's `overlay.pi-jobs` label using `hc label`. It does not forward commands, logs or results. The native helper reads the label from the existing event stream; it never runs `hc label` itself.

The expanded Pi row can show `2 in background · 1 finished`. Running jobs keep the solo work animation active even if Pi is idle, without changing its session status, agent counts or pair activity. Clicking the row still focuses the Pi session. Other agents are unchanged.

Finished counts cover runs observed since the adapter started in the current session, including failures and cancellations. A truncated subagent snapshot makes the running count a lower bound (for example, `20+ in background`).

See [testing](TESTING.md) for adapter and label-contract changes. For Pi as a **coding harness**, not this integration, see [Pi tool workflow](PI-TOOLS.md).
