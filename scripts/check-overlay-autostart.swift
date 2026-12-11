import Darwin
import Foundation

let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let base = FileManager.default.temporaryDirectory.appendingPathComponent("overlay autostart \(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: base) }
let repo = base.appendingPathComponent("repo with spaces")
let home = base.appendingPathComponent("home with spaces")
let xdg = home.appendingPathComponent("xdg state")
let fakeBin = base.appendingPathComponent("fake-bin")
let helper = repo.appendingPathComponent(".build/release/HerdrStatusOverlay")
try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: repo.appendingPathComponent("bin"), withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: home.appendingPathComponent(".local/state/herdr/plugins/local.status-overlay"), withIntermediateDirectories: true)
let legacyPanel = home.appendingPathComponent(".local/state/herdr/plugins/local.status-overlay/panel.json")
try Data("keep-settings".utf8).write(to: legacyPanel)
for name in ["install-autostart", "uninstall-autostart"] {
    try FileManager.default.copyItem(at: source.appendingPathComponent("bin/\(name)"), to: repo.appendingPathComponent("bin/\(name)"))
}
try "#!/bin/sh\nexit 0\n".write(to: helper, atomically: true, encoding: .utf8)
let log = base.appendingPathComponent("launchctl.log")
let fakeLaunchctl = fakeBin.appendingPathComponent("launchctl")
try """
#!/bin/sh
printf '%s\\n' "$*" >> "$FAKE_LAUNCHCTL_LOG"
if [ "$1" = bootstrap ]; then
    case "$FAKE_BOOTSTRAP_STATUS" in
        replace)
            rm "$3"
            printf replacement > "$3"
            exit 7 ;;
        unwritable)
            chmod 500 "$(dirname "$3")"
            exit 7 ;;
        probe-lock)
            output=$("$FAKE_UNINSTALLER" 2>&1) && exit 8
            case "$output" in *'LaunchAgent is being changed'*) exit 0 ;; *) exit 8 ;; esac ;;
        *) exit "$FAKE_BOOTSTRAP_STATUS" ;;
    esac
fi
""".write(to: fakeLaunchctl, atomically: true, encoding: .utf8)
for path in [helper.path, fakeLaunchctl.path] { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }
func run(_ name: String, bootstrapStatus: String = "0") -> Int32 {
    let process = Process(); process.executableURL = repo.appendingPathComponent("bin/\(name)")
    process.environment = ["HOME": home.path, "PATH": fakeBin.path + ":/usr/bin:/bin", "XDG_STATE_HOME": xdg.path,
                           "HC_SESSION": "session one", "HERDR_OVERLAY_SOCKET_PATH": "/tmp/fake socket.sock",
                           "HERDR_APP_HOME": "/tmp/app home", "HERDR_APP_BIN_PATH": "/tmp/herdr-app",
                           "HERDR_OVERLAY_MR_CONFIG_PATH": "/tmp/mr config.json", "HERDR_HC_BIN_PATH": "/tmp/hc bin",
                           "FAKE_LAUNCHCTL_LOG": log.path, "FAKE_BOOTSTRAP_STATUS": bootstrapStatus,
                           "FAKE_UNINSTALLER": repo.appendingPathComponent("bin/uninstall-autostart").path]
    process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
    do { try process.run(); process.waitUntilExit(); return process.terminationStatus } catch { return -1 }
}
let plist = home.appendingPathComponent("Library/LaunchAgents/dev.herdr.status-overlay.plist")
precondition(run("install-autostart", bootstrapStatus: "7") == 7 && !FileManager.default.fileExists(atPath: plist.path),
             "failed bootstrap preserves the error and removes only the newly created plist")
precondition(run("install-autostart", bootstrapStatus: "replace") == 7,
             "bootstrap can fail after another operation replaces the plist")
let replacement = try Data(contentsOf: plist)
precondition(replacement == Data("replacement".utf8), "failed bootstrap does not delete a replacement plist")
try FileManager.default.removeItem(at: plist)
if getuid() != 0 {
    let status = run("install-autostart", bootstrapStatus: "unwritable")
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: plist.deletingLastPathComponent().path)
    precondition(status == 7 && FileManager.default.fileExists(atPath: plist.path),
                 "a rollback error does not replace the bootstrap exit status")
    try FileManager.default.removeItem(at: plist)
}
precondition(run("install-autostart", bootstrapStatus: "probe-lock") == 0,
             "retry installs successfully while a concurrent uninstall is refused")
let installCalls = try String(contentsOf: log, encoding: .utf8)
precondition(!installCalls.contains("bootout gui/"), "uninstall never booted out the in-progress installation")
let original = try Data(contentsOf: plist)
let job = try PropertyListSerialization.propertyList(from: original, options: [], format: nil) as! [String: Any]
let args = job["ProgramArguments"] as! [String]
let env = job["EnvironmentVariables"] as! [String: String]
precondition(job["Label"] as? String == "dev.herdr.status-overlay" && args == [helper.path, "--watch-core"], "plist safely records exact helper and supervisor mode")
precondition(job["StandardOutPath"] as? String == xdg.appendingPathComponent("herdr-status-overlay/supervisor.log").path, "uses XDG state path")
for key in ["HOME", "PATH", "XDG_STATE_HOME", "HC_SESSION", "HERDR_OVERLAY_SOCKET_PATH",
            "HERDR_APP_HOME", "HERDR_APP_BIN_PATH", "HERDR_OVERLAY_MR_CONFIG_PATH", "HERDR_HC_BIN_PATH"] {
    precondition(env[key] != nil, "preserves launch environment \(key)")
}
precondition(env["HC_SESSION"] == "session one" && env["HERDR_OVERLAY_SOCKET_PATH"] == "/tmp/fake socket.sock", "preserves values containing spaces")
precondition(run("install-autostart") != 0, "refuses to overwrite an existing LaunchAgent")
let unrelated: [String: Any] = ["Label": "dev.herdr.status-overlay", "ProgramArguments": ["/other/overlay", "--watch-core"], "WorkingDirectory": "/other"]
let unrelatedData = try PropertyListSerialization.data(fromPropertyList: unrelated, format: .xml, options: 0)
try unrelatedData.write(to: plist)
precondition(run("uninstall-autostart") != 0 && FileManager.default.fileExists(atPath: plist.path), "refuses to uninstall an unrelated job")
try original.write(to: plist)
precondition(run("uninstall-autostart") == 0 && !FileManager.default.fileExists(atPath: plist.path), "uninstalls only its own scratch LaunchAgent")
let danglingTarget = base.appendingPathComponent("must-not-be-created.plist")
try FileManager.default.createSymbolicLink(at: plist, withDestinationURL: danglingTarget)
precondition(run("install-autostart") != 0 && !FileManager.default.fileExists(atPath: danglingTarget.path),
             "refuses a dangling plist symlink without following its target")
try FileManager.default.removeItem(at: plist)
let preservedLegacy = try Data(contentsOf: legacyPanel)
precondition(preservedLegacy == Data("keep-settings".utf8), "legacy settings are never modified")
let calls = try String(contentsOf: log, encoding: .utf8)
precondition(calls.contains("bootstrap gui/") && calls.contains("bootout gui/"), "uses user-scoped launchctl only")
print("Scratch LaunchAgent checks passed (spaces, environment, bootstrap, overwrite refusal, safe uninstall).")
