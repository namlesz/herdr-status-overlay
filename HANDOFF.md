# Optional mascot polish: stair ascent

The dog still climbs the stairs in four frames. To match the eight-frame descent:

1. Draw four crisp intermediate poses in `Art/dog/stairs-climb-extra-sheet.png` (1024×1024, 2×2). Match the staircase and handrail in `Art/dog/stairs-climb-sheet.png`. Use hand-drawn keyframes, not optical-flow interpolation.
2. Register the staircase corners in `stairsLandmarks` in `scripts/prepare-dog-assets.swift` and generate `stairs-climb-mid` frames.
3. Interleave them in `AutoHideStairs.leaving` in `Sources/OverlayApp/PanelController.swift`. Update the distinct frame count from 12 to 16 in `scripts/check-overlay-layout.swift`.
4. Review the contact sheet and timing using fixtures only. Run `sh scripts/check-overlay.sh` and remove this file when done.
