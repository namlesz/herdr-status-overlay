# Ideas & Deferred

## GitLab Merge Request Watcher

- **Click notification to open the Merge Request on the remote Windows machine**
  - **Goal:** clicking a macOS MR notification opens that MR's page in the browser on the configured Windows Herdr machine (where the corporate GitLab VPN lives).
  - **Implementation notes:**
    - Include `web_url` in `integrations/gitlab-mr-check.ps1` output and strictly validate in `MergeRequestParser` that it uses `https://` and matches the configured GitLab host.
    - `/usr/bin/osascript` notifications do not expose click callbacks; handling notification clicks will require `UNUserNotificationCenter` (with an `.app` bundle) or a clickable macOS notification helper that dispatches the URL to Windows via `hc exec --on <machine>` using safe argv (e.g. `Start-Process` / `explorer.exe` without shell interpolation).
    - Optionally support opening the MR on Windows from the expanded overlay row too (e.g. Command-click or context action), keeping plain click for dismiss.
