import SwiftUI

/// A borderless icon (or icon + label) button that reveals/elevates on hover —
/// the rollover pattern that was inlined as `ClipRowAction` in the clipboard rows.
///
/// At rest it sits quietly tinted; on hover it brightens and lifts (via the shared
/// `IslandIconStyle`), and presses shrink. Draws only from `Island` tokens.
struct HoverButton: View {
    let symbol: String
    /// Optional trailing label; when nil the button is icon-only (the common case).
    var label: String?
    /// Tint at rest. Hover/press feedback rides on top via `IslandIconStyle`.
    var tint: Color = Island.secondary
    var size: CGFloat = 11
    /// Hit-target side for the icon-only form.
    var hitSide: CGFloat = 22
    /// Accessibility label + tooltip. Falls back to `label`, then `symbol`.
    var help: String?
    let action: () -> Void

    private var helpText: String { help ?? label ?? symbol }

    var body: some View {
        Button(action: action) {
            if let label {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: size, weight: .semibold))
                    Text(label)
                        .font(Island.caption)
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .frame(height: hitSide)
                .contentShape(Rectangle())
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: hitSide, height: hitSide)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(IslandIconStyle())
        .help(helpText)
        .accessibilityLabel(Text(helpText))
    }
}
