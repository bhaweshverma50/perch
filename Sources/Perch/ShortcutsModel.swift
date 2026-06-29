import Foundation
import Combine
import os

private let log = Logger(subsystem: "com.perch.app", category: "Shortcuts")

/// Outcome of a single `shortcuts run` — surfaced as a transient ✓/✗ flash in the UI.
/// Equatable so the view can animate only on a genuine result change.
struct ShortcutRunResult: Equatable {
    let name: String
    let ok: Bool
}

/// The "Do" module: lists the user's Apple Shortcuts and runs them via the
/// `/usr/bin/shortcuts` CLI. The CLI is the only stable way to enumerate and fire
/// Shortcuts from a sandbox-less helper — there's no public framework API.
///
/// MainActor-isolated for its @Published surface, but every Process spawn happens on
/// a detached task (`runShortcuts(_:)`) so the blocking `waitUntilExit` never stalls
/// the UI run loop. Parsing is split into a pure `static` so it's unit-testable
/// without spawning anything.
@MainActor
final class ShortcutsModel: ObservableObject {
    @Published private(set) var names: [String] = []
    /// Non-nil while a run is in flight — the view shows a spinner in that capsule.
    @Published private(set) var runningName: String?
    /// Last run's ✓/✗, auto-cleared after ~2s so the flash doesn't linger.
    @Published private(set) var lastResult: ShortcutRunResult?

    /// `shortcuts run` blocks until the shortcut finishes; some shortcuts wait on UI
    /// or hang forever, so we kill the process after this budget rather than pin a
    /// capsule in its spinner state indefinitely.
    private let runTimeout: Duration = .seconds(10)

    /// Re-enumerate the available shortcuts. Cheap, idempotent — called from the
    /// view's `.task` and safe to call again on every appearance.
    func refresh() async {
        let output = await Self.runShortcuts(["list"])?.stdout ?? ""
        names = Self.parse(listOutput: output)
    }

    /// Run a shortcut by name. Sets `runningName` for the duration, publishes
    /// `lastResult`, then clears the result after a short linger.
    func run(_ name: String) async {
        guard runningName == nil else { return }   // one at a time keeps the UI legible
        runningName = name
        log.info("Running shortcut: \(name, privacy: .public)")
        let result = await Self.runShortcuts(["run", name], timeout: runTimeout)
        runningName = nil
        let ok = (result?.exitCode == 0)
        if !ok { log.warning("Shortcut '\(name, privacy: .public)' failed with exit \(result?.exitCode ?? -1)") }
        lastResult = ShortcutRunResult(name: name, ok: ok)

        // Clear the flash after ~2s — but only if a newer run hasn't replaced it.
        try? await Task.sleep(for: .seconds(2))
        if lastResult?.name == name { lastResult = nil }
    }

    // MARK: - Pure parsing (unit-tested)

    /// `shortcuts list` prints one name per line. Normalise that into a clean, ordered,
    /// deduped list: trim surrounding whitespace and stray CRs (Process pipes can carry
    /// CRLF), drop blank lines, and keep first-seen order so the grid stays stable
    /// across refreshes.
    ///
    /// `nonisolated` so the pure logic is callable synchronously off the MainActor
    /// (the detached Process task and the unit tests both call it without an `await`).
    nonisolated static func parse(listOutput: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        // Split on the newline CHARACTER SET, not the "\n" string: Swift treats "\r\n"
        // as a single grapheme, so `split(separator: "\n")` would leave CRLF lines
        // fused. `.newlines` breaks \n, \r, and \r\n alike; blank pieces drop below.
        for rawLine in listOutput.components(separatedBy: .newlines) {
            let name = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            result.append(name)
        }
        return result
    }

    // MARK: - Process plumbing (off the main actor)

    private struct ProcessOutput {
        let stdout: String
        let exitCode: Int32
    }

    /// Spawn `/usr/bin/shortcuts` with the given args, off the main actor, and collect
    /// stdout. `nonisolated static` so it runs on the detached executor with no
    /// MainActor hop — the blocking `waitUntilExit` stays off the UI thread.
    ///
    /// `timeout` (when set) kills the process if it overruns; a killed/failed launch
    /// returns nil, which the caller treats as a failed run.
    nonisolated private static func runShortcuts(_ args: [String],
                                                 timeout: Duration? = nil) async -> ProcessOutput? {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = args
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                return nil   // CLI missing or unrunnable — treat as no output / failure
            }

            // Enforce the timeout on a sibling task: if the run overruns, terminate
            // it AND close the read end. Closing matters: a shortcut can spawn
            // children that inherit the pipe's write end — terminating only the
            // direct child leaves readDataToEndOfFile blocked on the grandchild's
            // copy forever (the capsule would spin until app quit).
            let killer: Task<Void, Never>?
            if let timeout {
                killer = Task.detached(priority: .utility) {
                    try? await Task.sleep(for: timeout)   // Duration-native: sub-second safe
                    guard !Task.isCancelled else { return }
                    if process.isRunning { process.terminate() }
                    try? pipe.fileHandleForReading.close()
                }
            } else {
                killer = nil
            }

            // Drain the pipe before waiting: a full pipe buffer would deadlock a
            // chatty shortcut against waitUntilExit.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            killer?.cancel()

            let stdout = String(data: data, encoding: .utf8) ?? ""
            return ProcessOutput(stdout: stdout, exitCode: process.terminationStatus)
        }.value
    }
}
