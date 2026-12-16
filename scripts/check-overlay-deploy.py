#!/usr/bin/env python3
"""Fixture-only tests for bin/deploy-overlay (no live Herdr, overlay, or LaunchAgent)."""

import fcntl
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def run_git(repo: Path, *args: str) -> str:
    env = {
        "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
        "GIT_AUTHOR_NAME": "Test User",
        "GIT_AUTHOR_EMAIL": "test@example.com",
        "GIT_COMMITTER_NAME": "Test User",
        "GIT_COMMITTER_EMAIL": "test@example.com",
    }
    res = subprocess.run(
        ["git", *args],
        cwd=str(repo),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise AssertionError(f"git {' '.join(args)} failed: {res.stderr}")
    return res.stdout.strip()


def write_executable(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    os.chmod(path, 0o700)


def write_plist(path: Path, helper: Path, repo: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    job = {
        "Label": "dev.herdr.status-overlay",
        "ProgramArguments": [str(helper), "--watch-core"],
        "WorkingDirectory": str(repo),
        "RunAtLoad": True,
        "KeepAlive": True,
    }
    with open(path, "wb") as handle:
        plistlib.dump(job, handle, fmt=plistlib.FMT_XML, sort_keys=True)


FAKE_SWIFT = """#!/usr/bin/env python3
import os, sys
from pathlib import Path

log = Path(os.environ["FAKE_SWIFT_LOG"])
with open(log, "a", encoding="utf-8") as handle:
    handle.write(" ".join(sys.argv[1:]) + "\\n")

if os.environ.get("FAKE_SWIFT_FAIL") == "1":
    sys.stderr.write("simulated swift build failure\\n")
    sys.exit(2)

if sys.argv[1:] == ["build", "-c", "release"]:
    out_dir = Path.cwd() / ".build" / "release"
    out_dir.mkdir(parents=True, exist_ok=True)
    binary = out_dir / "HerdrStatusOverlay"
    binary.write_text(os.environ.get("FAKE_SWIFT_BINARY_BODY", "#!/bin/sh\\necho v1\\n"), encoding="utf-8")
    os.chmod(binary, 0o755)
    bundle = out_dir / "HerdrStatusOverlay_OverlayApp.bundle"
    bundle.mkdir(parents=True, exist_ok=True)
    (bundle / "dog.txt").write_text(os.environ.get("FAKE_SWIFT_BUNDLE_BODY", "bundle-v1"), encoding="utf-8")
    sys.exit(0)

sys.stderr.write(f"unexpected swift args: {sys.argv[1:]}\\n")
sys.exit(3)
"""

FAKE_LAUNCHCTL = """#!/usr/bin/env python3
import os, sys
from pathlib import Path

log = Path(os.environ["FAKE_LAUNCHCTL_LOG"])
state = Path(os.environ["FAKE_LAUNCHCTL_STATE"])
with open(log, "a", encoding="utf-8") as handle:
    handle.write(" ".join(sys.argv[1:]) + "\\n")

cmd = sys.argv[1] if len(sys.argv) > 1 else ""
if cmd == "print":
    if os.environ.get("FAKE_LAUNCHCTL_FAIL_PRINT_AFTER") == "1" and state.exists() and state.read_text() == "restarted":
        sys.stderr.write("Could not find service\\n")
        sys.exit(113)
    if state.exists():
        print("gui/501/dev.herdr.status-overlay = {\\n\\tpid = 4242\\n}")
        sys.exit(0)
    sys.stderr.write("Could not find service\\n")
    sys.exit(113)
elif cmd == "bootstrap":
    if os.environ.get("FAKE_LAUNCHCTL_FAIL_BOOTSTRAP") == "1":
        sys.stderr.write("bootstrap failed\\n")
        sys.exit(5)
    state.write_text("restarted", encoding="utf-8")
    sys.exit(0)
elif cmd == "kickstart":
    if os.environ.get("FAKE_LAUNCHCTL_FAIL_KICKSTART") == "1":
        sys.stderr.write("kickstart failed\\n")
        sys.exit(6)
    state.write_text("restarted", encoding="utf-8")
    sys.exit(0)

sys.stderr.write(f"unexpected launchctl args: {sys.argv[1:]}\\n")
sys.exit(9)
"""

FAKE_HC = """#!/usr/bin/env python3
import base64, hashlib, json, os, sys
from pathlib import Path

log = Path(os.environ["FAKE_HC_LOG"])
remote_root = Path(os.environ["FAKE_REMOTE_ROOT"])
with open(log, "a", encoding="utf-8") as handle:
    handle.write(json.dumps({"argv": sys.argv[1:], "HC_SOCKET": os.environ.get("HC_SOCKET")}) + "\\n")

args = sys.argv[1:]
if len(args) >= 5 and args[0] == "file" and args[1] == "write" and args[2] == "--on":
    machine = args[3]
    remote_path = args[4]
    data = sys.stdin.buffer.read()
    if os.environ.get("FAKE_HC_FAIL_WRITE") == "1":
        sys.stderr.write("simulated hc file write error\\n")
        sys.exit(12)
    target = remote_root / machine / hashlib.sha256(remote_path.encode("utf-8")).hexdigest()
    target.parent.mkdir(parents=True, exist_ok=True)
    if os.environ.get("FAKE_HC_CORRUPT_WRITE") == "1" and not os.environ.get("FAKE_HC_CORRUPT_ONCE_DONE"):
        # Write corrupted bytes on first write; allow rollback restoration write if marker exists.
        marker = remote_root / "corrupt_once.marker"
        if not marker.exists():
            marker.write_text("done", encoding="utf-8")
            target.write_bytes(data + b"CORRUPTED")
            sys.exit(0)
    target.write_bytes(data)
    sys.exit(0)

if len(args) >= 6 and args[0] == "exec" and args[1] == "--on":
    machine = args[2]
    sep = args.index("--")
    cmd = args[sep + 1:]
    ps_script = cmd[-1]
    # Extract single-quoted path from: $p = '...';
    prefix = "$p = '"
    start = ps_script.index(prefix) + len(prefix)
    end = ps_script.index("';", start)
    remote_path = ps_script[start:end].replace("''", "'")
    target = remote_root / machine / hashlib.sha256(remote_path.encode("utf-8")).hexdigest()

    if "Get-FileHash" in ps_script:
        if os.environ.get("FAKE_HC_FAIL_STATUS") == "1":
            sys.stderr.write("machine offline\\n")
            sys.exit(14)
        if not target.exists():
            print("MISSING")
        else:
            digest = hashlib.sha256(target.read_bytes()).hexdigest()
            print(f"SHA256 {digest}")
        sys.exit(0)

    if "ToBase64String" in ps_script:
        if os.environ.get("FAKE_HC_FAIL_READ") == "1":
            sys.stderr.write("read failed\\n")
            sys.exit(15)
        if not target.exists():
            print("MISSING")
        else:
            print("BASE64 " + base64.b64encode(target.read_bytes()).decode("ascii"))
        sys.exit(0)

sys.stderr.write(f"unexpected hc args: {args}\\n")
sys.exit(19)
"""


def main() -> None:
    source_root = Path(__file__).resolve().parent.parent
    with tempfile.TemporaryDirectory(prefix="overlay deploy ") as tmp:
        base = Path(tmp)
        repo = base / "repo with spaces"
        remote_git = base / "bare remote.git"
        home = base / "home with spaces"
        xdg = home / "xdg state"
        state_dir = xdg / "herdr-status-overlay"
        fake_bin = base / "fake bin"
        remote_root = base / "fake remote"
        logs_dir = base / "logs"
        for directory in (repo, remote_git, home, xdg, fake_bin, remote_root, logs_dir):
            directory.mkdir(parents=True, exist_ok=True)

        # Initialize isolated local git repo + bare upstream (zero network).
        run_git(remote_git, "init", "--bare")
        run_git(repo, "init", "-b", "main")
        (repo / "Package.swift").write_text("// fake package\n", encoding="utf-8")
        (repo / "bin").mkdir(parents=True, exist_ok=True)
        shutil.copy2(source_root / "bin" / "deploy-overlay", repo / "bin" / "deploy-overlay")
        os.chmod(repo / "bin" / "deploy-overlay", 0o700)
        (repo / "integrations").mkdir(parents=True, exist_ok=True)
        ps_v1 = b"# gitlab-mr-check v1\r\nWrite-Output 'v1'\r\n"
        (repo / "integrations" / "gitlab-mr-check.ps1").write_bytes(ps_v1)
        run_git(repo, "add", ".")
        run_git(repo, "commit", "-m", "chore: initial fixture")
        run_git(repo, "remote", "add", "origin", str(remote_git))
        run_git(repo, "push", "-u", "origin", "main")

        # Install fake tools.
        write_executable(fake_bin / "swift", FAKE_SWIFT)
        write_executable(fake_bin / "launchctl", FAKE_LAUNCHCTL)
        write_executable(fake_bin / "hc", FAKE_HC)

        swift_log = logs_dir / "swift.log"
        launchctl_log = logs_dir / "launchctl.log"
        launchctl_state = logs_dir / "launchctl.state"
        hc_log = logs_dir / "hc.log"

        remote_script_path = "C:/Users/tester/.herdr/gitlab-mr-check.ps1"
        remote_target_file = remote_root / "work-win" / hashlib.sha256(remote_script_path.encode("utf-8")).hexdigest()

        state_dir.mkdir(parents=True, exist_ok=True)
        mr_config_path = state_dir / "gitlab-mr.json"
        mr_config_path.write_text(
            json.dumps(
                {
                    "enabled": True,
                    "machine": "work-win",
                    "scriptPath": remote_script_path,
                    "gitlabUrl": "https://gitlab.example.local",
                    "timeoutSeconds": 30,
                }
            ),
            encoding="utf-8",
        )

        plist_path = home / "Library" / "LaunchAgents" / "dev.herdr.status-overlay.plist"
        helper_path = repo / ".build" / "release" / "HerdrStatusOverlay"
        write_plist(plist_path, helper_path, repo)

        def base_env(extra: Optional[Dict[str, str]] = None) -> Dict[str, str]:
            env = {
                "HOME": str(home),
                "XDG_STATE_HOME": str(xdg),
                "PATH": f"{fake_bin}:/usr/bin:/bin",
                "HERDR_OVERLAY_SOCKET_PATH": "/tmp/fake-herdr.sock",
                "FAKE_SWIFT_LOG": str(swift_log),
                "FAKE_LAUNCHCTL_LOG": str(launchctl_log),
                "FAKE_LAUNCHCTL_STATE": str(launchctl_state),
                "FAKE_HC_LOG": str(hc_log),
                "FAKE_REMOTE_ROOT": str(remote_root),
                "FAKE_SWIFT_BINARY_BODY": "#!/bin/sh\necho v1\n",
                "FAKE_SWIFT_BUNDLE_BODY": "bundle-v1",
            }
            if extra:
                env.update(extra)
            return env

        def run_deploy(args: List[str], extra_env: Optional[Dict[str, str]] = None) -> Tuple[int, str, str]:
            res = subprocess.run(
                [sys.executable, str(repo / "bin" / "deploy-overlay"), *args],
                env=base_env(extra_env),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            return res.returncode, res.stdout, res.stderr

        # 1. Status before first deployment
        rc, out, err = run_deploy(["status", "--json"])
        assert rc == 0, f"initial status failed: {err}"
        st = json.loads(out)
        assert st["git"]["dirty"] is False
        assert st["git"]["unpushed_commits"] == 0
        assert st["recorded_deployment"] is None
        assert st["components"]["mac"]["artifacts"]["binary_exists"] is False
        assert st["components"]["mac"]["launch_agent"]["state"] == "installed_for_repo"
        assert st["components"]["mac"]["launch_agent"]["loaded"] is False
        assert st["components"]["windows"]["remote"]["exists"] is False

        # 2. Dry-run apply makes no changes
        rc, out, err = run_deploy(["apply", "--dry-run", "--json"])
        assert rc == 0, f"dry-run failed: {err}"
        dry = json.loads(out)
        assert dry["dry_run"] is True
        assert dry["components"] == ["mac", "windows"]
        assert not swift_log.exists()
        assert not (state_dir / "deployments" / "current.json").exists()

        # 3. First real apply (v1): builds release, writes Windows checker, verifies checksum, bootstraps LaunchAgent
        rc, out, err = run_deploy(["apply", "--json"])
        assert rc == 0, f"apply v1 failed: {err} {out}"
        dep1 = json.loads(out)
        release1_id = dep1["deployment"]["id"]
        assert dep1["push_suggestion"] is None, "clean pushed repo should not suggest push"
        assert dep1["deployment"]["components"] == ["mac", "windows"]
        assert dep1["deployment"]["results"]["mac"]["action"] == "bootstrapped"
        assert dep1["deployment"]["artifacts"]["windows"]["sha256"] == sha256_bytes(ps_v1)
        assert remote_target_file.read_bytes() == ps_v1
        assert (state_dir / "deployments" / "current.json").stat().st_mode & 0o077 == 0
        # Verify HC_SOCKET forwarding
        hc_calls = [json.loads(line) for line in hc_log.read_text(encoding="utf-8").splitlines()]
        assert all(call["HC_SOCKET"] == "/tmp/fake-herdr.sock" for call in hc_calls)

        # 4. Status after v1: in sync, loaded LaunchAgent, text output works
        rc, out, err = run_deploy(["status", "--json"])
        assert rc == 0, err
        st1 = json.loads(out)
        assert st1["components"]["mac"]["matches_recorded"] is True
        assert st1["components"]["mac"]["launch_agent"]["loaded"] is True
        assert st1["components"]["mac"]["launch_agent"]["pid"] == 4242
        assert st1["components"]["windows"]["remote"]["matches_local"] is True
        assert st1["components"]["windows"]["remote"]["matches_recorded"] is True
        rc_txt, out_txt, _ = run_deploy(["status"])
        assert rc_txt == 0 and "in-sync" in out_txt

        # 5. Overlay instance lock detection
        lock_file = state_dir / "overlay.lock"
        lock_fd = os.open(lock_file, os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            rc, out, _ = run_deploy(["status", "--components", "mac", "--json"])
            assert rc == 0 and json.loads(out)["components"]["mac"]["overlay_lock_held"] is True
        finally:
            fcntl.flock(lock_fd, fcntl.LOCK_UN)
            os.close(lock_fd)

        # 6. Prepare v2 commit (unpushed!) + untracked dirty file; test --require-clean failure
        ps_v2 = b"# gitlab-mr-check v2\r\nWrite-Output 'v2'\r\n"
        (repo / "integrations" / "gitlab-mr-check.ps1").write_bytes(ps_v2)
        run_git(repo, "add", "integrations/gitlab-mr-check.ps1")
        run_git(repo, "commit", "-m", "feat: checker v2")
        (repo / "untracked-note.txt").write_text("dirty\n", encoding="utf-8")

        rc, out, err = run_deploy(["apply", "--require-clean", "--json"])
        assert rc == 1 and "dirty working tree" in out

        # 7. Apply v2 on dirty unpushed commit: records dirty=true, kickstarts loaded LaunchAgent, suggests push ONCE
        v2_env = {"FAKE_SWIFT_BINARY_BODY": "#!/bin/sh\necho v2\n", "FAKE_SWIFT_BUNDLE_BODY": "bundle-v2"}
        rc, out, err = run_deploy(["apply", "--json"], extra_env=v2_env)
        assert rc == 0, f"apply v2 failed: {err} {out}"
        dep2 = json.loads(out)
        release2_id = dep2["deployment"]["id"]
        assert release2_id != release1_id
        assert dep2["deployment"]["git"]["dirty"] is True
        assert any("untracked-note.txt" in item for item in dep2["deployment"]["git"]["dirty_files"])
        assert dep2["deployment"]["results"]["mac"]["action"] == "kickstarted"
        assert dep2["push_suggestion"] is not None and "git push" in dep2["push_suggestion"]

        # Repeat apply on the exact same SHA -> no repeated push suggestion!
        rc, out, err = run_deploy(["apply", "--components", "mac", "--skip-build", "--no-restart", "--json"], extra_env=v2_env)
        assert rc == 0, err
        dep2_repeat = json.loads(out)
        assert dep2_repeat["push_suggestion"] is None, "must not repeat push suggestion for the same commit"

        # 8. Drift detection in status
        remote_target_file.write_bytes(b"drifted remote content")
        rc, out, _ = run_deploy(["status", "--components", "windows", "--json"])
        assert rc == 0
        st_drift = json.loads(out)
        assert st_drift["components"]["windows"]["remote"]["matches_local"] is False
        assert st_drift["components"]["windows"]["remote"]["matches_recorded"] is False

        # 9. Error scenarios must NOT corrupt target or current.json
        current_before_errors = (state_dir / "deployments" / "current.json").read_text(encoding="utf-8")
        # Restore remote file to v2 first so pre-write backup is clean v2.
        remote_target_file.write_bytes(ps_v2)
        mac_bin_before = helper_path.read_bytes()

        # 9a. Swift build failure
        rc, out, _ = run_deploy(["apply", "--components", "mac", "--json"], extra_env={"FAKE_SWIFT_FAIL": "1"})
        assert rc == 1 and "swift build -c release failed" in out
        assert (state_dir / "deployments" / "current.json").read_text(encoding="utf-8") == current_before_errors
        assert helper_path.read_bytes() == mac_bin_before

        # 9b. hc file write failure
        rc, out, _ = run_deploy(["apply", "--components", "windows", "--json"], extra_env={"FAKE_HC_FAIL_WRITE": "1"})
        assert rc == 1 and "Remote Windows write failed" in out
        assert remote_target_file.read_bytes() == ps_v2
        assert (state_dir / "deployments" / "current.json").read_text(encoding="utf-8") == current_before_errors

        # 9c. Remote checksum mismatch after write -> fails and restores previous remote file
        rc, out, _ = run_deploy(["apply", "--components", "windows", "--json"], extra_env={"FAKE_HC_CORRUPT_WRITE": "1"})
        assert rc == 1 and "checksum verification failed" in out
        assert remote_target_file.read_bytes() == ps_v2, "corrupted remote write must be rolled back to previous bytes"
        assert (state_dir / "deployments" / "current.json").read_text(encoding="utf-8") == current_before_errors

        # 9d. LaunchAgent kickstart failure -> fails and restores previous Mac binary
        rc, out, _ = run_deploy(
            ["apply", "--components", "mac", "--json"],
            extra_env={
                "FAKE_SWIFT_BINARY_BODY": "#!/bin/sh\necho broken-v3\n",
                "FAKE_SWIFT_BUNDLE_BODY": "bundle-v3",
                "FAKE_LAUNCHCTL_FAIL_KICKSTART": "1",
            },
        )
        assert rc == 1 and "kickstarted failed" in out
        assert helper_path.read_bytes() == mac_bin_before, "failed restart must restore previous Mac binary"
        assert (state_dir / "deployments" / "current.json").read_text(encoding="utf-8") == current_before_errors

        # 9e. LaunchAgent not loaded after restart verification
        rc, out, _ = run_deploy(
            ["apply", "--components", "mac", "--json"],
            extra_env={"FAKE_LAUNCHCTL_FAIL_PRINT_AFTER": "1"},
        )
        assert rc == 1 and "not loaded after restart verification" in out
        assert (state_dir / "deployments" / "current.json").read_text(encoding="utf-8") == current_before_errors

        # 9f. No leftover staging directories
        releases_entries = [p.name for p in (state_dir / "deployments" / "releases").iterdir()]
        assert not any(name.startswith(".staging-") for name in releases_entries)

        # 10. Safe rollback to v1 (verified checksums)
        rc, out, err = run_deploy(["rollback", "--to", release1_id, "--dry-run", "--json"])
        assert rc == 0 and json.loads(out)["to_target"] == release1_id

        rc, out, err = run_deploy(["rollback", "--to", release1_id, "--json"])
        assert rc == 0, f"rollback to v1 failed: {err} {out}"
        rb = json.loads(out)
        assert rb["deployment"]["action"] == "rollback"
        assert rb["deployment"]["rolled_back_to"] == release1_id
        assert helper_path.read_text(encoding="utf-8") == "#!/bin/sh\necho v1\n"
        assert (repo / ".build" / "release" / "HerdrStatusOverlay_OverlayApp.bundle" / "dog.txt").read_text(encoding="utf-8") == "bundle-v1"
        assert remote_target_file.read_bytes() == ps_v1

        # 11. Rollback integrity protection: tamper with backup artifact -> refuses before mutating target
        tampered = state_dir / "deployments" / "releases" / release2_id / "artifacts" / "mac" / "HerdrStatusOverlay"
        tampered.write_text("tampered!", encoding="utf-8")
        rc, out, _ = run_deploy(["rollback", "--to", release2_id, "--json"])
        assert rc == 1 and "Checksum mismatch" in out
        assert helper_path.read_text(encoding="utf-8") == "#!/bin/sh\necho v1\n"

        # 12. Rollback invalid / path traversal release ID
        rc, out, _ = run_deploy(["rollback", "--to", "../evil", "--json"])
        assert rc == 1 and "Invalid release ID" in out
        rc, out, _ = run_deploy(["rollback", "--to", "does-not-exist", "--json"])
        assert rc == 1 and "not found" in out

        # 13. Pre-deploy backup rollback on a fresh state directory (even after only ONE apply)
        fresh_state = base / "fresh state"
        fresh_state.mkdir()
        helper_path.write_text("#!/bin/sh\necho pre-existing-v0\n", encoding="utf-8")
        os.chmod(helper_path, 0o755)
        (repo / ".build" / "release" / "HerdrStatusOverlay_OverlayApp.bundle" / "dog.txt").write_text("bundle-v0", encoding="utf-8")
        ps_v0 = b"# pre-existing windows v0\r\n"
        remote_target_file.write_bytes(ps_v0)
        (fresh_state / "gitlab-mr.json").write_text(
            json.dumps(
                {
                    "enabled": True,
                    "machine": "work-win",
                    "command": ["pwsh", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", remote_script_path],
                }
            ),
            encoding="utf-8",
        )
        # Rollback with no history fails cleanly
        rc, out, _ = run_deploy(["rollback", "--json"], extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state)})
        assert rc == 1 and "No recorded deployment" in out

        # Single apply, then default rollback restores v0!
        rc, out, err = run_deploy(
            ["apply", "--json"],
            extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state), **v2_env},
        )
        assert rc == 0, f"fresh apply failed: {err} {out}"
        assert json.loads(out)["deployment"]["artifacts"]["windows"]["ps_shell"] == "pwsh"
        assert helper_path.read_text(encoding="utf-8") == "#!/bin/sh\necho v2\n"
        assert remote_target_file.read_bytes() == ps_v2

        rc, out, err = run_deploy(["rollback", "--json"], extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state)})
        assert rc == 0, f"pre-deploy rollback failed: {err} {out}"
        assert helper_path.read_text(encoding="utf-8") == "#!/bin/sh\necho pre-existing-v0\n"
        assert (repo / ".build" / "release" / "HerdrStatusOverlay_OverlayApp.bundle" / "dog.txt").read_text(encoding="utf-8") == "bundle-v0"
        assert remote_target_file.read_bytes() == ps_v0

        # 14. LaunchAgent safety: unrelated checkout is skipped, symlink is refused
        write_plist(plist_path, Path("/other/repo/.build/release/HerdrStatusOverlay"), Path("/other/repo"))
        rc, out, _ = run_deploy(["apply", "--components", "mac", "--skip-build", "--json"], extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state)})
        assert rc == 0
        assert json.loads(out)["deployment"]["results"]["mac"]["action"] == "skipped_unrelated_checkout"

        plist_path.unlink()
        plist_path.symlink_to(base / "dangling-target.plist")
        rc, out, _ = run_deploy(["apply", "--components", "mac", "--skip-build", "--json"], extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state)})
        assert rc == 1 and "symlink_refused" in out
        plist_path.unlink()

        # 15. Windows config / remote error handling in status & apply
        bad_cfg = base / "bad-mr.json"
        bad_cfg.write_text("{not valid json", encoding="utf-8")
        rc, out, _ = run_deploy(
            ["status", "--components", "windows", "--json"],
            extra_env={"HERDR_OVERLAY_MR_CONFIG_PATH": str(bad_cfg)},
        )
        assert rc == 1 and json.loads(out)["errors"]

        rc, out, _ = run_deploy(["apply", "--components", "windows", "--machine=-evil", "--json"])
        assert rc == 1 and "Invalid Herdr machine name" in out

        rc, out, _ = run_deploy(["apply", "--components", "windows", "--machine", "bad/name", "--json"])
        assert rc == 1 and "Invalid Herdr machine name" in out

        rc, out, _ = run_deploy(
            ["status", "--components", "windows", "--json"],
            extra_env={"FAKE_HC_FAIL_STATUS": "1"},
        )
        assert rc == 1 and "machine offline" in out

        # 16. Text output & local-only status & default mac-only without gitlab-mr.json
        no_mr_state = base / "no mr state"
        no_mr_state.mkdir()
        rc, out, err = run_deploy(["status", "--local-only"], extra_env={"HERDR_OVERLAY_STATE_DIR": str(no_mr_state)})
        assert rc == 0 and "Git:" in out and "Mac:" in out and "Windows" not in out, err

        rc, out, err = run_deploy(["apply", "--dry-run"])
        assert rc == 0 and "[dry-run] Would apply" in out, err

        rc, out, err = run_deploy(["rollback", "--dry-run"])
        assert rc == 0 and "[dry-run] Would roll back" in out, err

        # 17. Concurrent deploy lock refusal
        deploy_lock = fresh_state / "deployments" / ".deploy.lock"
        d_fd = os.open(deploy_lock, os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(d_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            rc, out, _ = run_deploy(
                ["apply", "--components", "mac", "--skip-build", "--no-restart", "--json"],
                extra_env={"HERDR_OVERLAY_STATE_DIR": str(fresh_state)},
            )
            assert rc == 1 and "Another deploy-overlay operation" in out
        finally:
            fcntl.flock(d_fd, fcntl.LOCK_UN)
            os.close(d_fd)

    print("Deploy overlay fixture checks passed (apply, status, rollback, checksums, LaunchAgent, Windows, errors).")


if __name__ == "__main__":
    main()
