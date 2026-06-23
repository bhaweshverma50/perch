import AppKit
import SwiftUI

/// The first-run welcome: a short, on-brand, multi-screen paged flow that walks
/// through what Perch does and grants each permission inline. Shown once (gated on
/// `AppSettings.didOnboard`), and also re-runnable from the status menu for testing.
/// Draws from `Island` tokens and lightweight simulated-notch demos so it reads as
/// part of the app, not a stock form.
///
/// The window controller (`OnboardingWindowController`) is unchanged — it still
/// builds us with `OnboardingView(settings:onFinish:)` and closes itself when
/// `onFinish` fires.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    /// Called when the user finishes or skips — the window controller closes us.
    let onFinish: () -> Void

    /// The current screen, 0...lastStep.
    @State private var step = 0
    /// Live permission states, refreshed on a slow timer and on appear.
    @State private var granted: [OnboardingPermission.ID: Bool] = [:]
    /// Drives the green check pulse on the notch right after a grant lands.
    @State private var pulse = false
    private let poll = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

    // MARK: - Screen model

    /// What each screen shows. `perms` is the set granted by this screen's primary
    /// button (empty on the bookend screens).
    private struct Screen {
        let eyebrow: String
        /// `true` for the perm screens, whose eyebrow tints "n OF 4" with `Island.focus`.
        let stepEyebrow: Bool
        let headline: String
        let copy: String
        let demo: NotchDemo
        let perms: [OnboardingPermission]
    }

    private enum NotchDemo {
        case media, hud, menubar, mirror, today, done
    }

    private var screens: [Screen] {
        [
            Screen(
                eyebrow: "WELCOME", stepEyebrow: false,
                headline: "Your notch,\ndoing more.",
                copy: "Music, volume, your menu bar, a mirror, your day, and a clipboard shelf — all from the black bar you already have.",
                demo: .media, perms: []),
            Screen(
                eyebrow: "STEP 1 OF 4", stepEyebrow: true,
                headline: "Volume & brightness,\nin the notch.",
                copy: "Accessibility lets Perch show the volume and brightness HUD in the notch — and open your menu-bar items.",
                demo: .hud, perms: [.accessibility]),
            Screen(
                eyebrow: "STEP 2 OF 4", stepEyebrow: true,
                headline: "Your menu bar,\nmirrored.",
                copy: "Screen Recording lets Perch mirror your hidden menu-bar icons into the notch, one click away.",
                demo: .menubar, perms: [.screenRecording]),
            Screen(
                eyebrow: "STEP 3 OF 4", stepEyebrow: true,
                headline: "A mirror,\nin the notch.",
                copy: "Camera access powers the notch mirror — a quick look before a call, without opening anything.",
                demo: .mirror, perms: [.camera]),
            Screen(
                eyebrow: "STEP 4 OF 4", stepEyebrow: true,
                headline: "Today,\nat a glance.",
                copy: "Calendar and Reminders let Perch show your next events and to-dos right under the notch.",
                demo: .today, perms: [.calendar, .reminders]),
            Screen(
                eyebrow: "ALL SET", stepEyebrow: false,
                headline: "You're perched.",
                copy: "Open Perch anytime from the menu bar. Fine-tune everything in Settings whenever you like.",
                demo: .done, perms: []),
        ]
    }

    private var lastStep: Int { screens.count - 1 }
    private var screen: Screen { screens[step] }

    /// Is every permission this screen grants already granted?
    private var screenGranted: Bool {
        !screen.perms.isEmpty && screen.perms.allSatisfy { granted[$0.id] ?? false }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(step)                                    // crossfade between screens
                .transition(.opacity)
            footer
        }
        .frame(width: 440, height: 600)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .overlay(alignment: .topLeading) { backChevron }
        .onAppear(perform: refresh)
        .onReceive(poll) { _ in refresh() }
    }

    // MARK: - Content (per screen)

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            // The simulated notch hanging from the top, with this step's interior.
            NotchShell(pulse: pulse) {
                demoInterior
            }
            .padding(.bottom, 26)

            // Eyebrow.
            eyebrow
                .padding(.bottom, 12)

            // Headline.
            Text(screen.headline)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Island.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)

            // Copy.
            Text(screen.copy)
                .font(.system(size: 13))
                .foregroundStyle(Island.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 310)

            // Privacy chip (perm screens with a note).
            if let note = screenNote {
                privacyChip(note)
                    .padding(.top, 16)
            }

            Spacer(minLength: 12)
        }
        .padding(.horizontal, 28)
    }

    /// The note to surface as a privacy chip on this screen, if any.
    private var screenNote: String? {
        // First perm with a standing caveat (camera/screen recording).
        screen.perms.compactMap(\.note).first
    }

    @ViewBuilder private var eyebrow: some View {
        if screen.stepEyebrow, let range = screen.eyebrow.range(of: " OF 4") {
            // "STEP n OF 4" → tint "n OF 4" with the focus orange.
            let lead = String(screen.eyebrow[..<screen.eyebrow.index(range.lowerBound, offsetBy: -1)])
            let tail = String(screen.eyebrow[screen.eyebrow.index(range.lowerBound, offsetBy: -1)...])
            (Text(lead + " ").foregroundStyle(Island.tertiary)
                + Text(tail).foregroundStyle(Island.focus))
                .font(.system(size: 10, weight: .bold))
                .tracking(2)
        } else {
            Text(screen.eyebrow)
                .font(.system(size: 10, weight: .bold))
                .tracking(2)
                .foregroundStyle(Island.tertiary)
        }
    }

    private func privacyChip(_ note: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: screen.demo == .mirror || screen.demo == .hud ? "lock.fill" : "info.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Island.tertiary)
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(Island.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 320)
        .background(Island.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Notch demos

    @ViewBuilder private var demoInterior: some View {
        switch screen.demo {
        case .media:   MediaDemo()
        case .hud:     HUDDemo()
        case .menubar: MenuBarDemo()
        case .mirror:  MirrorDemo(shape: settings.mirrorShape)
        case .today:   TodayDemo()
        case .done:    DoneDemo()
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            ghostButton
                .frame(maxWidth: .infinity, alignment: .leading)

            StepDots(count: screens.count, active: step)

            primaryButton
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    /// Left ghost: "Skip" on welcome (jump to done), "Not now" on perm screens
    /// (advance). Hidden on the final screen.
    @ViewBuilder private var ghostButton: some View {
        if step == 0 {
            ghost("Skip") { advance(to: lastStep) }
        } else if !screen.perms.isEmpty {
            ghost("Not now") { advance(to: step + 1) }
        } else {
            // Final screen: keep the slot for layout symmetry.
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func ghost(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Island.secondary)
    }

    /// Right primary capsule. Label depends on the screen + grant state.
    private var primaryButton: some View {
        Button(action: primaryAction) {
            Text(primaryTitle)
                .font(Island.title(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .frame(height: 32)
                .background(Island.focus, in: Capsule())
        }
        .buttonStyle(IslandIconStyle())
    }

    private var primaryTitle: String {
        if step == 0 { return "Show me" }
        if step == lastStep { return "Open Perch" }
        if screen.perms.isEmpty { return "Continue" }
        return screenGranted ? "Continue" : "Grant Access"
    }

    private func primaryAction() {
        if step == lastStep {
            finish()
            return
        }
        // A perm screen whose perms aren't all granted yet → fire the prompt(s).
        if !screen.perms.isEmpty && !screenGranted {
            for perm in screen.perms { perm.request() }
            // Reflect quickly once the prompt resolves; the poll timer also covers
            // a slow grant. When it lands, `refresh()` pulses + auto-advances.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: refresh)
            return
        }
        // Welcome, an already-granted perm screen, or a non-perm step → just advance.
        advance(to: step + 1)
    }

    // MARK: - Navigation

    @ViewBuilder private var backChevron: some View {
        if step >= 1 {
            Button {
                advance(to: step - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Island.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandIconStyle())
            .padding(.top, 12)
            .padding(.leading, 12)
        }
    }

    private func advance(to target: Int) {
        let clamped = max(0, min(lastStep, target))
        withAnimation(.easeInOut(duration: 0.28)) {
            step = clamped
            pulse = false
        }
    }

    // MARK: - Behavior

    private func refresh() {
        var anyNewlyGranted = false
        for perm in OnboardingPermission.allCases {
            let now = perm.isGranted
            let was = granted[perm.id] ?? false
            if now && !was { anyNewlyGranted = true }
            granted[perm.id] = now
        }
        // If a permission this screen needed just flipped to granted, celebrate and
        // auto-advance to the next step.
        if anyNewlyGranted && !screen.perms.isEmpty && screenGranted && step < lastStep {
            celebrateAndAdvance()
        }
    }

    /// Green check pulse on the notch, then move forward.
    private func celebrateAndAdvance() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { pulse = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            advance(to: step + 1)
        }
    }

    private func finish() {
        settings.didOnboard = true
        // A fresh install has no lastSeenVersion yet; stamping it here means the
        // WhatsNew note never double-pops on the very first launch.
        if settings.lastSeenVersion == nil {
            settings.lastSeenVersion = AppVersion.current
        }
        onFinish()
    }
}

// MARK: - Notch shell

/// A black bar hanging from the top edge: flush top, rounded bottom corners, holding
/// a step's demo interior. A green check pulses over it when a grant lands. Same
/// silhouette as `SettingsNotchPreview`'s shell, kept local so onboarding stays
/// self-contained.
private struct NotchShell<Content: View>: View {
    let pulse: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: 300, height: 96)
            .background(Color.black)
            .clipShape(OnboardingBottomRoundedRect(radius: 22))
            .overlay(
                OnboardingBottomRoundedRect(radius: 22)
                    .strokeBorder(Island.hairline, lineWidth: 1)
            )
            .overlay {
                if pulse {
                    ZStack {
                        Color.black.opacity(0.6)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(Island.charge)
                            .transition(.scale.combined(with: .opacity))
                    }
                    .clipShape(OnboardingBottomRoundedRect(radius: 22))
                }
            }
            .shadow(color: Color.black.opacity(0.55), radius: 14, y: 8)
    }
}

// MARK: - Step dots

/// A row of dots; the active one stretches into a short `Island.focus` capsule.
private struct StepDots: View {
    let count: Int
    let active: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == active ? Island.focus : Island.surfaceHover)
                    .frame(width: i == active ? 18 : 6, height: 6)
                    .animation(.easeInOut(duration: 0.28), value: active)
            }
        }
    }
}

// MARK: - Demo interiors

/// Welcome — media mini: album art + two skeleton lines.
private struct MediaDemo: View {
    var body: some View {
        HStack(spacing: 11) {
            DemoArt()
            VStack(alignment: .leading, spacing: 7) {
                DemoLine(width: 110, opacity: 0.8)
                DemoLine(width: 70, opacity: 0.3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
    }
}

/// Accessibility — HUD demo: speaker + bar, sun + bar.
private struct HUDDemo: View {
    var body: some View {
        VStack(spacing: 11) {
            hudRow(symbol: "speaker.wave.2.fill", fraction: 0.62)
            hudRow(symbol: "sun.max.fill", fraction: 0.4)
        }
        .padding(.horizontal, 18)
    }

    private func hudRow(symbol: String, fraction: CGFloat) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .frame(width: 18)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16))
                    Capsule().fill(Color.white).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 6)
        }
    }
}

/// Screen Recording — a row of menu-bar SF Symbols.
private struct MenuBarDemo: View {
    private let symbols = ["wifi", "bluetooth", "battery.75", "speaker.wave.2.fill", "clock"]

    var body: some View {
        HStack(spacing: 18) {
            ForEach(symbols, id: \.self) { s in
                Image(systemName: s)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .padding(.horizontal, 18)
    }
}

/// Camera — a rounded preview tile with a person glyph, shape per `mirrorShape`.
private struct MirrorDemo: View {
    let shape: MirrorShape

    var body: some View {
        ZStack {
            tileShape
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom))
                .overlay(tileShape.stroke(Island.hairline, lineWidth: 1))
            Image(systemName: "person.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.7))
        }
        .frame(width: 64, height: 64)
    }

    /// Circle or rounded square, type-erased so the `if` can branch cleanly.
    private var tileShape: AnyShape {
        shape == .circle
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Calendar + Reminders — date block + two event skeleton lines.
private struct TodayDemo: View {
    var body: some View {
        HStack(spacing: 13) {
            VStack(spacing: 0) {
                Text("24")
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundStyle(.white)
                Text("TUE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Island.focus)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(Island.focus).frame(width: 6, height: 6)
                    DemoLine(width: 130, opacity: 0.7)
                }
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Island.charge, lineWidth: 1.4)
                        .frame(width: 6, height: 6)
                    DemoLine(width: 100, opacity: 0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
    }
}

/// Done — a calm green check.
private struct DoneDemo: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(Island.charge)
    }
}

// MARK: - Shared demo building blocks

private struct DemoArt: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.55, blue: 0.2),
                    Color(red: 0.95, green: 0.3, blue: 0.55),
                    Color(red: 0.55, green: 0.3, blue: 0.85),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 38, height: 38)
    }
}

private struct DemoLine: View {
    let width: CGFloat
    let opacity: Double
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(opacity))
            .frame(width: width, height: 6)
    }
}

// MARK: - Shape

/// A rectangle with only its two BOTTOM corners rounded — the demo notch hangs flush
/// off the top edge, just like the real one hugs the bezel. Local to onboarding so we
/// don't reach into `SettingsNotchPreview`'s private shape.
private struct OnboardingBottomRoundedRect: InsettableShape {
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let radius = min(self.radius, min(r.width, r.height) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - radius))
        p.addArc(
            center: CGPoint(x: r.maxX - radius, y: r.maxY - radius),
            radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.maxY))
        p.addArc(
            center: CGPoint(x: r.minX + radius, y: r.maxY - radius),
            radius: radius, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}
