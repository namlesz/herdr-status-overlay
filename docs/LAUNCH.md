# Launch, configuration, and state

See the [quick start](../README.md#quick-start) for the release build. `bin/open-overlay` starts the release helper in the background and returns immediately. Herdr core must already be running.

## Core socket

The helper finds the existing socket through `$XDG_STATE_HOME/herdr-core/$HC_SESSION/core.lock`. Defaults are `~/.local/state` and session `default`. Set `HERDR_OVERLAY_SOCKET_PATH` to override socket discovery.

## Local settings and logs

The overlay state directory is selected in this order:

1. `HERDR_OVERLAY_STATE_DIR`
2. `$XDG_STATE_HOME/herdr-status-overlay`
3. `~/Library/Application Support/HerdrStatusOverlay`

The directory contains `panel.json`, `overlay.log` and the private instance lock that prevents duplicate helpers.

If no destination `panel.json` exists, startup copies the previous plugin's `herdr/plugins/local.status-overlay/panel.json` from `$XDG_STATE_HOME` (default `~/.local/state`). This also applies to an explicit state directory. A failed copy stops startup; the original is never used as writable state.

## Login autostart

Optional and passive. With a release build available:

```sh
bin/install-autostart
bin/uninstall-autostart
```

The supervisor watches for an existing core, retries failed helper starts, and starts only one successful helper per observed core PID. If the helper is quit manually, it waits for a new core PID before starting another. It never starts core, opens a terminal, or focuses an app.

For safe validation, use the [launch and autostart checks](TESTING.md), not a real LaunchAgent installation.
