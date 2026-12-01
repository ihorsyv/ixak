import SwiftUI

struct BatteryView: View {
    @State private var battery: BatteryInfo?
    @State private var noBattery = false
    @State private var isRefreshing = false
    @State private var lastUpdated: Date?

    var body: some View {
        Form {
            if let battery {
                Section {
                    row(en: "Condition", ru: "Состояние") {
                        battery.health.map { BilingualLabel($0.text) }
                    }
                    row(en: "Maximum Capacity", ru: "Максимальная ёмкость") {
                        battery.maxCapacityPercent.map { Text(String(format: "%.1f%%", $0)) }
                    }
                    row(en: "Cycle Count", ru: "Циклы заряда") {
                        battery.cycleCount.map { Text("\($0)") }
                    }
                    row(en: "Design Capacity", ru: "Проектная ёмкость") {
                        battery.designCapacity.map { Text("\($0) mAh") }
                    }
                    row(en: "Current Max Capacity", ru: "Текущая максимальная ёмкость") {
                        battery.maxCapacity.map { Text("\($0) mAh") }
                    }
                } header: {
                    BilingualLabel(en: "Health", ru: "Здоровье")
                }

                Section {
                    row(en: "Charge", ru: "Заряд") {
                        battery.chargePercent.map { Text("\($0)%") }
                    }
                    row(en: "Charging", ru: "Заряжается") {
                        battery.isCharging.map { BilingualLabel(en: $0 ? "Yes" : "No", ru: $0 ? "Да" : "Нет") }
                    }
                    row(en: "Temperature", ru: "Температура") {
                        battery.temperatureCelsius.map { Text(String(format: "%.1f°C", $0)) }
                    }
                } header: {
                    BilingualLabel(en: "Live Status", ru: "Текущее состояние")
                }

                if let hint = recommendation(for: battery) {
                    Section {
                        BilingualLabel(hint)
                            .font(.callout)
                            .foregroundStyle(.orange)
                    } header: {
                        BilingualLabel(en: "Recommendation", ru: "Рекомендация")
                    }
                }
            } else if noBattery {
                BilingualLabel(en: "No battery detected (desktop Mac)", ru: "Батарея не обнаружена (настольный Mac)")
            } else {
                ProgressView()
            }

            HStack {
                Button {
                    load()
                } label: {
                    BilingualLabel(en: "Refresh", ru: "Обновить")
                }
                .disabled(isRefreshing)
                if isRefreshing {
                    ProgressView().controlSize(.small)
                } else if let lastUpdated {
                    let time = lastUpdated.formatted(date: .omitted, time: .standard)
                    BilingualLabel(en: "Updated at \(time)", ru: "Обновлено в \(time)")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onSectionVisible { load() }
    }

    private func load() {
        isRefreshing = true
        Task {
            // The IOKit read is near-instant and values rarely change between
            // clicks, so without a visible beat the button looks dead. Hold the
            // spinner briefly and stamp the time so a refresh is always visible.
            async let minimumDelay: Void? = try? Task.sleep(nanoseconds: 400_000_000)
            let info = BatteryInfo.read()
            _ = await minimumDelay
            battery = info
            noBattery = (info == nil)
            lastUpdated = Date()
            isRefreshing = false
        }
    }

    /// A labeled row; a value macOS didn't report shows as "No data", not 0.
    private func row<V: View>(en: String, ru: String, @ViewBuilder value: () -> V?) -> some View {
        LabeledContent {
            if let content = value() {
                content
            } else {
                BilingualLabel(en: "No data", ru: "Нет данных").foregroundStyle(.secondary)
            }
        } label: {
            BilingualLabel(en: en, ru: ru)
        }
    }

    private func recommendation(for battery: BatteryInfo) -> BilingualText? {
        switch battery.health {
        case .serviceRecommended, .permanentFailure:
            return BilingualText(
                en: "macOS recommends battery service - contact Apple or an authorized service provider.",
                ru: "macOS рекомендует обслуживание батареи - обратитесь в Apple или авторизованный сервис."
            )
        case .poor:
            return BilingualText(
                en: "macOS rates battery health as poor - consider a battery replacement.",
                ru: "macOS оценивает состояние батареи как плохое - стоит задуматься о замене."
            )
        default:
            break
        }
        if let percent = battery.maxCapacityPercent, percent < 80 {
            return BilingualText(
                en: "Maximum capacity is below 80% - expect reduced runtime; consider a battery replacement.",
                ru: "Максимальная ёмкость ниже 80% - время работы заметно снижено, стоит задуматься о замене."
            )
        }
        if let temp = battery.temperatureCelsius, temp > 40 {
            return BilingualText(
                en: "Battery temperature is high (\(String(format: "%.0f", temp))°C) - ensure vents aren't blocked and avoid charging in direct sun/heat.",
                ru: "Высокая температура батареи (\(String(format: "%.0f", temp))°C) - проверьте вентиляцию и не заряжайте на солнце/в тепле."
            )
        }
        return nil
    }
}

extension BatteryHealth {
    /// Same wording as macOS System Settings where one exists.
    var text: BilingualText {
        switch self {
        case .good: BilingualText(en: "Normal", ru: "В норме")
        case .fair: BilingualText(en: "Fair", ru: "Удовлетворительное")
        case .poor: BilingualText(en: "Poor", ru: "Плохое")
        case .serviceRecommended: BilingualText(en: "Service Recommended", ru: "Рекомендуется обслуживание")
        case .permanentFailure: BilingualText(en: "Permanent Failure", ru: "Постоянная неисправность")
        case .other(let raw): BilingualText(en: raw, ru: raw)
        }
    }
}

#Preview {
    BatteryView()
}
