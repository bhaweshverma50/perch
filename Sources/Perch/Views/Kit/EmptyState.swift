import SwiftUI

/// A polished empty-state: a gently animated glyph (or, optionally, a Lottie loop)
/// above a title and an optional hint. Replaces the ad-hoc `EmptyHint`, keeping the
/// same one-size/one-style discipline but adding subtle, tasteful motion so an empty
/// module reads as "calm and ready" rather than "broken".
///
/// Motion: the symbol drifts up a hair and brightens on a slow ease, settling back —
/// a breathing float, never a bounce. Degrades to stillness under Reduce Motion.
struct EmptyState: View {
    let symbol: String
    let title: String
    var hint: String?

    /// Optional Lottie loop to use instead of the SF Symbol. Wired but unused today —
    /// no clean asset ships yet, so every call site uses the native symbol path. A
    /// permissively-licensed loop dropped into the bundle can opt in here later
    /// without touching any call site's layout.
    var lottie: LottieSource?

    struct LottieSource {
        let name: String
        var bundle: Bundle = .main
    }

    var body: some View {
        VStack(spacing: 6) {
            glyph
            Text(title)
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .multilineTextAlignment(.center)
            if let hint {
                Text(hint)
                    .font(Island.micro)
                    .fontWeight(.regular)
                    .foregroundStyle(Island.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var glyph: some View {
        if let lottie {
            LottiePlayer(source: .named(lottie.name, bundle: lottie.bundle))
                .frame(width: 36, height: 36)
        } else {
            FloatingSymbol(symbol: symbol)
        }
    }
}

/// The native fallback glyph: a slow vertical drift + brightness breathe on the SF
/// Symbol. Honors Reduce Motion (renders perfectly still). Self-contained so the
/// animation owns its own lifecycle and doesn't restart on parent re-renders.
private struct FloatingSymbol: View {
    let symbol: String
    @State private var lifted = false

    private var animate: Bool { !Motion.reduceMotion }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20))
            .foregroundStyle(Island.tertiary)
            .offset(y: lifted ? -3 : 3)
            .brightness(lifted ? 0.06 : 0)
            .animation(
                animate ? .easeInOut(duration: 1.8).repeatForever(autoreverses: true) : nil,
                value: lifted
            )
            .onAppear { if animate { lifted = true } }
    }
}
