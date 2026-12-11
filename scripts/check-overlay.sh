#!/bin/sh
set -u
cd "$(dirname "$0")/.." || exit 1

failed=0
run() {
    label=$1
    shift
    printf '\n== %s ==\n' "$label"
    if "$@"; then
        printf 'PASS: %s\n' "$label"
    else
        status=$?
        printf 'FAIL: %s (exit %s)\n' "$label" "$status" >&2
        failed=1
    fi
}

run 'Core self-check' swift run OverlaySelfCheck
run 'AppKit layout' env OVERLAY_CHECK_LARGE_LIST=0 sh scripts/check-overlay-layout.sh
run 'Dog assets' swift scripts/prepare-dog-assets.swift --check
run 'Pi adapter' node --test scripts/check-pi-background-overlay.mjs
run 'GitLab MR script' node --test scripts/check-gitlab-mr.mjs
run 'Manual launch' swift scripts/check-overlay-launch.swift
run 'Autostart' swift scripts/check-overlay-autostart.swift
exit "$failed"
