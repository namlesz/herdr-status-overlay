import AppKit
import Darwin
import OverlayCore

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(2)
}
if CommandLine.arguments.contains("--watch-core") {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let supervisor = CoreSupervisor()
    var signals: [DispatchSourceSignal] = []
    for number in [SIGTERM, SIGINT, SIGHUP] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { supervisor.stop() }; source.resume(); signals.append(source)
    }
    supervisor.run(corePID: { CoreRPCClient()?.pid }, launch: { expectedPID in
        let process = Process(); process.executableURL = executable; process.arguments = ["--foreground"]
        var childEnvironment = ProcessInfo.processInfo.environment
        childEnvironment["HERDR_OVERLAY_EXPECTED_CORE_PID"] = String(expectedPID)
        process.environment = childEnvironment
        return process
    })
    exit(0)
}

let environment = ProcessInfo.processInfo.environment
guard let corePID = CoreRPCClient(environment: environment)?.pid else { die("Herdr core is not available on its existing local socket.") }
if let expected = environment["HERDR_OVERLAY_EXPECTED_CORE_PID"], Int32(expected) != corePID {
    die("The observed Herdr core changed before overlay startup.")
}
let home = environment["HOME"] ?? NSHomeDirectory()
let stateURL: URL
do {
    stateURL = try OverlayStateDirectory.resolve(home: home, xdgStateHome: environment["XDG_STATE_HOME"],
                                                 override: environment["HERDR_OVERLAY_STATE_DIR"])
} catch {
    die("Unable to copy overlay settings; original settings were left untouched: \(error)")
}

do {
    guard try OverlayStateDirectory.acquireInstanceLock(in: stateURL) != nil else { exit(0) }
} catch {
    die("Unable to lock overlay state directory \(stateURL.path): \(error)")
}
// Foundation Process already gives supervised children their own process group; setsid would fail with EPERM.
guard getpgrp() == getpid() || setsid() >= 0 else { die("Unable to detach overlay session.") }
var stopOverlay: () -> Void = { exit(0) }
let serverWatch = ServerLifetime.watch(pid: corePID) { stopOverlay() }

signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
typealias CGSDefaultConnection = @convention(c) () -> Int32
typealias CGSSetConnectionProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
if let image = dlopen(nil, RTLD_NOW), let defaultConnection = dlsym(image, "_CGSDefaultConnection"),
   let setProperty = dlsym(image, "CGSSetConnectionProperty") {
    let connection = unsafeBitCast(defaultConnection, to: CGSDefaultConnection.self)()
    _ = unsafeBitCast(setProperty, to: CGSSetConnectionProperty.self)(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
}
let controller = AppController(stateDirectory: stateURL, environment: environment, corePID: corePID)
app.delegate = controller
stopOverlay = { controller.shutdown() }
var signalSources: [DispatchSourceSignal] = []
for number in [SIGHUP, SIGTERM, SIGINT] {
    signal(number, SIG_IGN)
    let signalSource = DispatchSource.makeSignalSource(signal: number, queue: .main)
    signalSource.setEventHandler { controller.shutdown() }; signalSource.resume(); signalSources.append(signalSource)
}
_ = serverWatch

print("Herdr Status Overlay connected read-only to core PID \(corePID).")
app.run()
