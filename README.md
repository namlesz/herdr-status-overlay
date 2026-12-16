# Herdr Status Overlay

A floating macOS panel for local and remote Herdr agents. See which agents are working, blocked, or finished, and jump to a pane without searching through tabs. Optional integrations show Pi background jobs and GitLab merge requests (MRs). The overlay observes an existing Herdr core; it does not start or manage it.

## Quick start

Requires macOS 13+, Swift Command Line Tools, and Herdr core and GUI. Start Herdr first, then run:

```sh
swift build -c release
bin/open-overlay
```

If needed, set `HERDR_OVERLAY_SOCKET_PATH` to an existing core socket. To move panel settings and logs, set `HERDR_OVERLAY_STATE_DIR`; otherwise they live under `$XDG_STATE_HOME/herdr-status-overlay` or `~/Library/Application Support/HerdrStatusOverlay`.

For optional login autostart, run `bin/install-autostart` after the release build. To remove it, run `bin/uninstall-autostart`.

## Controls

| Gesture | Action |
| --- | --- |
| Click an agent | Focus its pane in Herdr. |
| Click an MR | Dismiss it without changing anything in GitLab. |
| ⌘ + click an MR with a link | Copy its URL to the Mac clipboard without dismissing it. |
| ⌘ + click anywhere else | Jump to the highest-priority agent (blocked, unread done, then working), or activate Herdr when idle. |
| Drag the dog | Move the panel. |
| Right-click the dog or badge | Open the same controls as the menu bar icon, including auto-hide, position, size, and badge opacity. |

## Optional Pi integration

In a Herdr-managed terminal on each machine that runs Pi, enable background-job reporting for `pi-background`:

```sh
pi -e /absolute/path/to/herdr-status-overlay/integrations/pi-background-overlay.mjs
```

`pi-subagents` already reports its own jobs. A job that cannot be confirmed from Pi history stops displaying after about 30 minutes.

## Optional GitLab Merge Request watcher (via Herdr SSH)

If your corporate GitLab lives behind a VPN on a remote Windows machine connected to Herdr, you can enable a lightweight watcher for open Merge Requests **created by you** (`scope=created_by_me`). The GitLab token stays on the Windows machine; the overlay polls it periodically via `hc exec --on <machine>` only while that machine is `connected` in Herdr.

1. Copy [`integrations/gitlab-mr-check.ps1`](integrations/gitlab-mr-check.ps1) (zero-dependency PowerShell 5.1/7+, inherits Windows corporate CA certificates) to the Windows machine (you can push it directly over Herdr):

```sh
hc file write --on <machine> C:/Users/<user>/.herdr/gitlab-mr-check.ps1 < integrations/gitlab-mr-check.ps1
```

2. On Windows, authenticate with `glab auth login` (auto-detected per host) or set `GITLAB_TOKEN` (read-only `read_api` scope is enough). The script requires `https://` and blocks HTTP redirects so `PRIVATE-TOKEN` is never sent off-origin. Verify with a dry run:

```sh
hc exec --on <machine> -- powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:/Users/<user>/.herdr/gitlab-mr-check.ps1 -GitLabUrl https://gitlab.company.local
```

3. On macOS, create `gitlab-mr.json` inside your overlay state directory (default `~/Library/Application Support/HerdrStatusOverlay/gitlab-mr.json`, or set `HERDR_OVERLAY_MR_CONFIG_PATH`):

```json
{
  "enabled": true,
  "machine": "work-win",
  "scriptPath": "C:/Users/you/.herdr/gitlab-mr-check.ps1",
  "gitlabUrl": "https://gitlab.company.local",
  "pollIntervalSeconds": 90,
  "timeoutSeconds": 45
}
```

Restart the overlay after editing the config. When upgrading, also replace the Windows checker so it returns `web_url`. Existing dismissals are preserved. Old notification settings are ignored.

- For PowerShell 7, replace `scriptPath` with `"command": ["pwsh", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "C:/Users/you/.herdr/gitlab-mr-check.ps1", "-GitLabUrl", "https://gitlab.company.local"]`. Keep the matching top-level `gitlabUrl` for link validation.
- Omit `machine` to run locally. For remote execution, set `hcBinPath` to override discovery via `HERDR_HC_BIN_PATH`, `PATH`, or `~/.local/bin/hc`.
- Polling intervals are clamped to 30–3600 seconds and timeouts to 5–120 seconds.

### What it reports

- **Blocking / action needed (orange badge):** unresolved review threads where the latest reply is from someone else, new top-level comments on non-mergeable MRs, requested changes, failed pipelines, or merge conflicts / needs rebase.
- **Ready to merge (green badge):** non-draft MRs with no conflicts or blocking items, a green (`success`) pipeline, and at least one approval.
- **Merged (green row):** when a previously observed open MR disappears, the checker confirms its state with GitLab. A merged MR stays in the card and counter across polls and restarts until dismissed. Closed MRs and historical merges are ignored.
- **Low API load:** the checker follows `X-Next-Page` pagination and caches unchanged MRs locally (checkpointed on disk), refreshing automatically on MR updates, volatile/in-flight/failed pipelines, or every 5 minutes.

### Using the MR card

The counter keeps the overlay visible while MRs need attention. There are no system notifications. Click a row to dismiss it until a new signal appears, such as a new comment or another failed pipeline. Dismissals are saved in `gitlab-mr-state.json`. Use the menu bar or right-click menu to refresh or restore dismissed MRs.

Hold ⌘ over a linked row to see the copy icon. Click while holding ⌘ and the row briefly shows **Link copied**. Copying is local: it does not run a remote command or open a browser. In an RDP session with clipboard sharing enabled, paste into the Windows browser with Ctrl+V.

Only HTTPS links under the configured `gitlabUrl` with the matching MR number are eligible. Rows without a valid link, including older saved merges, keep the usual ⌘ + click shortcut to Herdr.

## Mascot interactions

Hover over the expanded list and the dog points to it while a small marker pulses. The usual animations pause until the pointer leaves the list; STOP always takes priority. You can still drag the dog to move the overlay.

After at least a minute away from Herdr, the dog greets you on return if the overlay is visible; if an agent is blocked, it points toward the list without hiding the STOP sign. During a pair scene, petting shows a small heart cue instead of replacing both dogs.

When no agents are working or blocked, the dog holds a blue ball while Herdr reports any unread result. Three rapid pets trigger a somersault with floating hearts. With Reduce Motion on, reactions use still poses. The overlay uses pointer events inside its own panel and whether Herdr is frontmost. It does not capture the screen or monitor global keystrokes.

## Deployment

Use `bin/deploy-overlay` to build, inspect, apply, and roll back the Mac overlay (`mac`) and optional Windows GitLab MR checker (`windows`).

```sh
# Inspect Git SHA/dirty state, artifact SHA-256 checksums, LaunchAgent state, and remote checker sync
bin/deploy-overlay status

# Build release and deploy selected components (default: mac, plus windows when enabled in gitlab-mr.json)
bin/deploy-overlay apply --components mac,windows

# Preview without building, writing, or restarting
bin/deploy-overlay apply --dry-run

# Restore the previous verified release (or a specific release ID)
bin/deploy-overlay rollback
bin/deploy-overlay rollback --to <release-id>
```

- **Version history & rollback:** Every `apply` records Git SHA, dirty status, and artifact SHA-256 checksums in `<state>/deployments/current.json` and saves verified snapshots (including pre-deploy backups) under `<state>/deployments/releases/<id>/`. `rollback` verifies snapshot checksums before touching the Mac binary or remote Windows script.
- **Component targeting & flags:** Pass `--components mac`, `--components windows`, or `--components all`; use `--skip-build`, `--no-restart`, `--require-clean`, `--local-only` (for `status`), or `--json` for machine-readable output.
- **LaunchAgent & Windows safety:** Mac restarts only touch a LaunchAgent plist belonging to this checkout (`dev.herdr.status-overlay`, never following symlinks). Windows deployments use `gitlab-mr.json` (or `--machine` / `--remote-path` / `--hc-bin`), upload via `hc file write`, and verify the remote SHA-256 after writing.
- **Push reminder:** When `apply` runs with unpushed commits ahead of upstream, it prints a one-time reminder to consider `git push` after user confirmation without repeating it for the same commit.

## Local checks and art

Run `sh scripts/check-overlay.sh` (requires Node.js for the Pi check). Use fake Herdr and launch fixtures only, as described in [AGENTS.md](AGENTS.md).

Regenerate mascot frames with `swift scripts/prepare-dog-assets.swift`. Use the approved references in [`Art/dog`](Art/dog), and review `.build/dog-contact-sheet.png` on both backgrounds after art changes.
