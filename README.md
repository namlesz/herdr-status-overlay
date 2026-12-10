# Herdr Status Overlay

A macOS floating panel for local and remote Herdr agents. The overlay observes an existing Herdr core; it does not start or manage it.

## Quick start

Requires macOS 13+, Swift Command Line Tools, and Herdr core and GUI. Start Herdr first, then run:

```sh
swift build -c release
bin/open-overlay
```

If needed, set `HERDR_OVERLAY_SOCKET_PATH` to an existing core socket. To move panel settings and logs, set `HERDR_OVERLAY_STATE_DIR`; otherwise they live under `$XDG_STATE_HOME/herdr-status-overlay` or `~/Library/Application Support/HerdrStatusOverlay`.

For optional login autostart, run `bin/install-autostart` after the release build. To remove it, run `bin/uninstall-autostart`.

## Optional Pi integration

In a Herdr-managed terminal on each machine that runs Pi, enable background-job reporting for `pi-background`:

```sh
pi -e /absolute/path/to/herdr-status-overlay/integrations/pi-background-overlay.mjs
```

`pi-subagents` already reports its own jobs. A job that cannot be confirmed from Pi history stops displaying after about 30 minutes.

## Mascot interactions

Hover over the expanded list and the dog points to it while a small marker pulses. The usual animations pause until the pointer leaves the list; STOP always takes priority. You can still drag the dog to move the overlay.

After at least a minute away from Herdr, the dog greets you on return if the overlay is visible; if an agent is blocked, it points toward the list without hiding the STOP sign. During a pair scene, petting shows a small heart cue instead of replacing both dogs.

When no agents are working or blocked, the dog holds a blue ball while Herdr reports any unread result; double-click (or Command-click) the dog to open that unread agent directly. Clicking the dog while STOP is shown, or clicking a status counter pill in the compact badge, jumps straight to the matching agent. Three rapid pets trigger a happy somersault with floating hearts, and right-clicking the dog or badge opens the same controls as the menu bar icon (including live sliders and `Auto` corner-following panel position). The overlay uses pointer events inside its own panel and whether Herdr is frontmost. It does not read the screen or keyboard. With Reduce Motion on, reactions use still poses.

## Local checks and art

Run `sh scripts/check-overlay.sh` (requires Node.js for the Pi check).

Regenerate mascot frames with `swift scripts/prepare-dog-assets.swift`. Use the approved references in [`Art/dog`](Art/dog), and review `.build/dog-contact-sheet.png` on both backgrounds after art changes.
