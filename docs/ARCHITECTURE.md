# Architecture

## Runtime

```text
Pi adapter (optional) → own terminal label → existing Herdr core
existing Herdr core → OverlayCore → OverlayApp (AppKit)
```

- [OverlayCore](../Sources/OverlayCore) owns socket discovery, RPC, event reduction, agent status and completion rules, and the model. The active path is [CoreEventSource](../Sources/OverlayCore/CoreEventSource.swift); the generic polling code is not the active source of terminal status.
- [OverlayApp](../Sources/OverlayApp) owns process startup, the AppKit panel and its interaction with the macOS session. [OverlaySelfCheck](../Sources/OverlaySelfCheck) exercises core behavior without a visible window.
- The [Pi adapter](PI.md) is optional. Its label travels through the same Herdr event stream as the other terminal data; the helper does not talk directly to Pi.

## Contracts to preserve

- The helper is a read-only Herdr observer. Connect only to an existing same-user Unix socket, discovered from [the core lock file or an override](LAUNCH.md#core-socket). Never use `hc` for availability checks, polling, or lifecycle: it can start core. Row clicks are an explicit user action that focuses the selected stable address in Herdr GUI; they do not mutate a terminal's status.
- RPC uses a generation-1 handshake and verifies the server PID with `server.status` once per connection. The helper exits when that core process exits, including a crash; quitting the helper does not affect core or agents.
- `events.subscribe` supplies an aggregated local and remote snapshot plus updates. `terminal.list` is not used by the active overlay. A separate PID-pinned `machine.list` connection checks remote availability at startup and every 15 seconds. A failed monitor hides remotes, not locals; a local socket reconnect does not discard remote sync readiness.
- Heartbeats keep unchanged data fresh; 45 seconds without a valid event or heartbeat invalidates the source and triggers reconnection with backoff. On reconnect, `missed`, or wake, take a new completion baseline rather than celebrating recovered `done` states. Unavailable data is not zero activity.

See [panel behavior](PANEL.md) for user-visible rules and [launch and state](LAUNCH.md) for operations.
