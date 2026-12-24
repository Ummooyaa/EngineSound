import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct ChargeLiveActivity: Widget {
    private static let islandInset: CGFloat = 8

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ChargeActivityAttributes.self) { context in
            ChargeActivityLockScreenView(context: context)
        } dynamicIsland: { context in
            // The Dynamic Island is always dark.
            let palette = WidgetPalette(.dark)
            let state = context.state
            let reading = state.reading
            let tint = palette.tint(for: state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(verbatim: reading.percentText)
                            .monospacedDigit()
                            .contentTransition(.identity)
                            .transaction { $0.animation = nil }
                    } icon: {
                        Image(systemName: reading.symbolName)
                            .foregroundStyle(palette.tint(for: reading))
                    }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(reading.statusTitle)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        // The island's corners cut into the outer few points of the
                        // top and bottom rows: the last letter here, and the End
                        // button below, were clipped.
                        .padding(.trailing, Self.islandInset)
                }
                DynamicIslandExpandedRegion(.center) {
                    PrimaryMetricView(state: state,
                                      palette: palette,
                                      size: 28,
                                      isStale: context.isStale,
                                      inlineCaption: false)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        SecondaryMetrics(state: state, palette: palette)
                        LevelBar(percent: reading.percent,
                                 tint: palette.tint(for: reading),
                                 track: palette.track,
                                 height: 5)
                        // The status is already in the top corner.
                        ActivityFootnote(context: context, palette: palette, showsStatus: false)
                    }
                    .padding(.horizontal, Self.islandInset)
                }
            } compactLeading: {
                // Muse改：左侧按设置显示，旧状态无此字段时默认充电瓦数。
                CompactSideMetric(metric: state.leftMetric ?? .chargingPower,
                                  state: state, palette: palette, tint: tint,
                                  isStale: context.isStale)
            } compactTrailing: {
                // Muse改：右侧按设置显示，旧状态无此字段时默认下载速度。
                CompactSideMetric(metric: state.rightMetric ?? .downloadSpeed,
                                  state: state, palette: palette, tint: tint,
                                  isStale: context.isStale)
            } minimal: {
                Image(systemName: symbol(for: state.selectedMetric))
                    .foregroundStyle(context.isStale ? palette.muted : tint)
            }
            .keylineTint(tint)
        }
    }
}

struct ChargeActivityLockScreenView: View {
    @Environment(\.colorScheme) private var scheme
    let context: ActivityViewContext<ChargeActivityAttributes>

    var body: some View {
        let palette = WidgetPalette(scheme)
        let state = context.state
        let reading = state.reading
        // The Lock Screen gives an activity about 160 pt of height. Everything here has
        // to fit inside it, padding included, or the system clips the top and bottom.
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PrimaryMetricView(state: state,
                                  palette: palette,
                                  size: 34,
                                  isStale: context.isStale)
                Spacer(minLength: 8)
                Text(verbatim: reading.percentText)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
            }
            SecondaryMetrics(state: state, palette: palette)
                .opacity(context.isStale ? 0.55 : 1)
            LevelBar(percent: reading.percent,
                     tint: palette.tint(for: reading),
                     track: palette.track,
                     height: 6)
            ActivityFootnote(context: context, palette: palette)
        }
        .padding(16)
        .activitySystemActionForegroundColor(palette.tint(for: state))
    }
}

/// The selected reading: symbol, number and a caption saying what it is. On the Lock
/// Screen the caption follows the number on the same line; the island's centre is
/// too narrow for that, so there it goes underneath.
private struct PrimaryMetricView: View {
    let state: ChargeActivityContentState
    let palette: WidgetPalette
    let size: CGFloat
    let isStale: Bool
    var inlineCaption = true

    var body: some View {
        let layout = inlineCaption
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: symbol(for: state.selectedMetric))
                    .font(.system(size: size * 0.5, weight: .bold))
                Text(verbatim: numericValue(for: state.selectedMetric, state: state)
                    .map(oneDecimal) ?? "—")
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
                Text(verbatim: unit(for: state.selectedMetric))
                    .font(.system(size: max(11, size * 0.42),
                                  weight: .medium,
                                  design: .rounded))
            }
            .foregroundStyle(isStale ? palette.muted : palette.tint(for: state))
            .lineLimit(1)
            .layoutPriority(1)

            caption
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(for: state.selectedMetric))
        .accessibilityValue(Text(verbatim: formattedValue(for: state.selectedMetric,
                                                          state: state)))
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private var caption: some View {
        switch state.selectedMetric {
        case .chargingPower:
            if let source = state.reading.source {
                Text(source.caption)
            }
        case .hottestTemperature:
            if let name = state.hottestSensorName {
                Text(verbatim: name)
                    .fontDesign(.monospaced)
            } else {
                Text(label(for: .hottestTemperature))
            }
        case .socTemperature, .batteryTemperature, .downloadSpeed, .batteryPercent,
             .displayTemperature, .chargerTemperature:
            Text(label(for: state.selectedMetric))
        }
    }
}

/// The three readings that are not the primary one, one line each. A cell of icon,
/// label and value stacked three high did not fit the Lock Screen's height, and
/// repeated the primary reading besides.
private struct SecondaryMetrics: View {
    let state: ChargeActivityContentState
    let palette: WidgetPalette

    var body: some View {
        HStack(spacing: 10) {
            // Muse改：展开和锁屏也显示下载速度。
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.cyan)
                Text(verbatim: downloadSpeedText(state.downloadBytesPerSecond) + "/s")
                    .monospacedDigit()
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .lineLimit(1)
            // Muse改：屏幕/充电芯片温度只在紧凑岛按设置显示，展开行不加，
            // 免得一行塞太多读数挤爆。
            ForEach(LiveActivityMetric.allCases.filter {
                $0 != state.selectedMetric && $0 != .downloadSpeed && $0 != .batteryPercent
                    && $0 != .displayTemperature && $0 != .chargerTemperature
            }) { metric in
                HStack(spacing: 4) {
                    Image(systemName: symbol(for: metric))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(metricTint(metric, state: state, palette: palette))
                    Text(shortLabel(for: metric))
                        .foregroundStyle(palette.muted)
                    Text(verbatim: shortValue(for: metric, state: state))
                        .monospacedDigit()
                        .contentTransition(.identity)
                        .transaction { $0.animation = nil }
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(for: metric))
                .accessibilityValue(Text(verbatim: formattedValue(for: metric, state: state)))
            }
        }
    }
}

/// Muse改：灵动岛左/右侧按设置渲染一个指标。
private struct CompactSideMetric: View {
    let metric: LiveActivityMetric
    let state: ChargeActivityContentState
    let palette: WidgetPalette
    let tint: Color
    let isStale: Bool

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: icon)
            Text(verbatim: text)
                .monospacedDigit()
                .contentTransition(.identity)
                .transaction { $0.animation = nil }
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .foregroundStyle(isStale ? palette.muted : color)
    }

    private var icon: String {
        switch metric {
        case .chargingPower: "bolt.fill"
        case .batteryTemperature: "battery.100percent"
        case .socTemperature: "cpu"
        case .hottestTemperature: "thermometer.high"
        case .downloadSpeed: "arrow.down"
        case .batteryPercent: "battery.100percent"
        case .displayTemperature: "iphone"
        case .chargerTemperature: "bolt.square"
        }
    }

    private var text: String {
        switch metric {
        case .chargingPower:
            state.reading.watts.map { oneDecimal($0) + "W" } ?? "--W"
        case .downloadSpeed:
            downloadSpeedText(state.downloadBytesPerSecond) + "/s"
        case .batteryPercent:
            state.reading.percentText
        case .socTemperature, .batteryTemperature, .hottestTemperature,
             .displayTemperature, .chargerTemperature:
            shortValue(for: metric, state: state)
        }
    }

    private var color: Color {
        switch metric {
        case .downloadSpeed: Color.cyan
        case .batteryTemperature: palette.temperatureTint(state.batteryTemperature)
        case .socTemperature: palette.temperatureTint(state.socTemperature)
        case .hottestTemperature: palette.temperatureTint(state.hottestTemperature)
        case .displayTemperature: palette.temperatureTint(state.displayTemperature)
        case .chargerTemperature: palette.temperatureTint(state.chargerTemperature)
        case .chargingPower, .batteryPercent: tint
        }
    }
}

private struct CompactMetricValue: View {
    let state: ChargeActivityContentState

    var body: some View {
        Text(verbatim: shortValue(for: state.selectedMetric, state: state))
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
    }
}

/// Status and when the charge began — or, once the app has stopped updating, a plain
/// statement that the numbers above are paused. The temperatures are in the row above.
struct ActivityFootnote: View {
    let context: ActivityViewContext<ChargeActivityAttributes>
    let palette: WidgetPalette
    var showsStatus = true

    var body: some View {
        HStack(spacing: 6) {
            if context.isStale {
                Label("Paused — open MiniWatts to resume", systemImage: "pause.circle")
                    .foregroundStyle(palette.loss)
            } else if showsStatus {
                Text(context.state.reading.statusTitle)
            }
            Spacer(minLength: 6)
            // Dropped while paused: the line is too narrow for both, and the pause
            // message was the one being cut short.
            if !context.isStale {
                Text("Since \(Text(context.attributes.startedAt, style: .time))")
            }
            // The one way to close the activity while MiniWatts is suspended or killed:
            // iOS wakes the app to perform the intent.
            Button(intent: EndChargeActivityIntent()) {
                Label("End", systemImage: "xmark")
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.track))
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(palette.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// The number shown for a metric, temperatures in the scale the app was set to. The
/// unit after it stays a bare "°" either way: the Lock Screen has no width to spare.
private func numericValue(
    for metric: LiveActivityMetric,
    state: ChargeActivityContentState
) -> Double? {
    let unit = state.temperatureUnit ?? TemperatureUnitSetting.shared.resolved
    switch metric {
    case .chargingPower: return state.reading.watts
    case .socTemperature: return state.socTemperature.map(unit.value(fromCelsius:))
    case .batteryTemperature: return state.batteryTemperature.map(unit.value(fromCelsius:))
    case .hottestTemperature: return state.hottestTemperature.map(unit.value(fromCelsius:))
    case .downloadSpeed: return state.downloadBytesPerSecond.map { $0 / 1024 / 1024 }
    case .batteryPercent: return state.reading.percent.map(Double.init)
    case .displayTemperature: return state.displayTemperature.map(unit.value(fromCelsius:))
    case .chargerTemperature: return state.chargerTemperature.map(unit.value(fromCelsius:))
    }
}

private func label(for metric: LiveActivityMetric) -> LocalizedStringKey {
    switch metric {
    case .chargingPower: "Charging power"
    case .socTemperature: "SoC temperature"
    case .batteryTemperature: "Battery temperature"
    case .hottestTemperature: "Hottest component"
    case .downloadSpeed: "Download speed"
    case .batteryPercent: "Battery level"
    case .displayTemperature: "Display temperature"
    case .chargerTemperature: "Charge IC temperature"
    }
}

private func shortLabel(for metric: LiveActivityMetric) -> LocalizedStringKey {
    switch metric {
    case .chargingPower: "Power"
    case .socTemperature: "SoC"
    case .batteryTemperature: "Battery"
    case .hottestTemperature: "Hottest"
    case .downloadSpeed: "Download"
    case .batteryPercent: "Battery"
    case .displayTemperature: "Display"
    case .chargerTemperature: "Charge IC"
    }
}

private func symbol(for metric: LiveActivityMetric) -> String {
    switch metric {
    case .chargingPower: "bolt.fill"
    case .socTemperature: "cpu"
    case .batteryTemperature: "battery.100percent"
    case .hottestTemperature: "thermometer.high"
    case .downloadSpeed: "arrow.down"
    case .batteryPercent: "battery.100percent"
    case .displayTemperature: "iphone"
    case .chargerTemperature: "bolt.square"
    }
}

private func metricTint(
    _ metric: LiveActivityMetric,
    state: ChargeActivityContentState,
    palette: WidgetPalette
) -> Color {
    switch metric {
    case .chargingPower: palette.tint(for: state.reading)
    case .socTemperature: palette.temperatureTint(state.socTemperature)
    case .batteryTemperature: palette.temperatureTint(state.batteryTemperature)
    case .hottestTemperature: palette.temperatureTint(state.hottestTemperature)
    case .downloadSpeed: Color.cyan
    case .batteryPercent: palette.tint(for: state.reading)
    case .displayTemperature: palette.temperatureTint(state.displayTemperature)
    case .chargerTemperature: palette.temperatureTint(state.chargerTemperature)
    }
}

private func unit(for metric: LiveActivityMetric) -> String {
    switch metric {
    case .chargingPower: "W"
    case .downloadSpeed: "M/s"
    case .batteryPercent: "%"
    case .socTemperature, .batteryTemperature, .hottestTemperature,
         .displayTemperature, .chargerTemperature: "°"
    }
}

private func oneDecimal(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)))
}

private func shortValue(
    for metric: LiveActivityMetric,
    state: ChargeActivityContentState
) -> String {
    guard let value = numericValue(for: metric, state: state) else { return "—" }
    return oneDecimal(value) + unit(for: metric)
}

private func formattedValue(
    for metric: LiveActivityMetric,
    state: ChargeActivityContentState
) -> String {
    guard numericValue(for: metric, state: state) != nil else {
        return String(localized: "No reading")
    }
    return shortValue(for: metric, state: state)
}

/// Muse改：下载速度紧凑格式，如 512K、1.2M、3.4G（每秒）。
private func downloadSpeedText(_ bytesPerSecond: Double?) -> String {
    guard let value = bytesPerSecond else { return "--" }
    if value < 1024 { return "0K" }
    if value < 1024 * 1024 {
        return String(format: "%.0fK", value / 1024)
    }
    if value < 1024 * 1024 * 1024 {
        return String(format: "%.1fM", value / 1024 / 1024)
    }
    return String(format: "%.1fG", value / 1024 / 1024 / 1024)
}

#Preview("Lock Screen", as: .content,
         using: ChargeActivityAttributes(startedAt: .now.addingTimeInterval(-1_800),
                                         startPercent: 41)) {
    ChargeLiveActivity()
} contentStates: {
    ChargeActivityContentState(
        reading: ChargeReading(date: .now,
                               percent: 72,
                               externalConnected: true,
                               isCharging: true,
                               watts: 18.4,
                               source: .charger,
                               batteryTemperature: 33.6),
        socTemperature: 39.2,
        hottestTemperature: 41.3,
        hottestSensorName: "PMU tdie1",
        selectedMetric: .chargingPower
    )
}
