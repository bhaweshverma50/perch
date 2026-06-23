import Lottie
import SwiftUI

/// Minimal `NSViewRepresentable` wrapper around Lottie's `LottieAnimationView`.
///
/// Lottie 4.x already ships a SwiftUI `LottieView`, but it pulls in a chunk of
/// generic surface we don't need; this is the small, seek-safe slice the Island
/// uses: load by name (from a bundle) or from an already-decoded animation, loop,
/// autoplay, aspect-fit. Nothing else.
///
/// No `.lottie`/`.json` assets ship in the app yet, so this wrapper is wired but
/// currently unused at runtime — `EmptyState` falls back to a native SwiftUI
/// symbol animation until a genuinely clean asset is dropped in. Keep this tiny.
struct LottiePlayer: NSViewRepresentable {
    /// Either a name to resolve from a bundle, or a pre-decoded animation.
    enum Source {
        case named(String, bundle: Bundle = .main)
        case animation(LottieAnimation)
    }

    let source: Source
    var loopMode: LottieLoopMode = .loop
    var autoplay: Bool = true

    func makeNSView(context: Context) -> LottieAnimationView {
        let view: LottieAnimationView
        switch source {
        case let .named(name, bundle):
            view = LottieAnimationView(name: name, bundle: bundle)
        case let .animation(animation):
            view = LottieAnimationView(animation: animation)
        }
        view.contentMode = .scaleAspectFit
        view.loopMode = loopMode
        // Don't stretch — let SwiftUI size us; the view fits its content.
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        if autoplay { view.play() }
        return view
    }

    func updateNSView(_ view: LottieAnimationView, context: Context) {
        view.loopMode = loopMode
        // Seek-safe: only (re)start if we're meant to be playing and aren't already.
        // Avoids restarting the animation from frame 0 on every SwiftUI re-render.
        if autoplay, !view.isAnimationPlaying {
            view.play()
        } else if !autoplay, view.isAnimationPlaying {
            view.pause()
        }
    }
}
