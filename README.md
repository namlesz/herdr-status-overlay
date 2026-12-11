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

## Optional GitLab Merge Request watcher (via Herdr SSH)

If your corporate GitLab lives behind a VPN on a remote Windows machine connected to Herdr, you can enable a lightweight MR watcher for open Merge Requests **created by you** (`scope=created_by_me`). The GitLab token stays on the Windows machine; the overlay polls it periodically via `hc exec --on <machine>` only while that machine is connected.

1. Copy [`integrations/gitlab-mr-check.ps1`](integrations/gitlab-mr-check.ps1) (zero-dependency PowerShell, uses Windows system CA certificates) — or [`integrations/gitlab-mr-check.mjs`](integrations/gitlab-mr-check.mjs) if Node.js is preferred — to the Windows machine.
2. On Windows, authenticate with `glab auth login` (auto-detected) or set the `GITLAB_TOKEN` environment variable (read-only `read_api` scope is enough).
3. On macOS, create `gitlab-mr.json` inside your overlay state directory (default `~/Library/Application Support/HerdrStatusOverlay/gitlab-mr.json`, or set `HERDR_OVERLAY_MR_CONFIG_PATH`):

```json
{
  "enabled": true,
  "machine": "work-win",
  "scriptPath": "C:/Users/you/herdr/gitlab-mr-check.ps1",
  "gitlabUrl": "https://gitlab.company.local",
  "pollIntervalSeconds": 90,
  "notificationsEnabled": true,
  "notifyOnReady": true
}
```

When an MR gets an unresolved comment from someone else, a failed pipeline, a conflict, requested changes, or becomes ready to merge (green + approved), the overlay shows a counter badge, lists minimal details (`!iid`, repo, action) when expanded, and sends a native macOS notification on new changes. Click an MR row to dismiss it until its next update.

## Mascot interactions

Hover over the expanded list and the dog points to it while a small marker pulses. The usual animations pause until the pointer leaves the list; STOP always takes priority. You can still drag the dog to move the overlay.

After at least a minute away from Herdr, the dog greets you on return if the overlay is visible; if an agent is blocked, it points toward the list without hiding the STOP sign. During a pair scene, petting shows a small heart cue instead of replacing both dogs.

When no agents are working or blocked, the dog holds a blue ball while Herdr reports any unread result. Command-clicking anywhere on the overlay jumps straight to Herdr and focuses the most recent pane needing attention (blocked, then unread done, then working, or simply activates Herdr when idle). Three rapid pets trigger a happy somersault with floating hearts, and right-clicking the dog or badge opens the same controls as the menu bar icon (including live sliders and `Auto` corner-following panel position). The overlay uses pointer events inside its own panel and whether Herdr is frontmost. It does not read the screen or keyboard. With Reduce Motion on, reactions use still poses.

## Local checks and art

Run `sh scripts/check-overlay.sh` (requires Node.js for the Pi check).

Regenerate mascot frames with `swift scripts/prepare-dog-assets.swift`. Use the approved references in [`Art/dog`](Art/dog), and review `.build/dog-contact-sheet.png` on both backgrounds after art changes.
