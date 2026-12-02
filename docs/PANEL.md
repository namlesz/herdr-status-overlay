# Panel behavior

## Rows and completion

- Show live, reported agents and child agents with a status, including remote terminals. Omit unreported shells, reported terminals without a status, and historical finished terminals. Preserve stable addresses. Unknown future statuses map to unknown; `error` and `blocked` share the STOP appearance.
- When both unsigned `turn` and `herdr.seen` are valid, `turn > seen` means done and `turn <= seen` means idle. Missing or malformed labels are never treated as read; raw `done` remains pending until a valid receipt or working status arrives. Working and blocked override read receipts. Only a continuous fresh transition to raw `done` celebrates; turn-only updates and recovery do not.
- Clicking a row runs the bounded `herdr-app do agent.focus --terminal <address>` command and activates the Herdr GUI bundle (`dev.herdr.app`), not a terminal emulator. A focus failure beeps.

## Auto-hide

In collapsed mode the badge beside the mascot shows working, blocked, and done counts, with a separate clock and count for running [Pi background jobs](PI.md). It disappears when fresh sources have no active statuses or background jobs; unavailable data still has an indicator.

With the pointer away and nothing requiring attention, the entire panel (including the mascot) disappears after 30 seconds. Unread results, working or blocked agents, and running Pi jobs require attention. Activity or unavailable data brings the panel back. Manual mode is unaffected.

The floating panel supports mascot animation, placement, visibility and scale settings. See [launch and state](LAUNCH.md#local-settings-and-logs) for persistence and the [art guide](../Art/dog/README.md) for animations and regeneration.
