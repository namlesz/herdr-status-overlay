# Handoff: Crisp Hand-Drawn Dog Mascot Animations (`herdr-status-overlay`)

## Direction & User Decision (Option 2 — Crisp Keyframes, NO Optical Flow)
- **Approved approach**: Classic 2D hand-drawn cel animation — crisp AI-drawn 512×512 PNG keyframes (closed seamless loops, deterministic anchor/scale locking) + smooth procedural motion (60 Hz `celebrating` parabolic hop; 20 Hz idle `sleeping` breathing & `zZZ`) + lazy bounded LRU frame cache (`DogArt`, max 48 decoded frames).
- **Explicitly rejected**: Optical-flow warping/morphing (`MascotInterpolator.swift`) — do not reintroduce.

---

## Completed on `main` (Working Tree Ready)
All core animations and almost all optional polish items are complete and verified (`184` bundled frames):
- **All 10 pair scenes upgraded & anchor-locked**:
  - `pair-wrestle` (8 frames, `Art/dog/pair-wrestle-extra-sheet.png`, left hind-paw locked at `y=460`, 7.7 fps)
  - `pair-fetch` (8 frames, `Art/dog/pair-fetch-extra-sheet.png`, left hind-paw locked at `y=476`, 7.7 fps)
  - `pair-chase` (8 frames, `Art/dog/pair-chase-extra-sheet.png`, smooth bounding rotary gallop arc, 9.5 fps)
  - `pair-enter` (7 unclipped frames including regenerated `pair-enter-mid-0` in `Art/dog/pair-enter-extra-sheet.png` cell `(0, 0)`, cream dog scale- & paw-locked, early-cancel guard intact)
  - `pair-tug` (8), `pair-hop` (8), `pair-dig` (7), `pair-splash` (9-beat / 8 unique), `pair-steal` (8), `pair-exit` (8)
- **Optional solo & transition polish completed**:
  - `blocked` (`Art/dog/blocked-extra-sheet.png`): crisp half-blink (`blocked-mid-0`), blur-free tail wag (`blocked-mid-1`, `blocked-mid-2`), and attentive STOP sign nudge (`blocked-mid-3`), paw-locked at `y=495`, bypassing blurry `blocked-3` in `MascotAnimation.blockedSequence`.
  - `stairs-descend` (`Art/dog/stairs-descend-extra-sheet.png`): 8-frame staircase descent wired into `AutoHideStairs.returning` with corner-aligned staircase registration (outer stair landmarks aligned; minor tread/rail differences remain between base and midpoint sheets).

---

## Remaining (1 Optional Item — Blocked by Image-Gen 429 Quota Until ~2026-12-11 15:50 CET)
1. **`stairs-climb` (`Art/dog/stairs-climb-extra-sheet.png`)**:
   - Generate a 2×2 1024×1024 `#00FF00` sheet of 4 climbing midpoints matching `Art/dog/stairs-climb-sheet.png` (same 4-step wooden staircase + handrail with 3 vertical balusters, cream dog facing right climbing smoothly up).
   - Measure staircase corners `(left, right, rightTop, base)` and add `("stairs-climb-extra-sheet", "stairs-climb-mid", ...)` to `stairsLandmarks` in `scripts/prepare-dog-assets.swift`.
   - Wire all 8 climb frames into `AutoHideStairs.leaving` in `Sources/OverlayApp/PanelController.swift` and update the distinct count (`12` → `16`) in `scripts/check-overlay-layout.swift`.
2. **Optional tempo tuning & final cleanup**:
   - Fine-tune `cycleDuration` / `weights` in `Sources/OverlayCore/MascotMood.swift` after fixture-only visual review if desired (per `AGENTS.md`).
   - Run `sh scripts/check-overlay.sh` (all 6 checks must pass).
   - Delete `HANDOFF.md` once done.
   - Only when explicitly requested by user: rebuild release (`swift build -c release`) and restart LaunchAgent (`launchctl kickstart -k gui/$(id -u)/dev.herdr.status-overlay`).

## Verification Rule (`AGENTS.md`)
Use fake Herdr and launch fixtures; do not start, stop, or interact with live Herdr, a running overlay, or a real LaunchAgent during verification.
