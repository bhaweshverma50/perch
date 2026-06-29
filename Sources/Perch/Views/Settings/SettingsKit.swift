import SwiftUI

// MARK: - Option protocol

/// A pickable settings enum: case-iterable, identifiable, hashable, and able to
/// render a human label. `PickerRow` is generic over this so every `SettingsEnums`
/// case can drive a menu without per-type boilerplate.
///
/// Swift can't constrain a generic on "has a `label` property", so we name that
/// requirement here and conform the enums in one extension below.
protocol SettingsOption: CaseIterable, Identifiable, Hashable where AllCases: RandomAccessCollection {
    var label: String { get }
}

extension NotchHeightMode: SettingsOption {}
extension SliderColour: SettingsOption {}
extension MirrorShape: SettingsOption {}
extension SneakPeekStyle: SettingsOption {}
extension HUDProgressStyle: SettingsOption {}
extension HUDClosedStyle: SettingsOption {}
extension OptionKeyBehavior: SettingsOption {}
extension GestureSensitivity: SettingsOption {}
extension AccentChoice: SettingsOption {}
extension QuickShareService: SettingsOption {}
extension FullScreenBehavior: SettingsOption {}
extension WeatherUnit: SettingsOption {}
extension WeatherLocationMode: SettingsOption {}
extension WeatherAnimationLevel: SettingsOption {}
extension WeatherPreviewCondition: SettingsOption {}
extension IdleFaceColor: SettingsOption {}

// MARK: - Group container

/// A titled, bordered card. Rows handed in via the builder are stacked and hairline-
/// separated; the optional uppercase header sits above the card, with an optional
/// status pill ("Beta"/"New"/"Soon") trailing it.
struct SettingsGroup<Content: View>: View {
    private let header: String?
    private let tag: String?
    private let content: Content

    init(_ header: String? = nil, tag: String? = nil, @ViewBuilder content: () -> Content) {
        self.header = header
        self.tag = tag
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if header != nil || tag != nil {
                HStack(spacing: 7) {
                    if let header {
                        Text(header.uppercased())
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(Island.tertiary)
                    }
                    if let tag {
                        SettingsPill(tag)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
            }

            VStack(spacing: 0) {
                _VariadicView.Tree(DividedRows()) {
                    content
                }
            }
            .background(Island.surface)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Island.hairline, lineWidth: 1)
            )
        }
    }
}

/// Lays out a group's child rows, inserting a hairline `Divider` between each.
private struct DividedRows: _VariadicView_MultiViewRoot {
    @ViewBuilder
    func body(children: _VariadicView.Children) -> some View {
        ForEach(children) { child in
            if child.id != children.first?.id {
                Divider().overlay(Island.hairline)
            }
            child
        }
    }
}

/// A small status capsule for group tags ("Beta", "New", "Soon").
struct SettingsPill: View {
    private let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(Island.accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Island.accent.opacity(0.16))
            .clipShape(Capsule())
    }
}

/// A subtle inline "Soon" badge that trails a row title whose behavior isn't wired
/// up yet. Greyer than `SettingsPill` so it reads as disabled rather than featured.
struct SoonBadge: View {
    var body: some View {
        Text("Soon".uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(Island.tertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Island.surfaceHover)
            .clipShape(Capsule())
    }
}

private extension View {
    /// Dims and fully disables a row whose behavior is "coming soon".
    @ViewBuilder
    func soonStyle(_ soon: Bool) -> some View {
        if soon {
            self.opacity(0.45)
                .disabled(true)
                .allowsHitTesting(false)
        } else {
            self
        }
    }
}

// MARK: - Row

/// A single settings row: a title (with optional subtitle) on the left, the supplied
/// trailing control pinned right. Fixed min-height so rows align cleanly in a group.
struct SettingsRow<Trailing: View>: View {
    private let title: String
    private let subtitle: String?
    private let soon: Bool
    private let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, soon: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.soon = soon
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(Island.primary)
                    if soon { SoonBadge() }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Island.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
    }
}

// MARK: - Convenience rows

/// A row whose trailing control is a tinted native switch.
struct ToggleRow: View {
    private let title: String
    private let subtitle: String?
    private let soon: Bool
    private let isOn: Binding<Bool>

    init(_ title: String, subtitle: String? = nil, soon: Bool = false, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.soon = soon
        self.isOn = isOn
    }

    var body: some View {
        SettingsRow(title, subtitle: subtitle, soon: soon) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Island.accent)
        }
        .soonStyle(soon)
    }
}

/// A row whose trailing control is a `Menu` listing every case of a `SettingsOption`
/// enum; the current selection's `label` shows in the menu's button with a chevron.
struct PickerRow<T: SettingsOption>: View {
    private let title: String
    private let subtitle: String?
    private let soon: Bool
    private let selection: Binding<T>

    init(_ title: String, subtitle: String? = nil, soon: Bool = false, selection: Binding<T>) {
        self.title = title
        self.subtitle = subtitle
        self.soon = soon
        self.selection = selection
    }

    var body: some View {
        SettingsRow(title, subtitle: subtitle, soon: soon) {
            Menu {
                ForEach(Array(T.allCases)) { option in
                    Button {
                        selection.wrappedValue = option
                    } label: {
                        if option == selection.wrappedValue {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
                    }
                }
            } label: {
                MenuLabel(text: selection.wrappedValue.label)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .tint(Island.accent)
        }
        .soonStyle(soon)
    }
}

/// The label shown inside a `PickerRow` / free-form settings `Menu`: current value
/// plus a chevron, in a faint rounded chip.
struct MenuLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(Island.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Island.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Island.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// A row whose trailing control is a fixed-width slider plus a tabular value label.
struct SliderRow: View {
    private let title: String
    private let soon: Bool
    private let value: Binding<Double>
    private let range: ClosedRange<Double>
    private let format: (Double) -> String

    init(_ title: String, soon: Bool = false, value: Binding<Double>, in range: ClosedRange<Double>, format: @escaping (Double) -> String) {
        self.title = title
        self.soon = soon
        self.value = value
        self.range = range
        self.format = format
    }

    var body: some View {
        SettingsRow(title, soon: soon) {
            HStack(spacing: 10) {
                Slider(value: value, in: range)
                    .frame(width: 210)
                    .tint(Island.accent)
                Text(format(value.wrappedValue))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Island.secondary)
                    .frame(width: 46, alignment: .trailing)
            }
        }
        .soonStyle(soon)
    }
}

/// A display-only row showing a keyboard shortcut as a chip on the trailing edge.
/// Recording/rebinding is a later phase — this just renders the bound keys.
struct KeybindRow: View {
    let title: String; var subtitle: String? = nil; let keys: String
    var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            Text(keys).font(.system(size: 13, weight: .semibold)).foregroundStyle(Island.primary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Island.surfaceHover).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// A small footnote rendered under a group.
struct NoteText: View {
    private let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(Island.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}
