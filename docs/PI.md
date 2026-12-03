# Pi background jobs

In a Herdr-managed terminal, start Pi with the adapter enabled:

```sh
pi -e /absolute/path/to/herdr-status-overlay/integrations/pi-background-overlay.mjs
```

Enable it on each machine where Pi runs. It runs only in an interactive Pi session in a Herdr-managed terminal.

The adapter recognizes jobs started by `npm:pi-background` (tested against the 0.4.8 contract), including `bg_run` and the package's Bash handoff. While at least one tracked job is active, it sends a named OSC 7501 `working` record. It clears only that record after the last finish or on shutdown; it never replaces Pi's root status or sends commands, logs or results. The overlay uses the same [ordinary working status](PANEL.md) for all agents' active records, including records from Claude Code and other extensions that emit their own.

`pi-subagents` reports its own OSC 7501 records. It does not need this adapter and uses the same working status, without a separate counter.

If a finish notification bypasses Pi's extension hooks, as can happen with `/bg kill`, the adapter checks Pi's current session branch once a minute while it has tracked jobs. This checks for missed finish messages, not live processes. If none appears, the adapter stops reporting an unconfirmed job after about 30 minutes, even if it is still running. Jobs already running when the adapter loads are not discovered.

The former `pi-background-tasks` and label-based job counts are no longer supported.

See [testing](TESTING.md) for adapter and OSC contract changes. For Pi as a **coding harness**, not this integration, see [Pi tool workflow](PI-TOOLS.md).
