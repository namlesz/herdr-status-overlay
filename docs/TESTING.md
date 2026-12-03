# Testing

Run the smallest check that exercises the changed behavior, from the repository root. Start with this matrix; combine rows when the change crosses boundaries.

| Change | Check |
| --- | --- |
| Swift core: RPC/events, agent status, completion, settings, process runner | `swift run OverlaySelfCheck` |
| AppKit panel: layout, scrolling, scale, badges, rendering | `sh scripts/check-overlay-layout.sh` |
| Large-list rendering or performance | `OVERLAY_CHECK_LARGE_LIST=1 sh scripts/check-overlay-layout.sh` (includes the default check and the 1024-row scenario) |
| Pi adapter only | `node --test scripts/check-pi-background-overlay.mjs` |
| OSC status records or their interpretation | `swift run OverlaySelfCheck`; add the Pi adapter check if emission changes and AppKit if display changes |
| Manual launcher or helper session startup | `swift scripts/check-overlay-launch.swift` |
| LaunchAgent installer/uninstaller | `swift scripts/check-overlay-autostart.swift` |
| Mascot assets | Follow the [regeneration guide](../Art/dog/README.md); run AppKit if layout or animation presentation changes |
| Documentation only | Check links, verify documented commands against their files, and run `git diff --check`; no runtime tests |

## When to widen the scope

- Add the checks for affected consumers when touching shared contracts, startup, or build wiring. For example, a startup change that affects both manual launch and autostart needs both launch checks; add the core check if supervisor behavior changes.
- Run the full **standard** set for releases or when the impact is broad or cannot be bounded confidently: core, default AppKit, Pi adapter, manual launch, and autostart. The 1024-row scenario stays opt-in; its timing is informational, not a pass/fail performance threshold.
- Do not use real Herdr or install a real LaunchAgent to exercise these checks. Headless checks use fake Unix RPC and child processes; AppKit uses a hidden window. A passing hidden-window check is not visual verification.

For new core RPC fixtures, reuse [FakeCoreSocket.swift](../Sources/OverlaySelfCheck/FakeCoreSocket.swift). Prefer checking distinct behaviors over increasing assertion counts. Report the exact checks run, their outcomes, and any relevant checks skipped or blocked.
