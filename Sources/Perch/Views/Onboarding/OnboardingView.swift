import AppKit
import SwiftUI

/// The first-run welcome: a short, on-brand intro to Perch plus an inline
/// permissions step. Shown once (gated on `AppSettings.didOnboard`), and also
/// re-runnable from the status menu for testing. Draws from `Island` tokens so it
/// reads as part of the app, not a stock form.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    /// Called when the user finishes or skips — the window controller closes us.
    let onFinish: () -> Void

    /// Live permission states, refreshed on a slow timer and on window focus.
    @State private var granted: [OnboardingPermission.ID: Bool] = [:]
    private let poll = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            hero
            Divider().overlay(Island.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    features
                    permissions
                }
                .padding(20)
            }
            Divider().overlay(Island.hairline)
            footer
        }
        .frame(width: 460, height: 560)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onAppear(perform: refresh)
        .onReceive(poll) { _ in refresh() }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: 8) {
            Image(systemName: "capsule.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Island.focus)
                .padding(.bottom, 2)
            Text("Welcome to Perch")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Island.primary)
            Text("Your notch, doing more.")
                .font(Island.body)
                .foregroundStyle(Island.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 22)
    }

    // MARK: - Features

    private struct Feature: Identifiable {
        let id = UUID()
        let symbol: String
        let title: String
        let blurb: String
    }

    private let featureList: [Feature] = [
        .init(symbol: "play.circle", title: "Media & now-playing",
              blurb: "Controls and artwork ride the notch from any app."),
        .init(symbol: "slider.horizontal.3", title: "Volume & brightness",
              blurb: "Live in the notch — no more clunky system HUD."),
        .init(symbol: "menubar.rectangle", title: "Menu-bar mirror",
              blurb: "Hidden menu-bar icons, one click away under the notch."),
        .init(symbol: "doc.on.clipboard", title: "Clipboard & shelf",
              blurb: "Recent copies and a quick drop-zone for files."),
    ]

    private var features: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("WHAT IT DOES")
                .font(Island.micro)
                .foregroundStyle(Island.tertiary)
            ForEach(featureList) { f in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: f.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Island.focus)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title)
                            .font(Island.title())
                            .foregroundStyle(Island.primary)
                        Text(f.blurb)
                            .font(Island.caption)
                            .foregroundStyle(Island.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Permissions

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PERMISSIONS")
                .font(Island.micro)
                .foregroundStyle(Island.tertiary)
            Text("Grant these now, or later in System Settings — Perch still launches either way.")
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(OnboardingPermission.allCases) { perm in
                PermissionRow(
                    permission: perm,
                    isGranted: granted[perm.id] ?? false,
                    onGrant: {
                        perm.request()
                        // Reflect quickly after the prompt resolves.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: refresh)
                    }
                )
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Button("Skip for now", action: finish)
                .buttonStyle(.plain)
                .font(Island.body)
                .foregroundStyle(Island.secondary)
            Spacer()
            Button(action: finish) {
                Text("Get started")
                    .font(Island.title(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .frame(height: 30)
                    .background(Island.focus, in: Capsule())
            }
            .buttonStyle(IslandIconStyle())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Behavior

    private func refresh() {
        for perm in OnboardingPermission.allCases {
            granted[perm.id] = perm.isGranted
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

/// One permission line: icon + why, a live ✓ / "Grant" affordance, and an optional
/// standing caveat. Hover/press polish via the shared Island styles.
private struct PermissionRow: View {
    let permission: OnboardingPermission
    let isGranted: Bool
    let onGrant: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: permission.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isGranted ? Island.charge : Island.secondary)
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.title)
                        .font(Island.title())
                        .foregroundStyle(Island.primary)
                    Text(permission.why)
                        .font(Island.caption)
                        .foregroundStyle(Island.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                affordance
            }
            if let note = permission.note {
                Text(note)
                    .font(Island.micro)
                    .fontWeight(.regular)
                    .foregroundStyle(Island.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 36)
            }
        }
        .padding(12)
        .background(Island.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private var affordance: some View {
        if isGranted {
            Label("Granted", systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(Island.caption)
                .foregroundStyle(Island.charge)
        } else {
            Button(action: onGrant) {
                Text("Grant")
                    .font(Island.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Island.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .background(Island.surfaceHover, in: Capsule())
            }
            .buttonStyle(IslandIconStyle())
            .fixedSize()
        }
    }
}
