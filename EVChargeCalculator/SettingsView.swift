import SwiftUI

struct SettingsView: View {
    @ObservedObject var settingsManager: SettingsManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var goEChargerAPI = GoEChargerAPI()
    @State private var isTestingConnection = false
    
    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(settingsManager.tr("battery_configuration"))) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(settingsManager.tr("battery_capacity"))
                            Spacer()
                            DecimalField(value: $settingsManager.batteryCapacity, locale: settingsManager.locale)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                                .font(.body.weight(.medium))
                            Text("kWh")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsManager.batteryCapacity, in: 10...200, step: 0.5)
                            .accentColor(.blue)
                    }
                    .padding(.vertical, 4)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(settingsManager.tr("state_of_health"))
                            Spacer()
                            DecimalField(value: $settingsManager.stateOfHealth, locale: settingsManager.locale)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                                .font(.body.weight(.medium))
                            Text("%")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsManager.stateOfHealth, in: 50...100, step: 0.5)
                            .accentColor(.green)
                    }
                    .padding(.vertical, 4)
                    
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(settingsManager.tr("charge_losses"))
                            Spacer()
                            DecimalField(value: $settingsManager.chargeLosses, locale: settingsManager.locale)
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                                .font(.body.weight(.medium))
                            Text("%")
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $settingsManager.chargeLosses, in: 5...25, step: 0.5)
                            .accentColor(.orange)
                    }
                    .padding(.vertical, 4)
                }
                
                Section(header: Text(settingsManager.tr("calculated_values"))) {
                    HStack {
                        Text(settingsManager.tr("effective_capacity"))
                        Spacer()
                        Text(settingsManager.format("%.1f kWh", settingsManager.effectiveBatteryCapacity))
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text(settingsManager.tr("usable_capacity"))
                        Spacer()
                        Text(settingsManager.format("%.1f kWh", settingsManager.effectiveBatteryCapacity * 0.8))
                            .foregroundColor(.secondary)
                    }
                }
                
                Section(header: Text(settingsManager.tr("goe_integration"))) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(settingsManager.tr("enable_goe"))
                                    .font(.body)
                                Text(settingsManager.tr("enable_goe_desc"))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $settingsManager.goEChargerEnabled)
                                .onChange(of: settingsManager.goEChargerEnabled) { _, enabled in
                                    if !enabled {
                                        settingsManager.goEChargerConnectionStatus = .untested
                                    }
                                }
                        }
                        
                        if settingsManager.goEChargerEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(settingsManager.tr("charger_ip_address"))
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                
                                HStack {
                                    TextField("192.168.1.100", text: $settingsManager.goEChargerIpAddress)
                                        .textFieldStyle(.roundedBorder)
                                        .keyboardType(.numbersAndPunctuation)
                                        .autocapitalization(.none)
                                        .disableAutocorrection(true)
                                    
                                    Button(action: {
                                        testConnection()
                                    }) {
                                        if isTestingConnection {
                                            ProgressView()
                                                .scaleEffect(0.8)
                                        } else {
                                            Text(settingsManager.tr("test"))
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(settingsManager.goEChargerIpAddress.isEmpty || isTestingConnection)
                                }
                                
                                HStack {
                                    Text(settingsManager.tr("connection_status"))
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Text(statusText)
                                        .font(.caption)
                                        .foregroundColor(statusColor)
                                }
                            }
                        }
                    }
                }
                
                RenaultSettingsSection(settingsManager: settingsManager)

                Section(header: Text(settingsManager.tr("language"))) {
                    Picker(settingsManager.tr("language"), selection: $settingsManager.appLanguage) {
                        ForEach(LanguageOption.allCases) { option in
                            Text(option.displayName).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                }
                
                Section {
                    Text(settingsManager.tr("settings_description"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle(settingsManager.tr("ev_settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settingsManager.tr("done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
    
    private var statusText: String {
        switch settingsManager.goEChargerConnectionStatus {
        case .untested: return settingsManager.tr("not_tested")
        case .testing: return settingsManager.tr("testing")
        case .connected: return "✓ " + settingsManager.tr("connected")
        case .refused: return "✗ " + settingsManager.tr("goe_error_refused")
        case .timeout: return "✗ " + settingsManager.tr("goe_error_timeout")
        case .failed: return "✗ " + settingsManager.tr("failed")
        }
    }

    private var statusColor: Color {
        switch settingsManager.goEChargerConnectionStatus {
        case .connected: return .green
        case .refused, .timeout, .failed: return .red
        case .untested, .testing: return .secondary
        }
    }
    
    private func testConnection() {
        guard !settingsManager.goEChargerIpAddress.isEmpty else { return }
        
        isTestingConnection = true
        settingsManager.goEChargerConnectionStatus = .testing
        
        Task {
            let status = await goEChargerAPI.testConnection(ipAddress: settingsManager.goEChargerIpAddress)
            isTestingConnection = false
            settingsManager.goEChargerConnectionStatus = status
        }
    }
}

/// Number field that shows the app language's decimal separator and accepts both "," and ".".
struct DecimalField: View {
    @Binding var value: Double
    let locale: Locale
    @State private var text = ""
    @FocusState private var focused: Bool

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale))
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .keyboardType(.decimalPad)
            .focused($focused)
            .onAppear { text = formatted(value) }
            .onChange(of: text) { _, newText in
                let normalized = newText.replacingOccurrences(of: ",", with: ".")
                    .trimmingCharacters(in: .whitespaces)
                if let number = Double(normalized), number.isFinite, number != value {
                    value = number
                }
            }
            .onChange(of: value) { _, newValue in
                // Slider moves update the text; while typing, keep what the user entered.
                if !focused { text = formatted(newValue) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { text = formatted(value) }
            }
            .onChange(of: locale) { _, _ in text = formatted(value) }
    }
}
