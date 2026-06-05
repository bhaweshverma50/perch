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
        .clipShape(RoundedRectangle(cornerRadius: 12))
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
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.40))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    private let queue = DispatchQueue(label: "com.islet.cam.session")

    /// Guard against double-configuration if `start()` is called twice before a
    /// matching `stop()` (e.g. SwiftUI re-issuing onAppear).
    private var isConfigured = false

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.configureIfNeeded()
            // Re-check on this queue: a teardown may have landed first.
            guard self.isConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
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
        view.disableMirroringWhenConnected()
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {}
}

/// NSView whose backing layer IS the preview layer — no sublayer juggling, so the
/// feed resizes cleanly with the island's tall body.
private final class PreviewNSView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    private var connectionObservation: NSKeyValueObservation?

    /// Un-mirrored by user preference: show the feed as the camera sees it (like a
    /// photo, not a hand-held mirror). The layer has NO connection until the session
    /// gets its input (configured later, on the session queue) — setting the flag in
    /// makeNSView lands on nil and the default auto-mirroring silently wins. Observe
    /// the connection and apply the moment it exists.
    func disableMirroringWhenConnected() {
        applyMirroring()
        connectionObservation = previewLayer.observe(\.connection, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyMirroring() }
        }
    }

    private func applyMirroring() {
        guard let connection = previewLayer.connection,
              connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = previewLayer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
