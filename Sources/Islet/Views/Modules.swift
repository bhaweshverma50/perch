import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf — drop files in, drag them out

struct ShelfView: View {
    @EnvironmentObject var state: IslandState

    var body: some View {
        if state.shelf.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.4))
                Text("Drop files here to stash them")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(state.shelf, id: \.self) { url in
                        ShelfItem(url: url) {
                            state.shelf.removeAll { $0 == url }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }
}

struct ShelfItem: View {
    let url: URL
    let remove: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 36, height: 36)
            Text(url.lastPathComponent)
                .font(.system(size: 9))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 64)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(6)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Shelf", role: .destructive, action: remove)
        }
        .help(url.path)
    }
}

// MARK: - Media — Music/Spotify transport

struct MediaView: View {
    @ObservedObject var media: MediaBridge

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(media.trackTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(media.trackArtist)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                if let src = media.sourceName {
                    Text(src.uppercased())
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            Spacer()
            HStack(spacing: 14) {
                TransportButton(icon: "backward.fill") { media.previousTrack() }
                TransportButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 20) { media.playPause() }
                TransportButton(icon: "forward.fill") { media.nextTrack() }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
    }
}

struct TransportButton: View {
    let icon: String
    var size: CGFloat = 14
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .bold))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.9))
    }
}

// MARK: - Pomodoro

struct PomodoroView: View {
    @ObservedObject var model: PomodoroModel

    var body: some View {
        let m = model
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: m.progress)
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(m.clockText)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 62, height: 62)

            VStack(alignment: .leading, spacing: 8) {
                Text(m.isRunning ? "Focusing" : (m.isActive ? "Paused" : "Ready to focus"))
                    .font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    Button(m.isRunning ? "Pause" : "Start") {
                        m.isRunning ? m.pause() : m.start()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    Button("Reset") { m.reset() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Text("Collapsed notch shows your progress")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
    }
}

// MARK: - Bar — every menu-bar status item, including the ones the notch hides

struct BarView: View {
    @ObservedObject var model: MenuBarItemsModel
    let geometry: NotchGeometry

    var body: some View {
        Group {
            if model.needsScreenRecording {
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.dashed.badge.record")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Islet needs Screen Recording access to mirror the menu bar")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                    Button("Allow in System Settings") { model.requestScreenRecording() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    if !model.hidden.isEmpty {
                        BarRow(label: "Hidden by the notch", items: model.hidden, model: model, accent: true)
                    }
                    BarRow(label: "In the menu bar", items: model.visible, model: model, accent: false)
                    HStack {
                        if let note = model.note {
                            Text(note).font(.system(size: 9)).foregroundStyle(.orange)
                        } else if model.needsAccessibility {
                            Text("Grant Accessibility to click items from here")
                                .font(.system(size: 9)).foregroundStyle(.orange)
                        } else {
                            Text("Click any item to open it — hidden ones are revealed first")
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.35))
                        }
                        Spacer()
                        Button {
                            Task { await model.refresh(geometry: geometry) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .task { await model.refresh(geometry: geometry) }
    }
}

private struct BarRow: View {
    let label: String
    let items: [BarItem]
    let model: MenuBarItemsModel
    let accent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(accent ? .orange.opacity(0.85) : .white.opacity(0.35))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(items) { item in
                        BarChip(item: item) {
                            Task { await model.activate(item) }
                        }
                    }
                }
            }
        }
    }
}

private struct BarChip: View {
    let item: BarItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let cg = item.image {
                    Image(decorative: cg, scale: 2)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(height: 21)
            .frame(minWidth: 24)
            .padding(.horizontal, 3)
            .padding(.vertical, 3)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(item.name ?? item.ownerName)
    }
}

// MARK: - Clipboard history

struct ClipboardView: View {
    @ObservedObject var history: ClipboardHistory
    @State private var copiedID: UUID?

    var body: some View {
        let clips = history.items
        return Group {
            if clips.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Copy some text — it shows up here")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(clips) { clip in
                            Button {
                                history.copyBack(clip)
                                copiedID = clip.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                    if copiedID == clip.id { copiedID = nil }
                                }
                            } label: {
                                HStack {
                                    Text(clip.preview)
                                        .font(.system(size: 10.5))
                                        .lineLimit(1)
                                        .foregroundStyle(.white.opacity(0.85))
                                    Spacer()
                                    if copiedID == clip.id {
                                        Text("copied")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.green)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
