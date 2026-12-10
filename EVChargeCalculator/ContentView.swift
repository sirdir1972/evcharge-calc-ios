import SwiftUI

struct ContentView: View {
    @StateObject private var settingsManager = SettingsManager()
    @Environment(\.scenePhase) private var scenePhase
    /// Counts returns to the foreground, so car and charger are read again.
    @State private var foregroundCount = 0
    @State private var wasInBackground = false
    @State private var currentSOCText: String = ""
    @State private var targetSOCText: String = ""
    @State private var showingSettings = false
    @StateObject private var goEChargerAPI = GoEChargerAPI()
    @State private var isPushingLimit = false
    @State private var chargerLimit: GoEChargerResult<Double>?
    @State private var pushResult: GoEChargerLimitUpdate?
    @State private var limitReloads = 0
    
    // Validation states
    @State private var currentSOCError: String? = nil
    @State private var targetSOCError: String? = nil
    
    private var requiredEnergy: Double {
        settingsManager.calculateRequiredEnergy(from: settingsManager.currentSOC, to: settingsManager.targetSOC)
    }
    
    private var socDifference: Double {
        settingsManager.targetSOC - settingsManager.currentSOC
    }
    
    private var chargerAddress: String? {
        let address = settingsManager.goEChargerIpAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return settingsManager.goEChargerEnabled && !address.isEmpty ? address : nil
    }

    /// The displayed value (0.01 kWh steps) in Wh, so the charger gets exactly what is shown.
    private var requestedLimitWh: Int? {
        let wattHours = (requiredEnergy * 100).rounded() * 10
        guard let value = Int(exactly: wattHours), value > 0 else { return nil }
        return value
    }

    /// Reads the charger limit again when the address changes, settings close or on reload.
    private var chargerLimitTaskID: String? {
        guard !showingSettings, let address = chargerAddress else { return nil }
        return "\(address)#\(limitReloads)#\(foregroundCount)"
    }

    private var chargerStatusText: String {
        if isPushingLimit { return settingsManager.tr("goe_limit_verifying") }
        guard let chargerLimit else { return settingsManager.tr("goe_limit_loading") }
        guard chargerLimit.success else { return settingsManager.tr("goe_limit_unavailable") }
        guard let wattHours = chargerLimit.data else { return settingsManager.tr("goe_limit_disabled") }
        return settingsManager.trFormat("goe_limit_actual", wattHours / 1000)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Main Content
                ScrollView {
                    VStack(spacing: 12) {
                        // Header info
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(settingsManager.tr("app_name"))
                                    .font(.title2)
                                    .fontWeight(.bold)
                                Text(settingsManager.format("%.1f kWh (%.0f%% SOH)", settingsManager.effectiveBatteryCapacity, settingsManager.stateOfHealth))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button(action: {
                                showingSettings = true
                            }) {
                                Image(systemName: "gearshape.fill")
                                    .font(.title3)
                                    .foregroundColor(.secondary)
                                    .padding(8)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Circle())
                            }
                            .disabled(isPushingLimit)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        
                        // Input Card
                        VStack(spacing: 16) {
                            // Current SOC
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(settingsManager.tr("current_charge"))
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    HStack(spacing: 2) {
                                        TextField("", text: $currentSOCText)
                                            .keyboardType(.numberPad)
                                            .multilineTextAlignment(.trailing)
                                            .font(.title3.weight(.bold))
                                            .foregroundColor(.orange)
                                            .frame(width: 44)
                                            .onChange(of: currentSOCText) { _, newValue in
                                                let validation = settingsManager.validateSOCInput(newValue)
                                                currentSOCError = validation.error
                                                if let value = validation.value {
                                                    settingsManager.setCurrentSOC(value)
                                                    targetSOCText = String(format: "%.0f", settingsManager.targetSOC)
                                                }
                                            }
                                        Text("%")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(8)
                                }
                                
                                Slider(value: Binding(
                                    get: { settingsManager.currentSOC },
                                    set: { newValue in
                                        settingsManager.setCurrentSOC(newValue)
                                        currentSOCText = String(format: "%.0f", newValue)
                                        targetSOCText = String(format: "%.0f", settingsManager.targetSOC)
                                        currentSOCError = nil
                                    }
                                ), in: 0...100, step: 1)
                                .accentColor(.orange)

                                if settingsManager.renaultAccount != nil {
                                    CarSocStatus(settingsManager: settingsManager)
                                }
                            }
                            
                            Divider()
                            
                            // Target SOC
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(settingsManager.tr("target_charge"))
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    HStack(spacing: 2) {
                                        TextField("", text: $targetSOCText)
                                            .keyboardType(.numberPad)
                                            .multilineTextAlignment(.trailing)
                                            .font(.title3.weight(.bold))
                                            .foregroundColor(.green)
                                            .frame(width: 44)
                                            .onChange(of: targetSOCText) { _, newValue in
                                                let validation = settingsManager.validateSOCInput(newValue)
                                                targetSOCError = validation.error
                                                if let value = validation.value {
                                                    settingsManager.setTargetSOC(value)
                                                    currentSOCText = String(format: "%.0f", settingsManager.currentSOC)
                                                }
                                            }
                                        Text("%")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .cornerRadius(8)
                                }
                                
                                Slider(value: Binding(
                                    get: { settingsManager.targetSOC },
                                    set: { newValue in
                                        settingsManager.setTargetSOC(newValue)
                                        targetSOCText = String(format: "%.0f", newValue)
                                        currentSOCText = String(format: "%.0f", settingsManager.currentSOC)
                                        targetSOCError = nil
                                    }
                                ), in: 0...100, step: 1)
                                .accentColor(.green)
                                
                                // Quick Presets row directly below Target Charge
                                HStack(spacing: 8) {
                                    PresetChip(
                                        title: settingsManager.tr("preset_daily_80"),
                                        isSelected: abs(settingsManager.targetSOC - 80.0) < 0.5
                                    ) {
                                        applyPreset(80.0)
                                    }
                                    
                                    PresetChip(
                                        title: settingsManager.tr("preset_top_up_90"),
                                        isSelected: abs(settingsManager.targetSOC - 90.0) < 0.5
                                    ) {
                                        applyPreset(90.0)
                                    }
                                    
                                    PresetChip(
                                        title: settingsManager.tr("preset_road_trip_100"),
                                        isSelected: abs(settingsManager.targetSOC - 100.0) < 0.5
                                    ) {
                                        applyPreset(100.0)
                                    }
                                }
                                .padding(.top, 4)
                            }
                        }
                        .padding(14)
                        .background(Color(.systemBackground))
                        .cornerRadius(12)
                        .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                        .padding(.horizontal, 16)
                        
                        // Results Hero Card
                        VStack(alignment: .leading, spacing: 12) {
                            Text(settingsManager.tr("charge_required"))
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundColor(.secondary)
                            
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(settingsManager.format("%.2f kWh", requiredEnergy))
                                        .font(.system(size: 28, weight: .bold, design: .rounded))
                                        .foregroundColor(.blue)
                                    
                                    Text(String(
                                        format: "%d%% ➔ %d%% (%@)",
                                        Int(settingsManager.currentSOC.rounded()),
                                        Int(settingsManager.targetSOC.rounded()),
                                        String(format: settingsManager.tr("incl_losses_format"), Int(settingsManager.chargeLosses.rounded()))
                                    ))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                Text(settingsManager.format("+%.0f%%", socDifference))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(Color(red: 0.15, green: 0.55, blue: 0.25))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color(red: 0.9, green: 0.96, blue: 0.9))
                                    .cornerRadius(8)
                            }
                            
                            if let address = chargerAddress {
                                Divider()
                                    .padding(.vertical, 2)
                                HStack {
                                    Text(chargerStatusText)
                                        .font(.subheadline)
                                    Spacer()
                                    Button {
                                        limitReloads += 1
                                    } label: {
                                        if chargerLimit == nil || isPushingLimit {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "arrow.clockwise")
                                        }
                                    }
                                    .disabled(chargerLimit == nil || isPushingLimit)
                                    .accessibilityLabel(settingsManager.tr("goe_limit_reload"))
                                }

                                if let wattHours = requestedLimitWh {

                                    Button {
                                        pushLimitToCharger(address: address, wattHours: wattHours)
                                    } label: {
                                        HStack {
                                            if isPushingLimit {
                                                ProgressView()
                                                    .tint(.white)
                                                Text(settingsManager.tr("btn_pushing"))
                                            } else {
                                                Image(systemName: "paperplane.fill")
                                                Text(settingsManager.trFormat("btn_set_limit_format", Double(wattHours) / 1000))
                                            }
                                        }
                                        .fontWeight(.semibold)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(Color.blue)
                                        .foregroundColor(.white)
                                        .cornerRadius(10)
                                    }
                                    .disabled(isPushingLimit || chargerLimit == nil)
                                }

                                if let result = pushResult {
                                    let key = result.confirmed ? "goe_limit_success" : "goe_limit_unconfirmed"
                                    let message = settingsManager.tr(key)
                                    Text(result.error.map { "\(message) (\($0))" } ?? message)
                                        .font(.caption)
                                        .foregroundColor(result.confirmed ? .green : .red)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(.systemBackground))
                        .cornerRadius(12)
                        .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
                        .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(.systemGroupedBackground))
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showingSettings) {
                SettingsView(settingsManager: settingsManager)
            }
            .task(id: chargerLimitTaskID) {
                guard !showingSettings else { return }
                chargerLimit = nil
                pushResult = nil
                guard let address = chargerAddress else { return }
                let limit = await goEChargerAPI.readEnergyLimit(ipAddress: address)
                if !Task.isCancelled, chargerAddress == address, !isPushingLimit {
                    chargerLimit = limit
                }
            }
            .task(id: "\(settingsManager.renaultAccount?.selectedVin ?? "")#\(foregroundCount)") {
                settingsManager.readCarSocAutomatically()
            }
            .onChange(of: scenePhase) { _, phase in
                // Only a real return from the background (it passes through inactive);
                // not while a limit is being sent.
                if phase == .background {
                    wasInBackground = true
                } else if phase == .active && wasInBackground {
                    wasInBackground = false
                    if !isPushingLimit { foregroundCount += 1 }
                }
            }
            .onChange(of: settingsManager.currentSOC) { _, value in
                // Keeps the field in step with values from the car or the constraint logic.
                if Double(currentSOCText) != value { currentSOCText = String(format: "%.0f", value) }
            }
            .onChange(of: settingsManager.targetSOC) { _, value in
                if Double(targetSOCText) != value { targetSOCText = String(format: "%.0f", value) }
            }
            .onAppear {
                currentSOCText = String(format: "%.0f", settingsManager.currentSOC)
                targetSOCText = String(format: "%.0f", settingsManager.targetSOC)
            }
        }
    }
    
    private func applyPreset(_ targetValue: Double) {
        settingsManager.setTargetSOC(targetValue)
        targetSOCText = String(format: "%.0f", targetValue)
        currentSOCText = String(format: "%.0f", settingsManager.currentSOC)
        targetSOCError = nil
    }
    
    private func pushLimitToCharger(address: String, wattHours: Int) {
        guard !isPushingLimit else { return }
        isPushingLimit = true
        pushResult = nil

        Task {
            defer { isPushingLimit = false }
            do {
                let result = try await goEChargerAPI.setEnergyLimit(ipAddress: address, energyWh: wattHours)
                if chargerAddress == address {
                    chargerLimit = result.readback
                    pushResult = result
                }
            } catch {
                // Cancellation stops any remaining attempts.
            }
        }
    }
}

struct PresetChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(isSelected ? Color.blue.opacity(0.12) : Color(.secondarySystemBackground))
                .foregroundColor(isSelected ? .blue : .primary)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 1.5)
                )
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

/// One line under the current charge: what the car reported, with a button to read it again.
struct CarSocStatus: View {
    @ObservedObject var settingsManager: SettingsManager

    private var text: String {
        if settingsManager.renaultBusy { return settingsManager.tr("renault_soc_loading") }
        if let error = settingsManager.renaultError { return settingsManager.renaultErrorText(error) }
        guard let battery = settingsManager.carBattery else { return settingsManager.tr("renault_refresh") }
        if let time = formatCarTimestamp(battery.timestamp, locale: settingsManager.locale) {
            return settingsManager.trFormat("renault_soc_from_car_at", battery.level, time)
        }
        return settingsManager.trFormat("renault_soc_from_car", battery.level)
    }

    var body: some View {
        HStack {
            Text(text)
                .font(.caption)
                .foregroundColor(settingsManager.renaultError != nil && !settingsManager.renaultBusy ? .red : .secondary)
            Spacer()
            VehicleStatusButton(settingsManager: settingsManager)
            Button {
                settingsManager.readCarSoc()
            } label: {
                if settingsManager.renaultBusy {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(settingsManager.renaultBusy)
            .accessibilityLabel(settingsManager.tr("renault_refresh"))
        }
    }
}

/// Formats the car's ISO-8601 timestamp for display; nil if it cannot be parsed.
func formatCarTimestamp(_ timestamp: String?, locale: Locale) -> String? {
    guard let timestamp, !timestamp.isEmpty else { return nil }
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var date = parser.date(from: timestamp)
    if date == nil {
        parser.formatOptions = [.withInternetDateTime]
        date = parser.date(from: timestamp)
    }
    guard let date else { return nil }
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter.string(from: date)
}
