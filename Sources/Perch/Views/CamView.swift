import SwiftUI
import AVFoundation

// MARK: - Cam — a webcam mirror inside the island

/// The one tall module (≈ 320×188 body). A live, *mirrored* webcam feed — you
/// glance at the island the way you'd glance at a mirror, so left/right must match
/// reality, not a raw camera frame.
///
/// The whole point of living in the notch is that the camera's green privacy dot
/// must track the UI exactly: the session is built + started on `.onAppear` and
/// fully torn down on `.onDisappear`. Leaving the Cam tab, collapsing the island,
/// or closing it all unmount this view, which kills the session and drops the dot.
/// We do NOT keep a warm session around for "snappiness" — a camera that stays lit
/// after you look away is a privacy bug, not a feature.
struct CamView: View {
    /// Drives the hint text. The preview layer itself is owned by `CamSession`
    /// (an NSObject we can't make @Published-friendly), so authorization is the
    /// only piece SwiftUI needs to react to.
    @State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)

    /// One session per live view. Created up front but inert until `.onAppear`
    /// calls `start()` — construction allocates nothing on the capture queue.
    @StateObject private var session = CamSession()

    /// Drives the mirror's outline (`mirrorShape`): a circle or a rounded square.
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        // 16:10 mirror, clipped to the island's tall body. The host applies outer
        // padding/bottom inset, so we just fill what we're given.
        Group {
            switch authorization {
            case .authorized:
                CameraPreview(session: session)
            case .notDetermined:
                // Don't pre-emptively prompt; we request on appear so the system
                // prompt lands while the user is actually looking at this module.
                hint("Starting camera…", symbol: "camera")
            default:
                // denied / restricted — there's no in-app recovery; point them out.
                hint("Enable Camera access in System Settings › Privacy & Security",
                     symbol: "camera.metering.none")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        // Clip the live mirror to the user's chosen outline: a circle, or a
        // continuous rounded square. Different concrete Shapes, so branch the clip.
        .modifier(MirrorClip(shape: settings.mirrorShape))
        .onAppear {
            // Request-then-start. If already authorized, requestAccess returns
            // immediately on the next runloop without re-prompting.
            AVCaptureDevice.requestAccess(for: .video) { granted in
                // Callback is off the main thread; bounce the @State mutation back.
                DispatchQueue.main.async {
                    authorization = AVCaptureDevice.authorizationStatus(for: .video)
                    guard granted else { return }
                    session.start()
                }
            }
        }
        .onDisappear {
            // The moment we leave the tab / island closes: green dot OUT.
            session.stop()
        }
    }

    private func hint(_ text: String, symbol: String) -> some View {
        EmptyState(symbol: symbol, title: text)
    }
}

/// Clips the mirror to `mirrorShape`. `clipShape` is generic over a single
/// concrete Shape, so the circle / rounded-square cases each clip in their own
/// branch rather than smuggling two types through one call.
private struct MirrorClip: ViewModifier {
    let shape: MirrorShape

    func body(content: Content) -> some View {
        switch shape {
        case .circle:
            content.clipShape(Circle())
        case .square:
            content.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Capture session owner

/// Owns the AVCaptureSession and the preview layer. All session mutation happens
/// on a dedicated serial queue — `startRunning()` blocks for tens of ms and would
/// hitch the island's spring animation if run on main, and AVFoundation requires
/// configuration to be serialized anyway.
final class CamSession: ObservableObject {
    /// Shared between this owner and the NSView so the preview layer's session is
    /// wired once and torn down here.
    let session = AVCaptureSession()

    /// Serial: every configure/start/stop is ordered, so a fast tab-toggle can't
    /// race a half-built session into `startRunning`.
    private let queue = DispatchQueue(label: "com.perch.cam.session")

    /// Guard against double-configuration if `start()` is called twice before a
    /// matching `stop()` (e.g. SwiftUI re-issuing onAppear).
    private var isConfigured = false

    /// User intent, mutated ONLY on `queue`. start() is invoked from the async
    /// requestAccess completion — which can land AFTER the user already left the
    /// tab and stop() ran. Without this flag that late start() turns the camera
    /// (and its green dot) back on with nobody watching.
    private var wantsRunning = false

    /// Wired by the preview view so mirroring can be applied to the connection —
    /// which only EXISTS once the session has its input.
    weak var previewLayer: AVCaptureVideoPreviewLayer?

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = true
            self.configureIfNeeded()
            // Re-check on this queue: a teardown may have landed first.
            guard self.wantsRunning, self.isConfigured else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async { [weak self] in self?.applyMirroring() }
        }
    }

    deinit {
        // Backstop: if the view tore down without a clean stop(), drop the feed.
        let s = session
        DispatchQueue.global().async { if s.isRunning { s.stopRunning() } }
    }

    /// MIRRORED by user preference (like FaceTime / a real mirror: lift your left
    /// hand, the motion appears on the left of the image). Deterministic — applied
    /// right after the session starts (the preview connection forms when the input
    /// lands), with one retry for the beat where the layer lags the session.
    private func applyMirroring(retry: Bool = true) {
        if let connection = previewLayer?.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        } else if retry {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.applyMirroring(retry: false)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantsRunning = false
            guard self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    /// Wire input + preset exactly once. Wrapped in begin/commitConfiguration so
    /// the session never observes a partially-attached graph.
    private func configureIfNeeded() {
        guard !isConfigured else { return }

        session.beginConfiguration()
        session.sessionPreset = .medium   // enough for a glanceable mirror, light on CPU

        // Default video device + input. If any step fails (no camera, in-use),
        // we leave the session unconfigured — the preview just shows black, which
        // is honest about "no feed" without crashing.
        guard
            let device = AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        session.commitConfiguration()
        isConfigured = true
    }
}

// MARK: - Preview layer host

/// Layer-backed NSView hosting an `AVCaptureVideoPreviewLayer`. The layer is the
/// view's backing layer so it tracks bounds automatically on resize.
private struct CameraPreview: NSViewRepresentable {
    let session: CamSession

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.previewLayer.session = session.session
        view.previewLayer.videoGravity = .resizeAspectFill
        // The session applies un-mirroring after start — the connection doesn't
        // exist yet at this point.
        session.previewLayer = view.previewLayer
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {}
}

/// NSView whose backing layer IS the preview layer — no sublayer juggling, so the
/// feed resizes cleanly with the island's tall body.
private final class PreviewNSView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = previewLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
