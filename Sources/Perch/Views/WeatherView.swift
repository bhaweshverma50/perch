import SwiftUI

// MARK: - Weather tile (media-tab "Home" dashboard)
//
// The narrow, glanceable weather column for the media-tab dashboard: location at the
// top, a hero row of the condition glyph beside the big temperature, the condition
// label, then a faint footnote of high/low + wind. Mirrors the calendar column's tone
// (compact rounded numerics, Island.* hierarchy, dark theme). The animated backdrop
// lives elsewhere — this is just the readable foreground.

struct WeatherTile: View {
    @ObservedObject var weather: WeatherModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            location
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Kick a refresh the first time the tile is shown.
        .task { weather.scheduleRefresh() }
    }

    // MARK: Header

    private var location: some View {
        Text(weather.locationName.isEmpty ? "Weather" : weather.locationName)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Island.secondary)
            .lineLimit(1)
    }

    // MARK: State router

    @ViewBuilder private var content: some View {
        if let now = weather.current {
            // Once we have a reading, show it regardless of a background re-fetch.
            reading(now)
        } else {
            switch weather.status {
            case .loading, .idle:
                skeleton
            case .denied:
                caption("Enable Location\nor set a city", symbol: "location.slash")
            case .error:
                caption("Weather unavailable", symbol: "exclamationmark.triangle")
            case .ok:
                // .ok but no reading yet — treat as still loading.
                skeleton
            }
        }
    }

    // MARK: Full reading

    private var unitSymbol: String { AppSettings.shared.weatherUnit.symbol }

    private func reading(_ now: WeatherNow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 6)
            // Hero: condition glyph + big temperature, vertically centred in the column.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: now.condition.symbol(isDay: now.isDay))
                    .font(.system(size: 36))
                    .symbolRenderingMode(.multicolor)
                    .frame(width: 40, alignment: .leading)
                    .accessibilityHidden(true)

                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(Int(now.temperature.rounded()))")
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                    Text(unitSymbol)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Island.secondary)
                }
            }

            Text(now.condition.label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Island.primary)
                .lineLimit(1)

            Spacer(minLength: 6)
            footnote(now)
            if !now.hourly.isEmpty {
                Divider().overlay(Island.hairline).padding(.vertical, 1)
                hourlyStrip(now.hourly)   // fills the bottom of the column
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// A compact next-few-hours strip: hour · glyph · temp, evenly spread.
    private func hourlyStrip(_ hours: [HourForecast]) -> some View {
        HStack(spacing: 0) {
            ForEach(hours.prefix(4)) { h in
                VStack(spacing: 3) {
                    Text(h.date.formatted(.dateTime.hour()))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Island.tertiary)
                    Image(systemName: h.condition.symbol(isDay: h.isDay))
                        .font(.system(size: 13))
                        .symbolRenderingMode(.multicolor)
                    Text("\(Int(h.temperature.rounded()))°")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Island.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// High/low (omitted gracefully when missing) + wind, in the faintest hierarchy.
    @ViewBuilder private func footnote(_ now: WeatherNow) -> some View {
        let parts = [highLowText(now), windText(now)].compactMap { $0 }
        if !parts.isEmpty {
            HStack(spacing: 10) {
                ForEach(parts, id: \.self) { part in
                    Text(part)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(Island.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func highLowText(_ now: WeatherNow) -> String? {
        guard let high = now.high, let low = now.low else { return nil }
        return "H:\(Int(high.rounded()))\(unitSymbol)  L:\(Int(low.rounded()))\(unitSymbol)"
    }

    private func windText(_ now: WeatherNow) -> String? {
        "\(Int(now.windKph.rounded())) km/h"
    }

    // MARK: Placeholder states

    /// A quiet skeleton while the first reading lands — a glyph stand-in beside a couple
    /// of dim bars. Honors reduce-motion by dropping the shimmer.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                bar(width: 30, height: 30, corner: 8)
                bar(width: 56, height: 26, corner: 6)
            }
            bar(width: 70, height: 11, corner: 3)
            bar(width: 90, height: 9, corner: 3)
        }
        .redacted(reason: .placeholder)
        .accessibilityElement()
        .accessibilityLabel("Loading weather")
    }

    private func bar(width: CGFloat, height: CGFloat, corner: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Island.surface)
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Island.hairline, lineWidth: 1)
            )
            .frame(width: width, height: height)
    }

    /// Calendar-column-style hint for denied / error states.
    private func caption(_ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(Island.tertiary)
            Text(text)
                .font(Island.caption)
                .foregroundStyle(Island.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
