import SwiftUI

// MARK: - Do — Apple Shortcuts launcher

/// A wrapping grid of shortcut capsules. Tapping one fires `shortcuts run <name>`;
/// the capsule shows a spinner while running and flashes ✓/✗ when it finishes.
/// Body hugs ~84pt (two rows visible) and scrolls vertically past that — the island
/// stays wide-and-short per the v2 geometry.
struct DoView: View {
    @ObservedObject var model: ShortcutsModel

    init(model: ShortcutsModel) {
        self.model = model
    }

    // Adaptive so capsules wrap to fill the hull width; min 96 keeps ~3/row at W≈360.
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    var body: some View {
        Group {
            if model.names.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("No Shortcuts yet — create one in the Shortcuts app")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(model.names, id: \.self) { name in
                            ShortcutCapsule(
                                name: name,
                                isRunning: model.runningName == name,
                                result: model.lastResult?.name == name ? model.lastResult : nil
                            ) {
                                Task { await model.run(name) }
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .task { await model.refresh() }
    }
}

/// One launcher capsule: name + transient run state. Disabled while running so a
/// double-tap can't queue a second spawn against the model's one-at-a-time guard.
private struct ShortcutCapsule: View {
    let name: String
    let isRunning: Bool
    let result: ShortcutRunResult?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 12, height: 12)
                } else if let result {
                    Image(systemName: result.ok ? "checkmark" : "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(result.ok ? .green : .red)
                        .transition(.opacity)
                }
                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.white.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
        .help(name)
        .animation(.easeInOut(duration: 0.15), value: isRunning)
        .animation(.easeInOut(duration: 0.15), value: result)
    }
}
