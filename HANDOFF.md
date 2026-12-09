# Handoff: Crisp Hand-Drawn Dog Mascot Animations (`herdr-status-overlay`)

## Direction & User Decision (Option 2 — Crisp Keyframes, NO Optical Flow)
- **Approved approach**: Classic 2D hand-drawn cel animation — **more crisp AI-drawn 512×512 PNG keyframes** (8–20 beats per scene, closed seamless loops, deterministic anchor/scale locking) + **smooth procedural motion** (60 Hz `celebrating` parabolic hop; 20 Hz power-saving idle `sleeping` sinusoidal breathing & `zZZ`) + **lazy bounded LRU frame cache** (`DogArt`, max 48 decoded frames).
- **Explicitly rejected**: Optical-flow frame interpolation (`MascotInterpolator.swift`) was built, tested live, and **rejected by the user** because optical-flow warping smears/melts hand-drawn cartoon outlines. It has been completely removed — **do not reintroduce morphing/warping interpolation**.

---

## Current Repository State (Committed & Pushed on `feat/smoother-mascot-animations`)
Work is committed on branch **`feat/smoother-mascot-animations`** (`origin/feat/smoother-mascot-animations`, 2 commits ahead of `main` @ `abe338a`):
- `51c8e36` — denser hand-drawn solo/pair animation loops, anchor locking, continuous 60 Hz solo/pair playback, lazy LRU cache, and initial `HANDOFF.md`.
- `af172c3` — stabilized `pair-tug` / `pair-fetch` back to their 4 original base frames, throttled idle `sleeping` redraws from 60 Hz to 20 Hz, and tightened `MascotSequence` validation & static sequence caching.

Dog assets pass (`154 dog assets match`) and `OverlaySelfCheck` assertions match the current sequences (`sh scripts/check-overlay.sh`).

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
- **Pair animations (engine migrated to continuous 60 Hz + first 2 extra sheets active, 2 staged for re-anchoring)**:
  - Migrated `PairActivity`, `pair-enter`, `pair-exit`, and `MascotPairAnimation` from legacy 8 Hz ticks to continuous `MascotSequence` + `advance(by:visible:)`, unified onto `PanelController`'s single animation timer (preserving offscreen deferral, early-entry cancel, cycle-boundary exit, STOP interruption, `PairActivityBag`, Reduce Motion).
  - **Actively playing 8 keyframes + anchor locking**: `pair-chase` (`pair-chase-extra-sheet.png` with smooth front-3/4 Papillon turns) and `pair-hop` (`pair-hop-extra-sheet.png`).
  - **Staged / mitigated on 4 base frames (`af172c3`)**: `pair-tug` (`pair-tug-extra-sheet.png`) and `pair-fetch` (`pair-fetch-extra-sheet.png`) keep their mid assets in the repo, but playback (`PairActivity.tug` / `PairActivity.fetch`) and base PNGs (`pair-tug-1..3.png`, `pair-fetch-1..3.png`) were reverted to their original 4 stable cuts (`cycleDuration: 1.0`, `activityDuration: 4.0`) to eliminate live shaking until the mid frames are re-anchored (tracked by `shortcut:` comments in `MascotMood.swift` and `prepare-dog-assets.swift`).
  - Added deterministic anchor locking in `scripts/prepare-dog-assets.swift` for `pair-dig` (dirt mound), `pair-splash` (blue kiddie pool), `pair-enter` & `pair-exit` (stationary left cream dog paws), plus analytical non-clipping `transformClamped`.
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

## Remaining Work (Paused on Image-Gen Quota — resets ~2026-12-09 14:45 CET)

### 1. Audit Two-Dog (`pair-*`) Graphics & Replace Overly Static Scenes (User Feedback)
- **Observation**: The current two-dog animations feel too static — very little visible action or lively movement happens across the frames.
- **Action (before spending quota on extra mid-frames)**:
  - Review all existing `pair-*` scenes (`pair-chase`, `pair-tug`, `pair-fetch`, `pair-wrestle`, `pair-hop`, `pair-dig`, `pair-splash`, `pair-steal`) as a set and identify which scenes feel too stiff/static.
  - Replace static scenes with noticeably **livelier, more dynamic action** (bigger silhouette changes, clearer playful interaction/motion arcs, expressive ears/tails/leaps/props) rather than only adding in-betweens to near-static poses.
  - Keep stationary anchors/baselines coherent where appropriate so livelier motion reads as energetic play rather than jitter.

### 2. Re-anchor & Re-enable 8-Frame `pair-tug` and `pair-fetch` (Mitigated on 4 Stable Frames)
- **Status (`af172c3`)**: Live jitter/shaking reported by the user has been **mitigated** by reverting `PairActivity.tug` and `PairActivity.fetch` (and base PNGs `pair-tug-1..3`, `pair-fetch-1..3`) back to their original 4 stable frames (`cycleDuration: 1.0`, `activityDuration: 4.0`). Both extra sheets and `pair-{tug,fetch}-mid-0..3.png` remain in the repo with `shortcut:` comments in `Sources/OverlayCore/MascotMood.swift` and `scripts/prepare-dog-assets.swift`.
- **Root cause & fix**:
  - The `pair-tug` and `pair-fetch` mid frames currently sit **up to 80 px off the shared ground line** because `scripts/prepare-dog-assets.swift` uses full-width `pawsAnchorMap` (`yMin: 365` / `375`) across both dogs, which includes moving front paws, the moving blue ball, height shifts between crouched play-bow and upright stances, and scale differences between the base sheet and `*-extra-sheet.png`.
  - Fix by inspecting per-frame offsets/scales across all 8 frames of `pair-tug` and `pair-fetch`, locking strictly to the **stationary hind paws** (or explicit per-dog hind-paw x-bands + exact shared ground `maxY` baseline and matched dog heights rather than total opaque area), and visually verifying zero frame-to-frame shake on dark/light backgrounds.
  - Once re-anchored, wire the 8-frame sequences back into `PairActivity.tug` and `PairActivity.fetch`, remove the `shortcut:` comments, and update `Sources/OverlaySelfCheck/main.swift` to expect 8 frames for both scenes.

### 3. Fix & Upgrade `pair-wrestle` (Highest Art Priority)
- **Problem in existing `Art/dog/pair-wrestle-sheet.png`**:
  - Cell 0 (TL) is clean (cream dog on left play-bowing facing right, Papillon on right rearing up playfully).
  - Cell 1 (TR) **teleports/swaps the two dogs' sides** (Papillon left, cream dog right).
  - Cell 2 (BL) flips the cream dog's facing left.
  - Cell 3 (BR) has a **visible AI glitch (extra third rump/tail behind the cream dog's head)**.
- **Action**:
  - Redraw `Art/dog/pair-wrestle-sheet.png` keeping cell 0's coherent layout (cream dog always on left facing right, Papillon always on right/front) across all 4 base keyframes.
  - Generate `Art/dog/pair-wrestle-extra-sheet.png` (4 in-between poses) for an 8-frame coherent play-wrestle loop (~7–8 fps) with paw/baseline alignment in `scripts/prepare-dog-assets.swift`.

### 4. Generate Extra Sheets for the Remaining 5 Pair Scenes (4 → 8 frames each)
1. **`pair-steal`** (`Art/dog/pair-steal-extra-sheet.png` — highest loop-closure priority):
   - Currently snaps from bounding with the red bone on the far right (`pair-steal-3`) back to calm standing with bone in the middle (`pair-steal-0`).
   - Add 4 midpoints / loop-closing frames (lunge for bone, playful chase start, lowering bone, trotting/nudging bone back between the dogs into `pair-steal-0`). Wire into `PairActivity.steal.sequence` (~7–8 fps).
2. **`pair-splash`** (`Art/dog/pair-splash-extra-sheet.png`):
   - In `pair-splash-sheet.png`, the Papillon flips from facing left (cells 0–1) to facing right (cells 2–3).
   - Generate 4 midpoints bridging the splash arcs AND smooth front-3/4 Papillon turns (`1→2` and `3→0`), just like `pair-chase-extra-sheet.png`. Lock to the blue pool via `splashAnchorMap`. Wire into `PairActivity.splash.sequence` (~8 fps).
3. **`pair-dig`** (`Art/dog/pair-dig-extra-sheet.png`):
   - Existing 4 frames are very consistent (note: `pair-dig-sheet.png` has thin black border dividers on the cell edges that `key()`'s 4 px outer edge crop removes; `key()` does **not** strip interior black lines, so generate extra sheets on pure flat `#00FF00` with no grid lines).
   - Generate 4 midpoints (`0→1`, `1→2`, `2→3` head dipping into dirt shower, `3→0` smooth head-lift recovery as dirt settles). Lock dirt mound via `pairDigAnchorMap`. Wire into `PairActivity.dig.sequence` (~8 fps).
4. **`pair-enter`** (`Art/dog/pair-enter-extra-sheet.png`):
   - Currently the Papillon pops in fully on frame 1.
   - Generate 4 midpoints (especially `0→1` where the Papillon peeks/trots halfway in from the right edge, `1→2` mid-stride, `2→3` slowing to stand).
   - **Invariant**: `pair-enter-0` MUST stay cream-dog-only (early cancellation before the friend appears relies on the first frame / first quarter having no friend; adjust the `< cycleDuration / 4.0` threshold in `MascotPairAnimation.setActive` if `enterSequence` grows to 7–8 frames so cancellation still matches the solo-only opening beat). Keep cream dog paw-locked on left (`xMax: 300`).
5. **`pair-exit`** (`Art/dog/pair-exit-extra-sheet.png`):
   - Generate 4 midpoints (`0→1` Papillon turning right, `1→2` trotting right, `2→3` Papillon trotting partially past right edge before disappearing cleanly into `pair-exit-3`). Keep cream dog paw-locked on left (`xMax: 300`).

### 5. Optional Polish, Feature Ideas & Cleanup
- **`blocked`** (`Art/dog/blocked-extra-sheet.png`, optional): add a half-blink and clean tail wag without the baked-in motion-blur streaks on `blocked-3`.
- **`stairs-climb` / `stairs-descend`** (optional): add 4 midpoints each if the 4-frame auto-hide staircase transition looks too steppy.
- **Tempo tuning**: fine-tune `cycleDuration` / `weights` on any 8-frame scene after live visual review (purely in `Sources/OverlayCore/MascotMood.swift`).
- **Pi code-review findings**: all 9 findings from `rev1-pi` (`PairEntryGate` late deadline, solo pause on hide/hover, memoized failed frame loads, empty-cell & zero-overlap anchor guards, thumbnail contact sheet, non-empty sequence & large-delta safety, dead selector cleanup, handoff accuracy) have been fixed.
- **Merge & cleanup**: merge `feat/smoother-mascot-animations` into `main` once the remaining scenes are complete (and delete or archive `HANDOFF.md`).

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
