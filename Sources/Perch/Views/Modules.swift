import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shelf — drop files in, drag them out

struct ShelfView: View {
    @EnvironmentObject var state: IslandState

    var body: some View {
        if state.shelf.isEmpty {
            emptyShelf
        } else {
            populatedShelf
        }
    }

    /// Two dashed zones filling the width: a narrow AirDrop drop target (beam files
    /// straight over) and a wide stash zone (drop to keep on the shelf).
    private var emptyShelf: some View {
        HStack(spacing: 12) {
            dropZone(symbol: "square.and.arrow.up", title: "AirDrop")
                .frame(width: 168)
                .onDrop(of: [UTType.fileURL], isTargeted: nil) { airDrop($0) }
            dropZone(symbol: "arrow.down.to.line", title: "Drop files here")
                .frame(maxWidth: .infinity)
        }
    }

    /// Both zones share one design — same icon size/color, label, and centering — so
    /// they read as a matched pair (only the glyph + label differ).
    private func dropZone(symbol: String, title: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Island.secondary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Island.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Island.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .contentShape(Rectangle())
    }

    private var populatedShelf: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(state.shelf, id: \.self) { url in
                        ShelfItem(url: url) { state.shelf.removeAll { $0 == url } }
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

    /// Beam dropped files straight over AirDrop (skips the shelf).
    private func airDrop(_ providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    if let url { urls.append(url) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            state.cancelCollapse()
            NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
        }
        return true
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
    @ObservedObject var lyrics: LyricsService
    var artworkNS: Namespace.ID
    /// Dense = the dashboard slice (smaller text/controls beside calendar/mirror).
    var dense: Bool = false
    /// Optimistic local "liked" hint (synced to Music via AppleScript; a visual-only
    /// hint for Spotify, which exposes no like API). Resets each track.
    @State private var liked = false

    var body: some View {
        HStack(spacing: dense ? 12 : 18) {
            cover

            VStack(alignment: .leading, spacing: 0) {
                Text(media.trackTitle)
                    .font(.system(size: dense ? 14 : 17, weight: .bold))
                    .lineLimit(1)
                Text(media.trackArtist)
                    .font(.system(size: dense ? 11 : 13, weight: .medium))
                    .foregroundStyle(Island.accent)
                    .lineLimit(1)
                    .padding(.top, 2)
                // 3-line karaoke (skeleton while loading, nothing otherwise),
                // vertically centered in the gap between artist and transport — the
                // two Spacers collapse together when there are no lyrics so the
                // transport stays pinned to the bottom regardless.
                Spacer(minLength: dense ? 4 : 8)
                LyricsView(media: media, lyrics: lyrics, dense: dense)
                Spacer(minLength: dense ? 4 : 8)
                ScrubBar(media: media)
                MediaTransport(media: media, liked: $liked, dense: dense)
                    .padding(.top, dense ? 6 : 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .padding(dense ? 8 : 12)
        .onChange(of: media.trackTitle) { _, _ in liked = false }
    }

    /// Square cover sized to fill the card's height — a GeometryReader gives it the row
    /// height, `aspectRatio(1)` keeps it square, so it grows/shrinks with the card.
    private var cover: some View {
        GeometryReader { geo in
            Group {
                if let img = media.artwork {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Rectangle().fill(.white.opacity(0.08))
                        Image(systemName: "music.note")
                            .font(.system(size: 24))
                            .foregroundStyle(Island.tertiary)
                    }
                }
            }
            .frame(width: geo.size.height, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: dense ? 8 : 12, style: .continuous))
            .matchedGeometryEffect(id: "media.art", in: artworkNS)
            .overlay(alignment: .bottomTrailing) {
                SourceBadge(bundleID: media.sourceBundleID).padding(4)
            }
            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// 3-line karaoke under the artist: previous (dim) · current (bright) · next (dim),
/// advancing with playback. A skeleton shows while fetching; everything else (no match,
/// instrumental, offline, plain-only) renders nothing — the card stays clean.
struct LyricsView: View {
    @ObservedObject var media: MediaBridge
    @ObservedObject var lyrics: LyricsService
    var dense: Bool

    var body: some View {
        switch lyrics.state {
        case .loading: skeleton
        case .synced:  karaoke
        default:       EmptyView()
        }
    }

    private var karaoke: some View {
        let w = lyrics.window(at: media.positionSeconds)
        return VStack(alignment: .leading, spacing: dense ? 3 : 5) {
            line(w?.previous, active: false)
            line(w?.current, active: true)
            line(w?.next, active: false)
        }
        .animation(.easeInOut(duration: 0.35), value: w)
    }

    private func line(_ text: String?, active: Bool) -> some View {
        Text(text ?? " ")
            .font(.system(size: active ? (dense ? 13 : 15) : (dense ? 10.5 : 12),
                          weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Island.primary : Island.tertiary)
            .lineLimit(active ? 2 : 1)        // current may wrap to show the full line
            .truncationMode(.tail)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(text == nil ? 0 : (active ? 1 : 0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(text ?? "·\(active)")
            .transition(.opacity)
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: dense ? 5 : 6) {
            skel(0.45); skel(0.7); skel(0.35)
        }
        .padding(.top, dense ? 6 : 8)
    }

    private func skel(_ frac: CGFloat) -> some View {
        GeometryReader { geo in
            Capsule().fill(.white.opacity(0.08))
                .frame(width: geo.size.width * frac, height: dense ? 6 : 7)
        }
        .frame(height: dense ? 6 : 7)
    }
}

/// Now-playing transport, bottom row: shuffle · prev · play/pause · next · like, spread
/// full width with the play button largest. Shuffle + like are best-effort (Spotify
/// honors only play/pause/skip; the rest route through AppleScript where supported).
struct MediaTransport: View {
    @ObservedObject var media: MediaBridge
    @Binding var liked: Bool
    var dense: Bool

    /// Buttons render in AppSettings' order, skipping any unknown keys; an empty/
    /// all-unknown order falls back to the canonical shuffle·prev·play·next·like layout.
    private static let defaultOrder = ["shuffle", "previous", "playPause", "next", "favorite"]

    var body: some View {
        let order = resolvedOrder
        HStack(spacing: 0) {
            ForEach(Array(order.enumerated()), id: \.offset) { index, key in
                if index > 0 { Spacer(minLength: 6) }
                button(for: key)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var resolvedOrder: [String] {
        let keys = AppSettings.shared.mediaControlsOrder.filter(Self.defaultOrder.contains)
        return keys.isEmpty ? Self.defaultOrder : keys
    }

    @ViewBuilder
    private func button(for key: String) -> some View {
        switch key {
        case "shuffle":
            icon("shuffle", size: dense ? 11 : 13) { media.toggleShuffle() }
        case "previous":
            icon("backward.fill", size: dense ? 13 : 16) { media.previousTrack() }
        case "playPause":
            icon(media.isPlaying ? "pause.fill" : "play.fill", size: dense ? 17 : 22) { media.playPause() }
        case "next":
            icon("forward.fill", size: dense ? 13 : 16) { media.nextTrack() }
        case "favorite":
            icon(liked ? "heart.fill" : "heart", size: dense ? 11 : 13,
                 tint: liked ? Island.accent : .white.opacity(0.8)) {
                liked.toggle(); media.toggleLike()
            }
        default:
            EmptyView()
        }
    }

    private func icon(_ name: String, size: CGFloat,
                      tint: Color = .white.opacity(0.9),
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size + 12, height: size + 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconStyle())
    }
}

/// Cover-derived ambient glow: a heavily blurred copy of the album art that ORIGINATES
/// at the cover (left) and fades to black across the card — subtle, not a full wash.
/// Observes the bridge so it re-blooms on track change, crossfading to the new colors.
/// Non-interactive; the host clips it to the hull.
struct AmbientArt: View {
    @ObservedObject var media: MediaBridge

    var body: some View {
        ZStack {
            // blurBehindArt off → no background at all. playerTinting off → the blurred
            // art stays but desaturates to a neutral glow (no album colour wash).
            if AppSettings.shared.blurBehindArt, let image = media.artwork {
                glow(image)
                    // New track → new identity → the old glow crossfades into the new.
                    .id(media.trackTitle)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.55), value: media.trackTitle)
    }

    private func glow(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Saturate + lift so even a dark cover shows some color in the glow; when
            // tinting is off, drop saturation to 0 for a neutral (untinted) glow.
            .saturation(AppSettings.shared.playerTinting ? 1.5 : 0)
            .brightness(0.06)
            .blur(radius: 55)
            .opacity(0.5)
            // Bottom-weighted glow: a left→right fade clipped by a top↓bottom fade that
            // keeps the TOP (rail / notch seam) clear and pools the light along the
            // bottom + left, with only a little reaching the upper-mid.
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black.opacity(0.6), location: 0.4),
                        .init(color: .clear, location: 0.72),
                    ],
                    startPoint: .leading, endPoint: .trailing)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: 0.22),
                            .init(color: .black.opacity(0.3), location: 0.45),
                            .init(color: .black.opacity(0.75), location: 0.7),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top, endPoint: .bottom)
                )
            )
            .allowsHitTesting(false)
    }
}

/// Small rounded badge of the source app's icon (Spotify / Music / a browser), shown
/// on the album-art corner. The icon is resolved once per bundle id via NSWorkspace and
/// held in state; nothing renders until it resolves (or if there's no source).
struct SourceBadge: View {
    let bundleID: String?
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 15, height: 15)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 1.5, y: 0.5)
            }
        }
        .task(id: bundleID) {
            icon = bundleID.flatMap(Self.appIcon(for:))
        }
    }

    private static func appIcon(for bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// Drag-to-seek progress bar with time labels. While dragging, the fill follows
/// the finger; on release the player jumps there and the next poll trues it up.
/// Between 1Hz position ticks the fill glides instead of stepping.
struct ScrubBar: View {
    @ObservedObject var media: MediaBridge
    @State private var dragFraction: CGFloat?

    var body: some View {
        let hasDuration = media.durationSeconds > 0
        let duration = max(1, media.durationSeconds)
        let fraction = dragFraction ?? (hasDuration ? CGFloat(media.positionSeconds / duration) : 0)
        let shownSeconds = dragFraction.map { Double($0) * duration } ?? media.positionSeconds
        // Played-portion tint: .white keeps the classic look; .accent (and .albumArt,
        // since no art-derived colour is readily available here) follow the live accent.
        let fillColour: Color = AppSettings.shared.sliderColour == .white ? .white : Island.accent

        HStack(spacing: 6) {
            Text(MediaBridge.timeString(shownSeconds))
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(Island.accent)
                .lineLimit(1)
                .fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule()
                        .fill(fillColour.opacity(dragFraction != nil ? 1 : 0.85))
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
            Text(hasDuration ? MediaBridge.timeString(duration) : "--:--")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(Island.accent)
                .lineLimit(1)
                .fixedSize()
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

/// The menu-bar mirror. Its reason for existing is the row of icons the notch
/// physically covers — so those are the hero: a labelled, accent-framed tray up top.
/// Everything still visible in the real menu bar is the quiet supporting cast: a
/// wrapping grid of icon chips that fills the rest of the panel. Footer hint pins to
/// the bottom so the tab never reads as half-empty.
struct BarView: View {
    @ObservedObject var model: MenuBarItemsModel
    let geometry: NotchGeometry

    var body: some View {
        Group {
            if model.needsScreenRecording {
                permissionPrompt
            } else {
                content
            }
        }
        .task { await model.refresh(geometry: geometry) }
    }

    private var permissionPrompt: some View {
        VStack(spacing: 8) {
            EmptyState(symbol: "rectangle.dashed.badge.record",
                       title: "Perch needs Screen Recording access to mirror the menu bar")
            Button("Allow in System Settings") { model.requestScreenRecording() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.hidden.isEmpty { hiddenSection }
            visibleSection
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footerRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // The hero: items the notch is hiding, rescued into an accent-tinted tray with
    // names so each is recognisable even when its glyph is unfamiliar.
    private var hiddenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Hidden by the notch", count: model.hidden.count, accent: true)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(model.hidden) { item in
                    BarTile(item: item, labelled: true) { Task { await model.activate(item) } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Island.focus.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Island.focus.opacity(0.22), lineWidth: 1))
        )
    }

    private var visibleSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionHeader("In the menu bar", count: model.visible.count, accent: false)
            // ponytail: scrolls only if the grid ever overflows; on a notch Mac the
            // handful of menu-bar items wraps to a couple of rows and fits flat.
            ScrollView(.vertical, showsIndicators: false) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(model.visible) { item in
                        BarTile(item: item, labelled: false) { Task { await model.activate(item) } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int, accent: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(accent ? AnyShapeStyle(Island.focus) : AnyShapeStyle(Island.tertiary))
            Text("\(count)")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(accent ? AnyShapeStyle(Island.focus.opacity(0.8))
                                        : AnyShapeStyle(Island.tertiary.opacity(0.9)))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill((accent ? Island.focus : Color.white).opacity(0.13)))
        }
    }

    private var footerRow: some View {
        HStack {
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

    private var footer: (text: String, warning: Bool) {
        if let note = model.note { return (note, true) }
        if model.needsAccessibility { return ("Grant Accessibility to click items from here", true) }
        return ("Click any item to open it", false)
    }
}

/// One menu-bar item as a tappable chip — the live glyph, optionally with the owning
/// app's name beneath (used for the hidden hero, where recognisability matters most).
private struct BarTile: View {
    let item: BarItem
    var labelled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                glyph
                if labelled {
                    Text(item.name ?? item.ownerName)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Island.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 92)
                }
            }
            .padding(.horizontal, labelled ? 9 : 6)
            .padding(.vertical, labelled ? 7 : 5)
        }
        .buttonStyle(IslandChipStyle(shape: AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous))))
        .help(item.name ?? item.ownerName)
        .accessibilityLabel(Text(item.name ?? item.ownerName))
    }

    private var glyph: some View {
        Group {
            if let cg = item.image {
                Image(decorative: cg, scale: 2)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "questionmark.app.dashed")
                    .font(.system(size: 13))
                    .foregroundStyle(Island.tertiary)
            }
        }
        .frame(height: labelled ? 24 : 22)
        .frame(minWidth: labelled ? 30 : 26)
    }
}

/// Minimal wrapping flow: lays children left→right, wrapping to a new line when the
/// proposed width runs out. Native `Layout` (macOS 13+) — no dependency, no fixed
/// columns, so variable-width menu-bar glyphs (a square battery, a wide clock) each
/// take exactly the room they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxWidth { x = 0; y += rowHeight + lineSpacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowHeight + lineSpacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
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
            EmptyState(symbol: "doc.on.clipboard",
                       title: "Clipboard history is off — enable it in Settings")
        } else if history.items.isEmpty {
            EmptyState(symbol: "doc.on.clipboard", title: "Copy some text — it shows up here")
        } else {
            VStack(spacing: 7) {
                ClipSearchField(query: $query)
                let rows = filtered
                if rows.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: "No clips match “\(query)”")
                } else {
                    // Adaptive grid — one wide column on a narrow hull, more as the
                    // expanded width grows, so the clips fill the space instead of a
                    // single skinny stripe.
                    ScrollView(showsIndicators: false) {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 240), spacing: 8)],
                            spacing: 8
                        ) {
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
                            HoverButton(symbol: item.pinned ? "pin.fill" : "pin",
                                        tint: item.pinned ? Island.focus : Island.secondary,
                                        help: item.pinned ? "Unpin" : "Pin",
                                        action: onTogglePin)
                            HoverButton(symbol: "trash", tint: Island.secondary,
                                        help: "Delete", action: onDelete)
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
            // Fixed row height → uniform grid cells, so hovering (content swap) and
            // lazy re-measurement on scroll can't shift the layout (the jitter / edge
            // scroll-jumps). Hover now only fades the trailing actions, never resizes.
            .frame(height: 42)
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
