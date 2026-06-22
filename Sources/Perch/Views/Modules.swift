import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf — drop files in, drag them out

struct ShelfView: View {
    @EnvironmentObject var state: IslandState

    var body: some View {
        if state.shelf.isEmpty {
            EmptyHint(symbol: "tray.and.arrow.down", text: "Drop files here to stash them")
        } else {
            HStack(spacing: 10) {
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
                // Pinned right: beam the whole shelf over AirDrop in one go.
                Button {
                    state.cancelCollapse()
                    NSSharingService(named: .sendViaAirDrop)?.perform(withItems: state.shelf)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                        Text("AirDrop")
                            .font(Island.micro)
                    }
                    .frame(width: 52, height: 52)
                }
                .buttonStyle(IslandChipStyle(shape: AnyShape(RoundedRectangle(cornerRadius: 9, style: .continuous))))
                .foregroundStyle(.white.opacity(0.8))
                .help("Send everything on the shelf via AirDrop")
                .accessibilityLabel(Text("AirDrop the whole shelf"))
            }
        }
    }
}

struct ShelfItem: View {
    let url: URL
    let remove: () -> Void
    /// File icons come from NSWorkspace once per item, not once per render.
    @State private var icon: NSImage?

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Color.clear
                }
            }
            .frame(width: 36, height: 36)
            Text(url.lastPathComponent)
                .font(Island.micro)
                .fontWeight(.regular)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 64)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(6)
        .background(Island.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Send via AirDrop") {
                NSSharingService(named: .sendViaAirDrop)?.perform(withItems: [url])
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Shelf", role: .destructive, action: remove)
        }
        .help(url.path)
        .task(id: url) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        }
    }
}

// MARK: - Media — now-playing transport

struct MediaView: View {
    @ObservedObject var media: MediaBridge
    var artworkNS: Namespace.ID

    var body: some View {
        HStack(spacing: 14) {
            ArtworkThumb(image: media.artwork, size: 72, corner: 8)
                .matchedGeometryEffect(id: "media.art", in: artworkNS)
            VStack(alignment: .leading, spacing: 5) {
                Text(media.trackTitle)
                    .font(Island.title())
                    .lineLimit(1)
                Text(media.trackArtist)
                    .font(Island.caption)
                    .foregroundStyle(Island.secondary)
                    .lineLimit(1)
                ScrubBar(media: media)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 14) {
                TransportButton(icon: "backward.fill", label: "Previous track") { media.previousTrack() }
                TransportButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 20,
                                label: media.isPlaying ? "Pause" : "Play") { media.playPause() }
                TransportButton(icon: "forward.fill", label: "Next track") { media.nextTrack() }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
    }
}

/// Drag-to-seek progress bar with time labels. While dragging, the fill follows
/// the finger; on release the player jumps there and the next poll trues it up.
/// Between 1Hz position ticks the fill glides instead of stepping.
struct ScrubBar: View {
    @ObservedObject var media: MediaBridge
    @State private var dragFraction: CGFloat?

    var body: some View {
        let duration = max(1, media.durationSeconds)
        let fraction = dragFraction ?? CGFloat(media.positionSeconds / duration)
        let shownSeconds = dragFraction.map { Double($0) * duration } ?? media.positionSeconds

        HStack(spacing: 6) {
            Text(MediaBridge.timeString(shownSeconds))
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(Island.tertiary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule()
                        .fill(.white.opacity(dragFraction != nil ? 1 : 0.85))
                        .frame(width: max(3, geo.size.width * min(1, max(0, fraction))))
                        .animation(dragFraction != nil ? nil : .linear(duration: 1), value: fraction)
                }
                .frame(height: dragFraction != nil ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            dragFraction = min(1, max(0, v.location.x / geo.size.width))
                        }
                        .onEnded { v in
                            media.seek(toFraction: Double(min(1, max(0, v.location.x / geo.size.width))))
                            dragFraction = nil
                        }
                )
                .animation(.easeOut(duration: 0.12), value: dragFraction != nil)
            }
            .frame(height: 12)
            Text(MediaBridge.timeString(duration))
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(Island.tertiary)
        }
        .disabled(media.durationSeconds <= 0)
    }
}

struct TransportButton: View {
    let icon: String
    var size: CGFloat = 14
    var label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .bold))
                .frame(width: size + 14, height: size + 14)
                .contentShape(Circle())
        }
        .buttonStyle(IslandIconStyle())
        .foregroundStyle(.white.opacity(0.9))
        .accessibilityLabel(Text(label))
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
                    EmptyHint(symbol: "rectangle.dashed.badge.record",
                              text: "Perch needs Screen Recording access to mirror the menu bar")
                    Button("Allow in System Settings") { model.requestScreenRecording() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(.bottom, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    if !model.hidden.isEmpty {
                        BarRow(label: "Hidden by the notch", items: model.hidden, model: model, accent: true)
                    }
                    BarRow(label: "In the menu bar", items: model.visible, model: model, accent: false)
                    HStack {
                        // One footer message at a time — three competing strings
                        // of fine print read as noise.
                        Text(footer.text)
                            .font(Island.micro)
                            .fontWeight(.regular)
                            .foregroundStyle(footer.warning ? AnyShapeStyle(Island.focus)
                                                            : AnyShapeStyle(Island.tertiary))
                        Spacer()
                        Button {
                            Task { await model.refresh(geometry: geometry) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandIconStyle())
                        .foregroundStyle(Island.secondary)
                        .accessibilityLabel(Text("Refresh menu-bar items"))
                    }
                }
            }
        }
        .task { await model.refresh(geometry: geometry) }
    }

    private var footer: (text: String, warning: Bool) {
        if let note = model.note { return (note, true) }
        if model.needsAccessibility { return ("Grant Accessibility to click items from here", true) }
        return ("Click any item to open it", false)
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
                .foregroundStyle(accent ? AnyShapeStyle(Island.focus.opacity(0.85))
                                        : AnyShapeStyle(Island.tertiary))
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
                        .foregroundStyle(Island.tertiary)
                }
            }
            .frame(height: 21)
            .frame(minWidth: 24)
            .padding(.horizontal, 3)
            .padding(.vertical, 3)
        }
        .buttonStyle(IslandChipStyle(shape: AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous))))
        .help(item.name ?? item.ownerName)
        .accessibilityLabel(Text(item.name ?? item.ownerName))
    }
}

// MARK: - Clipboard history

/// A searchable, image-aware clipboard surface: a compact search field pinned at the
/// top, then a scrollable list of rounded rows — each with a leading visual (image
/// thumbnail / QuickLook file thumb / tinted text chip), the title, a relative
/// timestamp, and pin/delete actions revealed on hover. Pinned rows float first.
struct ClipboardView: View {
    @ObservedObject var history: ClipboardHistory
    @EnvironmentObject var state: IslandState
    @State private var query: String = ""
    @State private var copiedID: UUID?

    /// Pinned first, then newest-first. `items` already arrives newest-first from the
    /// store, so a stable partition is all the pin sort needs.
    private var filtered: [ClipItem] {
        let base = history.items
        let matched = query.isEmpty
            ? base
            : base.filter { $0.title.localizedCaseInsensitiveContains(query) }
        return matched.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }   // pinned float up
            return a.date > b.date                        // then newest first
        }
    }

    var body: some View {
        if !state.settings.clipboardEnabled {
            EmptyHint(symbol: "doc.on.clipboard",
                      text: "Clipboard history is off — enable it in Settings")
        } else if history.items.isEmpty {
            EmptyHint(symbol: "doc.on.clipboard", text: "Copy some text — it shows up here")
        } else {
            VStack(spacing: 7) {
                ClipSearchField(query: $query)
                let rows = filtered
                if rows.isEmpty {
                    EmptyHint(symbol: "magnifyingglass", text: "No clips match “\(query)”")
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(rows) { clip in
                                ClipRow(item: clip,
                                        copied: copiedID == clip.id,
                                        onCopy: { copyBack(clip) },
                                        onTogglePin: { history.togglePin(clip) },
                                        onDelete: { history.delete(clip) })
                            }
                        }
                        .padding(.bottom, 1)   // last row's hover scale isn't clipped
                    }
                }
            }
            .animation(.easeOut(duration: 0.18), value: copiedID)
        }
    }

    private func copyBack(_ clip: ClipItem) {
        history.copyBack(clip)
        copiedID = clip.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if copiedID == clip.id { copiedID = nil }
        }
    }
}

/// Compact, on-brand search affordance — a glyph + borderless field on the island
/// surface chip, no AppKit focus ring.
private struct ClipSearchField: View {
    @Binding var query: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Island.tertiary)
            TextField("Search clips", text: $query)
                .textFieldStyle(.plain)
                .font(Island.caption)
                .foregroundStyle(Island.primary)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Island.tertiary)
                }
                .buttonStyle(IslandIconStyle())
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Island.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// One clipboard row: leading visual, title + relative time, and pin/delete actions
/// that fade in on hover. Tapping the row copies the clip back.
private struct ClipRow: View {
    let item: ClipItem
    let copied: Bool
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onCopy) {
            HStack(spacing: 9) {
                ClipLeading(kind: item.kind)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title.isEmpty ? "Empty" : item.title)
                        .font(Island.caption)
                        .foregroundStyle(Island.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(item.date.formatted(.relative(presentation: .numeric)))
                        .font(Island.micro)
                        .fontWeight(.regular)
                        .foregroundStyle(Island.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Fixed-width trailing zone: hover only swaps its CONTENTS, never the
                // title's width — otherwise the appearing pin/delete icons steal space
                // and the 2-line title re-wraps.
                ZStack(alignment: .trailing) {
                    if copied {
                        Text("copied")
                            .font(Island.micro)
                            .foregroundStyle(Island.camera)
                            .transition(.opacity)
                    } else if hovering {
                        HStack(spacing: 2) {
                            ClipRowAction(symbol: item.pinned ? "pin.fill" : "pin",
                                          tint: item.pinned ? Island.focus : Island.secondary,
                                          label: item.pinned ? "Unpin" : "Pin",
                                          action: onTogglePin)
                            ClipRowAction(symbol: "trash", tint: Island.secondary,
                                          label: "Delete", action: onDelete)
                        }
                        .transition(.opacity)
                    } else if item.pinned {
                        // At rest a pinned row still advertises its state.
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Island.focus)
                    }
                }
                .frame(width: 48, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(IslandChipStyle(shape: AnyShape(RoundedRectangle(cornerRadius: 9, style: .continuous))))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(Text(item.title.isEmpty ? "Empty clip" : item.title))
        .accessibilityHint(Text("Copies back to the clipboard"))
    }
}

/// Small borderless icon button for a row's hover actions (no shared HoverButton yet).
private struct ClipRowAction: View {
    let symbol: String
    let tint: Color
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconStyle())
        .help(label)
        .accessibilityLabel(Text(label))
    }
}

/// Per-row leading visual: image data renders directly, files render their QuickLook
/// thumbnail (async, placeholder while loading), text gets a tinted glyph chip.
private struct ClipLeading: View {
    let kind: ClipItem.Kind
    private static let side: CGFloat = 30

    var body: some View {
        switch kind {
        case .text:
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Island.surfaceHover)
                Image(systemName: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Island.secondary)
            }
            .frame(width: Self.side, height: Self.side)
        case let .image(nsImage):
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        case let .file(url):
            FileThumb(url: url, side: Self.side)
        }
    }
}

/// QuickLook thumbnail for a file clip. Loads once per (url, size) via the shared
/// caching actor in a `.task(id:)` and holds the result in `@State`, so re-renders
/// don't re-request and the actor's cache absorbs repeat rows. Shows a `doc` glyph
/// until the thumb resolves; falls back to it permanently if QuickLook returns nil.
private struct FileThumb: View {
    let url: URL
    let side: CGFloat
    @State private var thumb: NSImage?

    var body: some View {
        Group {
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Island.surfaceHover)
                    Image(systemName: "doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Island.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: url) {
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            thumb = await ThumbnailService.shared.thumbnail(
                for: url, size: CGSize(width: side * scale, height: side * scale))
        }
    }
}
