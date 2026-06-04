import AppKit
import Combine

struct ClipItem: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let date: Date
    var preview: String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ⏎ ")
        return oneLine.count > 90 ? String(oneLine.prefix(90)) + "…" : oneLine
    }
}

/// Polls the general pasteboard (there is no public change notification on macOS) and
/// keeps a small ring of recent TEXT items. Copy-back sets a marker so we don't
/// re-record our own writes.
@MainActor
final class ClipboardHistory: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    let capacity: Int

    private var lastChangeCount: Int
    private var timer: AnyCancellable?
    private var ignoreNextChange = false

    init(capacity: Int = 15) {
        self.capacity = capacity
        self.lastChangeCount = NSPasteboard.general.changeCount
    }

    func startPolling(interval: TimeInterval = 0.8) {
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.poll() }
    }

    func stopPolling() { timer = nil }

    func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        if ignoreNextChange {
            ignoreNextChange = false
            return
        }
        guard let text = pb.string(forType: .string), !text.isEmpty else { return }
        record(text)
    }

    /// Pure ring-insert (testable): newest first, dedupe by content, capped.
    func record(_ text: String) {
        items.removeAll { $0.text == text }
        items.insert(ClipItem(text: text, date: Date()), at: 0)
        if items.count > capacity {
            items.removeLast(items.count - capacity)
        }
    }

    func copyBack(_ item: ClipItem) {
        ignoreNextChange = true
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.text, forType: .string)
        lastChangeCount = pb.changeCount
    }

    func clear() { items.removeAll() }
}
