# Handoff: Crisp Hand-Drawn Dog Mascot Animations (`herdr-status-overlay`)

## Direction & User Decision (Option 2 — Crisp Keyframes, NO Optical Flow)
- **Approved approach**: Classic 2D hand-drawn cel animation — **more crisp AI-drawn 512×512 PNG keyframes** (8–20 beats per scene, closed seamless loops, deterministic anchor/scale locking) + **smooth procedural motion** (60 Hz `celebrating` parabolic hop; 20 Hz power-saving idle `sleeping` sinusoidal breathing & `zZZ`) + **lazy bounded LRU frame cache** (`DogArt`, max 48 decoded frames).
- **Explicitly rejected**: Optical-flow frame interpolation (`MascotInterpolator.swift`) was built, tested live, and **rejected by the user** because optical-flow warping smears/melts hand-drawn cartoon outlines. It has been completely removed — **do not reintroduce morphing/warping interpolation**.

---

## Current Repository State (Committed, Pushed & Deployed on `feat/smoother-mascot-animations`)
- **Branch / HEAD**: `feat/smoother-mascot-animations` @ `a8352e7` (pushed to `origin/feat/smoother-mascot-animations`, deployed to live LaunchAgent `dev.herdr.status-overlay`).
- **Commits above `main` (`abe338a`)**:
  - `51c8e36` / `af172c3` / `d9e3a99` — dense solo loops, continuous 60 Hz engine, 20 Hz idle sleep throttling, lazy LRU cache, `MascotSequence` validation & static caching.
  - `48ebdc6`..`91c1710` — opt-in full-screen completion celebrations (11 CoreAnimation effects + selector menu, light-background contrast polish).
  - `a8352e7` — full pair-animation overhaul (all 10 `pair-*` scenes audited/upgraded, 4 redrawn dynamic base sheets, 5 new extra sheets, ground/hind-paw anchoring fixes, `rev2-pi` review fixes, zero `shortcut:` comments remaining).
- **Checks**: `sh scripts/check-overlay.sh` passes 6/6 (`1571/1571` core checks, AppKit layout, `163 dog assets match`, Pi adapter, manual launch, autostart).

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
    - `pair-exit` (8 frames, `pair-exit-extra-sheet.png` with front-3/4 turn, lively rightward trot, receding bound, and clean disappearance; left cream dog scale- and paw-locked; `key(..., xOffset: 20)` recovers full unclipped Papillon ear on cell `(0, 1)` across the `x=512` seam)
  - **Redrawn dynamic base sheets (replacing static/broken legacy sheets)**:
    - `pair-wrestle` (`pair-wrestle-sheet.png` redrawn fixing side-swapping, flip, and third-rump AI glitch; coherent play-bow / mid-air dodge / belly-roll / hop-back loop, scale-normalized & unclamped left-hind-paw anchored at `y=460`, 4 beats @ 5.3 fps)
    - `pair-chase` (`pair-chase-sheet.png` redrawn from static frozen pose into full-stride bounding rotary gallop for both dogs running left, 4 beats @ 7.1 fps; obsolete static `pair-chase-extra-sheet.png` removed)
    - `pair-fetch` (`pair-fetch-sheet.png` redrawn from static 15 px floor nudge into dynamic high-arc blue-ball toss, Papillon mid-air leap, return swat, and catch, left-hind-paw anchored, 4 beats @ 5.3 fps; obsolete `pair-fetch-extra-sheet.png` & `shortcut:` removed)
- **Opt-in full-screen completion celebrations (`48ebdc6`..`91c1710`)**:
  - Implemented `ConfettiTrigger`, `ConfettiBurstSpec` (`Sources/OverlayCore/Confetti.swift`), 11 CoreAnimation celebration effects (`Sources/OverlayCore/CelebrationEffects.swift` + `Sources/OverlayApp/ConfettiOverlay.swift`), and status bar selector menu (disabled by default, respects hidden panel, Reduce Motion, and 1.2 s cooldown).
  - Covered by `OverlaySelfCheck` and headless `scripts/check-overlay-layout.swift`.
- **Sequence, timer & self-check tightening (`af172c3`, `a8352e7`)**:
  - Removed unused `MascotSequence.id`, enforced explicit `precondition`s in `MascotSequence.init`, and cached `MascotActivity.sequence` / `PairActivity.sequence` statically.
  - Covered all 10 pair scenes, asset parity (`MascotFrame.allCases` ↔ bundled PNGs), and the 6-frame `enterSequence` early-cancel boundary (`0.12` cancels, `0.20` and `0.30` continue) in `Sources/OverlaySelfCheck/main.swift`.

---

## Next Agent Playbook (Resume After Image-Gen Quota Reset: ~2026-12-10 16:55 CET)

All blocking/core work is **done**. The remaining items are optional smoothness upgrades for the 3 newly redrawn 4-frame pair scenes, optional solo polish, and final merge into `main`.

### Step 1: Upgrade the 3 Redrawn Dynamic Pair Scenes (4 → 8 frames)
Generate 2×2 `#00FF00` in-between sheets (no grid lines, borders, shadows, collars, or motion-blur streaks; keep generous green margin inside every 512×512 quadrant so artwork never crosses `x=512` or `y=512`) and convert each to exact `1024×1024` lossless PNG in `Art/dog/`:

1. **`pair-wrestle`** → `Art/dog/pair-wrestle-extra-sheet.png`
   - Reference `Art/dog/pair-wrestle-sheet.png` (cream dog always on LEFT facing right, Papillon always on RIGHT facing left; NO side swaps or extra limbs).
   - 4 midpoints bridging: `0→1` (springing out of play-bow into lunge / Papillon launching dodge), `1→2` (cream dog landing paw-hover / Papillon tucking into back-roll), `2→3` (cream dog hopping back / Papillon rolling upright), `3→0` (cream dog dropping into play-bow / Papillon rearing up).
   - In `scripts/prepare-dog-assets.swift`: match scale via `cutExtraPairCells(..., matchBaseNames: ["pair-wrestle-1", "pair-wrestle-2", "pair-wrestle-3"])` (or normalized base frames) and anchor to left hind paws (`xMax: 165`, **`targetBottom: 460`** so lower front/belly-roll paws stay above the 6 px bottom margin and never clamp the anchor).
   - Wire all 8 frames into `PairActivity.wrestle` (~7.5 fps, `cycleDuration: 1.04`, `activityDuration: 4.16`).

2. **`pair-fetch`** → `Art/dog/pair-fetch-extra-sheet.png`
   - Reference `Art/dog/pair-fetch-sheet.png` (cream dog on LEFT facing right, Papillon on RIGHT facing left, one glossy blue ball).
   - 4 midpoints bridging: `0→1` (ball rising halfway up, Papillon coiling to leap), `1→2` (ball batted leftward at apex, Papillon descending, cream dog lifting paw), `2→3` (ball dropping toward cream dog's paws, Papillon landing eagerly), `3→0` (cream dog nudging ball under nose to launch toss, Papillon crouching low).
   - In `scripts/prepare-dog-assets.swift`: anchor strictly to the left cream dog's planted hind paws (`xMax: 165`, `yMin: 350`) and verify no bottom-margin clamping so the flying ball and leaping Papillon never shift the ground line.
   - Wire all 8 frames into `PairActivity.fetch` (~7.5 fps, `cycleDuration: 1.04`, `activityDuration: 4.16`).

3. **`pair-chase`** → `Art/dog/pair-chase-extra-sheet.png`
   - Reference `Art/dog/pair-chase-sheet.png` (BOTH dogs running energetically to the LEFT in every cell — do NOT flip the Papillon right).
   - 4 midpoints bridging: `0→1` (descending from stretched leap toward front-paw strike), `1→2` (compressing into tight coil), `2→3` (uncoiling hind legs for push-off), `3→0` (launching into full mid-air extended leap).
   - In `scripts/prepare-dog-assets.swift`: center horizontally at `256` and place all 8 frames along a smooth bounding gallop arc around `targetCy`.
   - Wire all 8 frames into `PairActivity.chase` (~9–10 fps, `cycleDuration: 0.80`–`0.88`, `activityDuration: 4.0`–`4.4`).

### Step 2: Optional Polish (Only If Requested or Needed)
- **`pair-enter-mid-0`**: cell `(0, 0)` of `Art/dog/pair-enter-extra-sheet.png` was vertically clipped at `x=512` and is intentionally skipped (`enterSequence` uses 6 clean frames). Optionally regenerate it as an unclipped receding/bounding entry pose if an extra beat between `pair-enter-0` and `pair-enter-1` is desired. Keep `.pairEnter0` cream-dog-only and keep `MascotPairAnimation.setActive`'s `frameIndex(at: elapsed + 1e-6) == 0` guard + `OverlaySelfCheck` cancellation assertions intact.
- **`blocked`** (`Art/dog/blocked-extra-sheet.png`): add a half-blink and clean tail wag without the baked-in motion-blur streaks on `blocked-3`.
- **`stairs-climb` / `stairs-descend`**: add 4 midpoints each if the 4-frame auto-hide staircase transition looks steppy.
- **Tempo tuning**: fine-tune `cycleDuration` / `weights` in `Sources/OverlayCore/MascotMood.swift` after live visual review.

### Step 3: Verify Every Change Rigorously
1. Run `swift scripts/prepare-dog-assets.swift` and check every new PNG passes `512×512`, `perimeter=0`, `green=0`, `opaque>0`.
2. **Visual & numeric audit** (do NOT rely only on `perimeter=0` — it does not detect mid-cell clips at `x=512` or margin-clamped anchors):
   - Inspect all updated frames side-by-side on dark & light backgrounds with a ground guideline.
   - Verify hind-paw / prop `maxY` alignment stays consistent across all frames of each grounded scene (and no frame hits `maxY == 504/505` unless intended).
3. Update `MascotFrame`, `PairActivity.sequence`, and `Sources/OverlaySelfCheck/main.swift` (assert exact frame counts for newly 8-frame scenes).
4. Run full check suite: `sh scripts/check-overlay.sh` (all 6 checks must PASS).
5. Optional: delegate a read-only code review to a Pi agent via `herdr-agent-handoff` and verify every finding.

### Step 4: Final Merge & Cleanup (When Ready / Approved by User)
- Merge `feat/smoother-mascot-animations` into `main` (and delete or archive `HANDOFF.md`).
- Only when the user asks to deploy: rebuild release binary and kickstart the LaunchAgent (commands below).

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
