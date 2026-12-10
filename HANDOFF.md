# Handoff: Crisp Hand-Drawn Dog Mascot Animations (`herdr-status-overlay`)

## Direction & User Decision (Option 2 — Crisp Keyframes, NO Optical Flow)
- **Approved approach**: Classic 2D hand-drawn cel animation — **more crisp AI-drawn 512×512 PNG keyframes** (8–20 beats per scene, closed seamless loops, deterministic anchor/scale locking) + **smooth procedural motion** (60 Hz `celebrating` parabolic hop; 20 Hz power-saving idle `sleeping` sinusoidal breathing & `zZZ`) + **lazy bounded LRU frame cache** (`DogArt`, max 48 decoded frames).
- **Explicitly rejected**: Optical-flow frame interpolation (`MascotInterpolator.swift`) was built, tested live, and **rejected by the user** because optical-flow warping smears/melts hand-drawn cartoon outlines. It has been completely removed — **do not reintroduce morphing/warping interpolation**.

---

## Current Repository State (Branch `feat/smoother-mascot-animations`)
Branch **`feat/smoother-mascot-animations`** includes the animation & celebration commits above `main` (`abe338a`) plus the pair-animation overhaul (5 new extra sheets, 4 redrawn base sheets, 17 new bundled PNGs, and updated pipeline/sequences/self-checks).

Dog assets pass (`163 dog assets match`) and `OverlaySelfCheck` assertions match the current sequences (`sh scripts/check-overlay.sh`, 6/6 checks passing, 1571/1571 core checks).

### Completed
- **Solo animations (all upgraded to crisp multi-frame closed loops)**:
  - `run` (8 frames, `run-inbetweens-sheet.png` replaced, 11.1 fps)
  - `dig` (16 unique frames / 20-beat story, `dig-extra-{a,b,c}-sheet.png`, dirt-mound anchor-locked, smooth bone lift via `dig-b0`, 9.1 fps)
  - `sniff` (8 frames / 10-beat loop, `sniff-extra-sheet.png`, paw-locked, 7.1 fps)
  - `splash` (8 frames, `splash-extra-sheet.png`, pool-locked, 8.3 fps)
  - `tug` (8 frames, `tug-extra-sheet.png`, paw-locked, 8.3 fps)
  - `roll` (7 unique poses across a 9-beat loop — `roll-2` is intentionally omitted to avoid a 180° flip, `roll-extra-sheet.png`, 7.1 fps)
  - `fetch` (12 frames, `fetch-extra-{a,b}-sheet.png`, full grab → proud turn → ball-drop → crouch → trot loop, 7.7 fps)
  - `flip` (8 frames, `flip-extra-sheet.png`, parabolic somersault arc, 11.1 fps)
  - `pet` / `greeting` (3 sitting frames / 4-beat wag reusing `pet-2` from `petting-sheet.png`, 10.0 fps)
  - `sleeping` & `celebrating` (continuous procedural sinusoidal breath/`zZZ` & parabolic hop; `PanelController` throttles pure idle `sleeping` to **20 Hz** via `MascotAnimation.idleFrameInterval` when no reaction, pair ticks, or flip are active, keeping 60 Hz for all other animations)
- **Pair animations (all 10 scenes audited, upgraded, and ground/anchor-locked on 60 Hz playback)**:
  - Migrated `PairActivity`, `pair-enter`, `pair-exit`, and `MascotPairAnimation` from legacy 8 Hz ticks to continuous `MascotSequence` + `advance(by:visible:)`, unified onto `PanelController`'s single animation timer (preserving offscreen deferral, early-entry cancel, cycle-boundary exit, STOP interruption, `PairActivityBag`, Reduce Motion).
  - **Root-cause anchor fix in `scripts/prepare-dog-assets.swift`**: `cutExtraPairCells` previously centered extra frames vertically around `y = 256` while `lockAnchor` only searched `±36 px`, causing `pair-tug-mid-*`, `pair-fetch-mid-*`, and `pair-hop-mid-*` to sit 33–82 px off the ground line. Added `alignRegionBottom`, `hindPawsAnchorMap`, left-dog scale matching (`scaleRegionRef` for `pair-enter` / `pair-exit`), and unclamped hind-paw baselines (`pair-fetch`, `pair-wrestle`) so grounded/prop-anchored scenes stay steady while `pair-chase` follows a deliberate gallop arc.
  - **Multi-frame pair loops now active**:
    - `pair-tug` (8 frames, `pair-tug-extra-sheet.png` re-anchored via hind paws & shared ground baseline, `shortcut:` removed, 7.7 fps)
    - `pair-hop` (8 frames, `pair-hop-extra-sheet.png` re-anchored via hind paws & shared ground baseline, 6.25 fps)
    - `pair-dig` (7 crisp frames, redrawn lively `pair-dig-sheet.png` with no grid lines + `pair-dig-extra-sheet.png`, dirt-mound locked, 7.7 fps)
    - `pair-splash` (9-beat / 8 unique frames, `pair-splash-extra-sheet.png`, pool-locked, smooth front-3/4 Papillon turns in both directions via `pair-splash-mid-1`, 8.3 fps)
    - `pair-steal` (8 frames, `pair-steal-extra-sheet.png` adding full loop-closing bone return to `pair-steal-0`, 7.1 fps)
    - `pair-enter` (6 unclipped frames, `pair-enter-extra-sheet.png` cells TR/BL, left cream dog scale- and paw-locked; `MascotPairAnimation.setActive` early-cancel guard updated to `frameIndex(at: elapsed + 1e-6) == 0` so `.pairEnter0` stays cream-dog-only)
    - `pair-exit` (8 frames, `pair-exit-extra-sheet.png` with front-3/4 turn, lively rightward trot, receding bound, and clean disappearance; left cream dog scale- and paw-locked)
  - **Redrawn dynamic base sheets (replacing static/broken legacy sheets)**:
    - `pair-wrestle` (`pair-wrestle-sheet.png` redrawn fixing side-swapping, flip, and third-rump AI glitch; coherent play-bow / mid-air dodge / belly-roll / hop-back loop, scale-normalized & left-hind-paw anchored, 4 beats @ 5.3 fps)
    - `pair-chase` (`pair-chase-sheet.png` redrawn from static frozen pose into full-stride bounding rotary gallop for both dogs, 4 beats @ 7.1 fps; obsolete static `pair-chase-extra-sheet.png` removed)
    - `pair-fetch` (`pair-fetch-sheet.png` redrawn from static 15 px floor nudge into dynamic high-arc blue-ball toss, Papillon mid-air leap, return swat, and catch, left-hind-paw anchored, 4 beats @ 5.3 fps; obsolete `pair-fetch-extra-sheet.png` & `shortcut:` removed)
- **Opt-in full-screen confetti on agent completion**:
  - Implemented `ConfettiTrigger` & `ConfettiBurstSpec` (`Sources/OverlayCore/Confetti.swift`), `PanelState.confettiOnComplete` (`false` by default), and dedicated click-through CoreAnimation `ConfettiOverlay` (`Sources/OverlayApp/ConfettiOverlay.swift`, dual bottom-corner cannons with damped air-drag arcs + 3D paper tumble, zero per-frame CPU timer).
  - Status bar menu toggle `"Confetti"` fires a single preview burst on enable; targets the focused display (`NSScreen.main` fallback chain), fires even when another agent is `.blocked`, suppresses when panel is manually hidden (`state.visible == false`) or Reduce Motion is enabled, and coalesces burst storms via a 1.2 s cooldown.
  - Covered by `OverlaySelfCheck` and headless `scripts/check-overlay-layout.swift`.
- **Sequence & timer tightening (`af172c3`)**:
  - Removed unused `MascotSequence.id` from `MascotMood.swift` and `MascotReaction.swift`.
  - Replaced silent fallback clamping in `MascotSequence.init` with explicit `precondition`s (non-empty frames, matching positive weights, positive `cycleDuration`, `activityDuration >= cycleDuration`).
  - Cached `MascotActivity.sequence` and `PairActivity.sequence` statically (`private static let sequences`) instead of rebuilding structs on every animation tick.
  - Updated `OverlaySelfCheck` to assert 8-frame playback for `pair-chase`/`pair-hop` and 4-frame fallback for `pair-tug`/`pair-fetch`.

---

## Remaining Work (Optional In-Betweens — Paused on Image-Gen Quota)

All 10 `pair-*` scenes are now lively, coherent, glitch-free, and anchor-locked with zero `shortcut:` comments remaining. Only optional extra in-between sheets for the 3 newly redrawn dynamic base scenes (plus optional solo polish) remain once image-generation quota resets:

### 1. Optional Extra Sheets for the 3 Redrawn Dynamic Pair Scenes (4 → 8 frames)
- **`pair-wrestle`** (`Art/dog/pair-wrestle-extra-sheet.png`): add 4 in-between poses bridging the newly redrawn coherent `pair-wrestle-sheet.png` (~7–8 fps).
- **`pair-fetch`** (`Art/dog/pair-fetch-extra-sheet.png`): add 4 in-between poses bridging the newly redrawn high-arc ball-toss & leap `pair-fetch-sheet.png` (~7–8 fps), anchored to the left cream dog's hind paws (`xMax: 165`).
- **`pair-chase`** (`Art/dog/pair-chase-extra-sheet.png`): add 4 in-between poses bridging the newly redrawn left-galloping `pair-chase-sheet.png` (~9–10 fps).
- **`pair-enter`** (optional): regenerate `pair-enter-mid-0` (cell TL of `pair-enter-extra-sheet.png`) as an unclipped receding/bounding entry pose if an extra beat between `pair-enter-0` and `pair-enter-1` is desired (currently skipped so no clipped dog appears).

### 2. Optional Polish & Merge Cleanup
- **`blocked`** (`Art/dog/blocked-extra-sheet.png`, optional): add a half-blink and clean tail wag without the baked-in motion-blur streaks on `blocked-3`.
- **`stairs-climb` / `stairs-descend`** (optional): add 4 midpoints each if the 4-frame auto-hide staircase transition looks too steppy.
- **Tempo tuning**: fine-tune `cycleDuration` / `weights` on any scene after live visual review (purely in `Sources/OverlayCore/MascotMood.swift`).
- **Merge & cleanup**: merge `feat/smoother-mascot-animations` into `main` once ready (and delete or archive `HANDOFF.md`).

---

## Pipeline, Rules & Verification Quick Reference
- **Verification rule (`AGENTS.md`)**: Use fake Herdr and launch fixtures; do not interact with live Herdr, a running overlay, or a real LaunchAgent during verification.
- **Adding a new 2×2 sheet**:
  1. Generate on solid flat `#00FF00` chroma green (no grid lines, borders, shadows, collars, or motion-blur streaks).
  2. Convert to exact `1024×1024` lossless PNG in `Art/dog/`.
  3. Add scale-matched cutting + anchor locking in `scripts/prepare-dog-assets.swift` and run `swift scripts/prepare-dog-assets.swift`.
  4. Visually inspect generated cutouts in `Sources/OverlayApp/Resources/Dog/` (all must pass `512×512`, alpha present, `perimeter=0`, `green=0`, `opaque>0`).
  5. Add `MascotFrame` cases & update `MascotSequence` in `Sources/OverlayCore/MascotMood.swift`, and update checks in `Sources/OverlaySelfCheck/main.swift`.
- **Full check suite**: `sh scripts/check-overlay.sh` (6 checks: Core self-check, AppKit layout, Dog assets, Pi adapter, Manual launch, Autostart).
- **Deploy to live overlay (only when explicitly requested by user)**:
  ```sh
  swift build -c release
  launchctl kickstart -k gui/$(id -u)/dev.herdr.status-overlay
  ```
