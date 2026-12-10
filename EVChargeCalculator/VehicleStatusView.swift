import SwiftUI

/// Everything the car reports, grouped in sections; values the car did not send are left out.
struct VehicleStatusView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        List {
            if let error = settingsManager.vehicleStatusError {
                Text(settingsManager.renaultErrorText(error))
                    .foregroundColor(.red)
            }
            if let status = settingsManager.vehicleStatus {
                let sections = StatusFormatter(settingsManager: settingsManager).sections(status)
                if sections.isEmpty {
                    Text(settingsManager.tr("status_empty"))
                        .foregroundColor(.secondary)
                }
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in
                            LabeledContent(row.label) {
                                Text(row.value)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                        }
                        if let mapURL = section.mapURL {
                            Link(settingsManager.tr("status_open_map"), destination: mapURL)
                        }
                    }
                }
            } else if settingsManager.vehicleStatusBusy {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(settingsManager.tr("status_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(settingsManager.tr("status_title"))
                        .font(.headline)
                    if let label = settingsManager.renaultAccount?.selectedVehicle?.label {
                        Text(label)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    settingsManager.readVehicleStatus()
                } label: {
                    if settingsManager.vehicleStatusBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(settingsManager.vehicleStatusBusy)
                .accessibilityLabel(settingsManager.tr("status_loading"))
            }
        }
        .task(id: settingsManager.renaultAccount?.selectedVin) {
            settingsManager.readVehicleStatus()
        }
    }
}

/// Info button that opens the status page; used next to the car's charge level and vehicle.
struct VehicleStatusButton: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        NavigationLink {
            VehicleStatusView(settingsManager: settingsManager)
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(settingsManager.tr("status_open"))
    }
}

struct StatusRow: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

struct StatusSection: Identifiable {
    let title: String
    let rows: [StatusRow]
    var mapURL: URL?
    var id: String { title }
}

/// Turns the raw status attributes into display rows, using the app's language and locale.
@MainActor
struct StatusFormatter {
    let settingsManager: SettingsManager
    private var locale: Locale { settingsManager.locale }

    func sections(_ status: RenaultVehicleStatus) -> [StatusSection] {
        var sections: [StatusSection] = []

        if let b = status.battery {
            let power = num(b, "chargingInstantaneousPower").flatMap { $0 > 0 ? ($0 > 100 ? $0 / 1000 : $0) : nil }
            sections.append(StatusSection(title: tr("status_section_battery"), rows: rows(
                row("status_level", num(b, "batteryLevel").map { "\(Int($0.rounded())) %" }),
                row("status_range", num(b, "batteryAutonomy").map { "\(Int($0.rounded())) km" }),
                row("status_energy", positive(num(b, "batteryAvailableEnergy")).map { format("%.1f kWh", $0) }),
                row("status_capacity", positive(num(b, "batteryCapacity")).map { format("%.1f kWh", $0) }),
                row("status_battery_temp", temperature(num(b, "batteryTemperature"))),
                row("status_plug", plugText(num(b, "plugStatus"))),
                row("status_charging", chargingText(num(b, "chargingStatus"))),
                row("status_remaining", positive(num(b, "chargingRemainingTime")).map {
                    let minutes = Int($0.rounded())
                    return String(format: "%d:%02d h", minutes / 60, minutes % 60)
                }),
                row("status_power", power.map { format("%.1f kW", $0) }),
                row("status_data_from", formatCarTimestamp(str(b, "timestamp"), locale: locale))
            )))
        }

        let vehicleRows = rows(
            row("status_mileage", positive(status.cockpit.flatMap { num($0, "totalMileage") }).map {
                "\(Int($0.rounded()).formatted(.number.locale(locale))) km"
            }),
            row("status_charge_mode", status.chargeMode.flatMap { str($0, "chargeMode") }.map(chargeModeText)),
            row("status_lock", status.lock.flatMap { str($0, "lockStatus") }.map(lockText)),
            row("status_tyres_front", tyres(status.pressure, "flPressure", "frPressure")),
            row("status_tyres_rear", tyres(status.pressure, "rlPressure", "rrPressure"))
        )
        if !vehicleRows.isEmpty {
            sections.append(StatusSection(title: tr("status_section_vehicle"), rows: vehicleRows))
        }

        if let h = status.hvac {
            let hvacRows = rows(
                row("status_outside_temp", temperature(num(h, "externalTemperature"))),
                row("status_hvac", str(h, "hvacStatus").map(onOffText)),
                row("status_hvac_threshold", num(h, "socThreshold").map { "\(Int($0.rounded())) %" }),
                row("status_hvac_next", formatCarTimestamp(str(h, "nextHvacStartDate"), locale: locale)),
                row("status_data_from", formatCarTimestamp(str(h, "lastUpdateTime"), locale: locale))
            )
            // A timestamp alone is not worth a section.
            if hvacRows.contains(where: { $0.label != tr("status_data_from") }) {
                sections.append(StatusSection(title: tr("status_section_climate"), rows: hvacRows))
            }
        }

        if let l = status.location, let lat = num(l, "gpsLatitude"), let lon = num(l, "gpsLongitude") {
            let position = String(format: "%.5f, %.5f", lat, lon)
            sections.append(StatusSection(
                title: tr("status_section_location"),
                rows: rows(
                    StatusRow(label: tr("status_position"), value: position),
                    row("status_data_from", formatCarTimestamp(str(l, "lastUpdateTime"), locale: locale))
                ),
                mapURL: URL(string: String(format: "https://maps.apple.com/?ll=%.6f,%.6f&q=%.6f,%.6f", lat, lon, lat, lon))
            ))
        }

        if let d = status.details {
            let detailRows = rows(
                row("status_model", (d["model"] as? [String: Any]).flatMap { str($0, "label") }),
                row("status_version", (d["version"] as? [String: Any]).flatMap { str($0, "label") }),
                row("status_battery_type", Self.batteryText(d)),
                row("status_plate", str(d, "registrationNumber")),
                row("status_first_registration", formatDate(str(d, "firstRegistrationDate") ?? str(d, "registrationDate"))),
                row("status_vin", str(d, "vin"))
            )
            if !detailRows.isEmpty {
                sections.append(StatusSection(title: tr("status_section_details"), rows: detailRows))
            }
        }
        return sections
    }

    /**
     Battery code (e.g. "BT4MR1") plus the capacity from the vehicle's configuration codes
     (e.g. "026KWH" in `vcd`) when present. Renault does not document the codes themselves.
     */
    static func batteryText(_ details: [String: Any]) -> String? {
        let battery = details["battery"] as? [String: Any]
        let label = (battery?["label"] as? String).map {
            $0.hasSuffix(" BATTERY") ? String($0.dropLast(" BATTERY".count)) : $0
        }
        let code = nonBlank(battery?["code"] as? String) ?? nonBlank(label)
        let kwh = (details["vcd"] as? String)?.split(separator: "/").lazy.compactMap { part -> String? in
            guard let match = part.wholeMatch(of: #/0*(\d+)KWH/#) else { return nil }
            return String(match.1)
        }.first
        switch (code, kwh) {
        case let (code?, kwh?): return "\(kwh) kWh (\(code))"
        case let (nil, kwh?): return "\(kwh) kWh"
        default: return code
        }
    }

    // MARK: - Helpers

    private func tr(_ key: String) -> String { settingsManager.tr(key) }
    private func format(_ format: String, _ value: Double) -> String { settingsManager.format(format, value) }

    private func row(_ key: String, _ value: String?) -> StatusRow? {
        value.map { StatusRow(label: tr(key), value: $0) }
    }

    private func rows(_ rows: StatusRow?...) -> [StatusRow] { rows.compactMap { $0 } }

    private func positive(_ value: Double?) -> Double? { value.flatMap { $0 > 0 ? $0 : nil } }

    private func temperature(_ value: Double?) -> String? {
        guard let value else { return nil }
        return abs(value - value.rounded()) < 0.05 ? "\(Int(value.rounded())) °C" : format("%.1f °C", value)
    }

    private func tyres(_ pressure: [String: Any]?, _ left: String, _ right: String) -> String? {
        // Reported in mbar; 0 or missing means the sensor sent nothing.
        guard let pressure, let l = positive(num(pressure, left)), let r = positive(num(pressure, right)) else {
            return nil
        }
        return settingsManager.format("%.1f | %.1f bar", l / 1000, r / 1000)
    }

    private func plugText(_ value: Double?) -> String? {
        guard let value else { return nil }
        switch Int(value.rounded()) {
        case 0: return tr("plug_unplugged")
        case -1: return tr("plug_error")
        default: return tr("plug_plugged")
        }
    }

    private func chargingText(_ value: Double?) -> String? {
        guard let value else { return nil }
        let keys: [(Double, String)] = [
            (1.0, "charging_active"), (0.0, "charging_no"), (0.1, "charging_waiting_planned"),
            (0.2, "charging_ended"), (0.3, "charging_waiting_current"), (0.4, "charging_flap_open"),
            (-1.0, "charging_error")
        ]
        return keys.first { abs(value - $0.0) < 0.01 }.map { tr($0.1) }
    }

    private func chargeModeText(_ value: String) -> String {
        switch value.lowercased() {
        case "always", "always_charging": return tr("charge_mode_always")
        case "schedule_mode", "scheduled", "scheduled_charging": return tr("charge_mode_scheduled")
        default: return value
        }
    }

    private func lockText(_ value: String) -> String {
        switch value.lowercased() {
        case "locked": return tr("lock_locked")
        case "unlocked": return tr("lock_unlocked")
        default: return value
        }
    }

    private func onOffText(_ value: String) -> String {
        switch value.lowercased() {
        case "on": return tr("state_on")
        case "off": return tr("state_off")
        default: return value
        }
    }

    /// Date only, for values like "2014-06-30" or a full ISO timestamp.
    private func formatDate(_ value: String?) -> String? {
        guard let value = Self.nonBlank(value) else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: String(value.prefix(10))) else { return value }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = parser.timeZone
        formatter.dateStyle = .medium
        return formatter.string(from: date)
    }

    private func str(_ object: [String: Any], _ key: String) -> String? {
        Self.nonBlank(object[key] as? String)
    }

    private func num(_ object: [String: Any], _ key: String) -> Double? {
        guard let number = object[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }
}
