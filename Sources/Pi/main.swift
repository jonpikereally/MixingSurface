import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// MixingSurface for a Raspberry Pi: no screen, started by systemd.
// As well as the commands in Core/Commands.swift:
//
//   mixingsurface --set mixer=sq mixerAddress=192.168.1.60 midiChannel=1
//   mixingsurface --settings      what is set
//   mixingsurface --version
//
// Running, it has a settings page for a phone or a computer: http://mixingsurface.local

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)
Platform.useOwnWords()
let recent = RecentLog()
ErrorReporter.write = { print($0, terminator: ""); recent.add($0) }     // systemd keeps it, with the time

let arguments = CommandLine.arguments
if arguments.contains("--version") { print("MixingSurface \(AppVersion.version) (built \(AppVersion.built))"); exit(0) }
if arguments.contains("--settings") { print(FileSettings().text); exit(0) }
if let i = arguments.firstIndex(of: "--set") {
    let settings = FileSettings()
    var failed = false
    settings.onProblem = { ErrorReporter.log($0); failed = true }
    if let wrong = settings.change(Array(arguments.dropFirst(i + 1))) { print(wrong); exit(2) }
    SafeFile.finish()
    _ = RunLoop.main.run(mode: .default, before: Date())        // hears whether it was saved
    if !failed { print(settings.text + "\nRestart the service to use it: sudo systemctl restart mixingsurface") }
    exit(failed ? 1 : 0)
}
Commands.run(arguments)
if arguments.count > 1 { print("Unknown command: \(arguments.dropFirst().joined(separator: " "))"); exit(2) }

// Two copies would fight over the mixer's one MIDI connection.
try? FileManager.default.createDirectory(at: Platform.data, withIntermediateDirectories: true)
let lock = open(Platform.data.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
if lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0 { print("MixingSurface is already running."); exit(1) }

ErrorReporter.note("MixingSurface \(AppVersion.version) started")
let settings = FileSettings(), bridge = Bridge(settings)
settings.onProblem = { bridge.report($0) }
settings.onSaved = { bridge.clear(.settingsNotSaved); bridge.clear(.settingsUnreadable) }
if let e = settings.unreadable { bridge.report(e, logged: true) }
if let p = ProcessInfo.processInfo.environment["MS_DMIX_PORT"].flatMap(UInt16.init) { bridge.dmixPort = p }
if let p = ProcessInfo.processInfo.environment["MS_DMIX_WEB_PORT"].flatMap(UInt16.init) { bridge.dmixWebPort = p }
bridge.start()

// The settings page. Port 80, or 8080 where the system keeps 80 to itself.
// MS_WEB=127.0.0.1:8080 puts it somewhere else, for the tests.
let page = SettingsPage(bridge), web = WebServer()
page.serve(on: web) { recent.text }
func openPage() {
    let asked = ProcessInfo.processInfo.environment["MS_WEB"]?.split(separator: ":").map(String.init) ?? []
    let places: [(address: UInt32, port: UInt16)] = asked.count == 2 ? [(Net.number(asked[0]) ?? 0, UInt16(asked[1]) ?? 8080)] : [(0, 80), (0, 8080)]
    var why: [String] = []
    for p in places {
        do {
            try web.start(address: p.address, port: p.port)
            page.webPort = p.port
            ErrorReporter.note("Settings page: \(Platform.address(port: p.port))")
            bridge.clear(.pageNotStarted)
            return
        } catch { why.append("port \(p.port): \(error.localizedDescription)") }
    }
    bridge.report(AppError(.pageNotStarted, why.joined(separator: ", ")))
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { openPage() }
}
openPage()

/// systemd stopping it, or Ctrl-C: dark displays and lights, and the faders stay where they are.
func quit() {
    bridge.stop()
    let end = Date().addingTimeInterval(0.5)
    while bridge.surface.isSending, Date() < end { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    ErrorReporter.note("MixingSurface stopped")
    exit(0)
}
let signals = [SIGTERM, SIGINT].map { s -> DispatchSourceSignal in
    signal(s, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
    source.setEventHandler { RunLoop.main.perform { quit() } }     // not inside a main-queue block, which would hold up the others
    source.resume()
    return source
}
RunLoop.main.run()
