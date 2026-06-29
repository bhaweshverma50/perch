import SwiftUI

/// Weather settings: enable + units + location (auto vs a typed city) + the animation
/// richness that drives the island backdrop.
struct WeatherPanel: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        SettingsGroup("Weather") {
            ToggleRow("Show weather", isOn: $settings.weatherEnabled)
            PickerRow("Units", selection: $settings.weatherUnit)
            PickerRow("Location", selection: $settings.weatherLocationMode)
            if settings.weatherLocationMode == .manual {
                SettingsRow("City") {
                    TextField("e.g. Bangalore", text: $settings.weatherManualCity)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 170)
                        .foregroundStyle(Island.primary)
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroup("Animations") {
                PickerRow("Weather animation", selection: $settings.weatherAnimation)
                PickerRow("Preview condition", selection: $settings.weatherPreviewCondition)
            }
            NoteText("Off hides the animated precipitation. Calm is a subtle wash; Lively is fuller (rain that bounces off the bottom edge, wind-driven slant, lightning flashes). Preview forces a condition so you can test the look — set it back to Auto to follow live weather.")
        }
    }
}
