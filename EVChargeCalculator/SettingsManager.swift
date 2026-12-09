import Foundation
import Combine

enum GoEConnectionStatus: String {
    case untested, testing, connected, refused, timeout, failed
}

@MainActor
class SettingsManager: ObservableObject {
    @Published var batteryCapacity: Double {
        didSet {
            UserDefaults.standard.set(batteryCapacity, forKey: "batteryCapacity")
        }
    }
    
    @Published var stateOfHealth: Double {
        didSet {
            UserDefaults.standard.set(stateOfHealth, forKey: "stateOfHealth")
        }
    }
    
    @Published var chargeLosses: Double {
        didSet {
            UserDefaults.standard.set(chargeLosses, forKey: "chargeLosses")
        }
    }
    
    // SOC persistence with validation
    @Published var currentSOC: Double {
        didSet {
            UserDefaults.standard.set(currentSOC, forKey: "currentSOC")
        }
    }
    
    @Published var targetSOC: Double {
        didSet {
            UserDefaults.standard.set(targetSOC, forKey: "targetSOC")
        }
    }
    
    // go-eCharger settings
    @Published var goEChargerEnabled: Bool {
        didSet {
            UserDefaults.standard.set(goEChargerEnabled, forKey: "goEChargerEnabled")
        }
    }
    
    @Published var goEChargerIpAddress: String {
        didSet {
            UserDefaults.standard.set(goEChargerIpAddress, forKey: "goEChargerIpAddress")
        }
    }
    
    @Published var goEChargerConnectionStatus: GoEConnectionStatus {
        didSet {
            UserDefaults.standard.set(goEChargerConnectionStatus.rawValue, forKey: "goEChargerConnectionStatus")
        }
    }
    
    // App language selection
    @Published var appLanguage: String {
        didSet {
            UserDefaults.standard.set(appLanguage, forKey: "appLanguage")
        }
    }
    
    init() {
        // Load saved values or use defaults
        self.batteryCapacity = UserDefaults.standard.object(forKey: "batteryCapacity") as? Double ?? 75.0
        self.stateOfHealth = UserDefaults.standard.object(forKey: "stateOfHealth") as? Double ?? 95.0
        self.chargeLosses = UserDefaults.standard.object(forKey: "chargeLosses") as? Double ?? 10.0
        self.currentSOC = UserDefaults.standard.object(forKey: "currentSOC") as? Double ?? 20.0
        self.targetSOC = UserDefaults.standard.object(forKey: "targetSOC") as? Double ?? 80.0
        self.goEChargerEnabled = UserDefaults.standard.object(forKey: "goEChargerEnabled") as? Bool ?? false
        self.goEChargerIpAddress = UserDefaults.standard.object(forKey: "goEChargerIpAddress") as? String ?? ""
        self.goEChargerConnectionStatus = Self.loadConnectionStatus()
        self.appLanguage = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        self.renaultAccount = renaultStore.load()
    }

    /// Reads the stored status; versions up to 1.2 stored translated text starting with ✓ or ✗.
    private static func loadConnectionStatus() -> GoEConnectionStatus {
        let stored = UserDefaults.standard.string(forKey: "goEChargerConnectionStatus") ?? ""
        if let status = GoEConnectionStatus(rawValue: stored), status != .testing { return status }
        if stored.hasPrefix("✓") { return .connected }
        if stored.hasPrefix("✗") { return .failed }
        return .untested
    }
    
    func tr(_ key: String) -> String {
        return L10n.tr(key, lang: appLanguage)
    }

    /// Locale for numbers and dates: the chosen app language, otherwise the system settings.
    var locale: Locale {
        appLanguage.isEmpty ? .current : Locale(identifier: appLanguage)
    }

    /// Formats with the app's locale, so the decimal separator matches the app language.
    func format(_ format: String, _ arguments: CVarArg...) -> String {
        String(format: format, locale: locale, arguments: arguments)
    }

    /// Translated format string filled in with the app's locale.
    func trFormat(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: tr(key), locale: locale, arguments: arguments)
    }

    // MARK: - Renault account (optional)

    private let renaultStore = RenaultAccountStore()
    private let renaultAPI: RenaultAPI = {
        #if DEBUG
        return RenaultAPI(debugLog: { print("RenaultAPI:", $0) })
        #else
        return RenaultAPI()
        #endif
    }()

    @Published private(set) var renaultAccount: RenaultAccount?
    @Published private(set) var renaultBusy = false
    /// Last error from signing in or reading the car, shown until the next attempt.
    @Published private(set) var renaultError: RenaultError?
    /// Last battery status read from the car in this app session.
    @Published private(set) var carBattery: RenaultBattery?
    private var carSocReadOnStart = false

    func renaultLogin(email: String, password: String, country: String) {
        guard !renaultBusy else { return }
        renaultBusy = true
        renaultError = nil
        Task {
            defer { renaultBusy = false }
            do {
                let login = try await renaultAPI.login(email: email, password: password, country: country)
                let account = RenaultAccount(
                    email: email.trimmingCharacters(in: .whitespaces),
                    session: login.session,
                    vehicles: login.vehicles,
                    selectedVin: login.vehicles[0].vin
                )
                renaultStore.save(account)
                renaultAccount = account
                carBattery = nil
                carSocReadOnStart = false
            } catch let error as RenaultError {
                renaultError = error
            } catch {}
        }
    }

    func renaultLogout() {
        renaultStore.clear()
        renaultAccount = nil
        renaultError = nil
        carBattery = nil
    }

    func selectRenaultVehicle(_ vin: String) {
        guard var account = renaultAccount, account.selectedVin != vin else { return }
        account.selectedVin = vin
        renaultStore.save(account)
        renaultAccount = account
        carBattery = nil
        carSocReadOnStart = false
    }

    /// Reads the charge level once per app start; later reads happen on request.
    func readCarSocOnStart() {
        guard !carSocReadOnStart, renaultAccount != nil else { return }
        carSocReadOnStart = true
        readCarSoc()
    }

    func readCarSoc() {
        guard let account = renaultAccount, !renaultBusy else { return }
        renaultBusy = true
        renaultError = nil
        Task {
            defer { renaultBusy = false }
            do {
                let battery = try await renaultAPI.batteryStatus(session: account.session, vin: account.selectedVin)
                guard renaultAccount == account else { return }
                carBattery = battery
                setCurrentSOC(Double(battery.level))
            } catch let error as RenaultError {
                renaultError = error
            } catch {}
        }
    }

    func renaultErrorText(_ error: RenaultError) -> String {
        switch error.kind {
        case .invalidCredentials: return tr("renault_error_credentials")
        case .sessionExpired: return tr("renault_error_session")
        case .network: return tr("renault_error_network")
        case .noVehicle: return tr("renault_error_no_vehicle")
        case .api: return trFormat("renault_error_api", error.message ?? "?")
        }
    }
    
    // Calculate effective battery capacity considering SOH
    var effectiveBatteryCapacity: Double {
        return batteryCapacity * (stateOfHealth / 100.0)
    }
    
    // Calculate required energy including losses
    func calculateRequiredEnergy(from currentSOC: Double, to targetSOC: Double) -> Double {
        let socDifference = targetSOC - currentSOC
        let baseEnergyNeeded = effectiveBatteryCapacity * (socDifference / 100.0)
        let energyWithLosses = baseEnergyNeeded * (1.0 + chargeLosses / 100.0)
        return max(0, energyWithLosses)
    }
    
    // MARK: - Smart SOC Validation Methods
    
    /// Set current SOC with automatic constraint enforcement
    func setCurrentSOC(_ value: Double) {
        let clampedValue = min(max(value, 0), 100)
        
        // If current SOC would exceed target SOC, adjust target SOC upward
        if clampedValue > targetSOC {
            targetSOC = clampedValue
        }
        
        currentSOC = clampedValue
    }
    
    /// Set target SOC with automatic constraint enforcement
    func setTargetSOC(_ value: Double) {
        let clampedValue = min(max(value, 0), 100)
        
        // If target SOC would be less than current SOC, adjust current SOC downward
        if clampedValue < currentSOC {
            currentSOC = clampedValue
        }
        
        targetSOC = clampedValue
    }
    
    /// Validate input string and return parsed value or nil
    func validateSOCInput(_ input: String) -> (value: Double?, error: String?) {
        guard !input.isEmpty else {
            return (nil, tr("error_required"))
        }
        
        guard let value = Double(input) else {
            return (nil, tr("error_invalid_number"))
        }
        
        if value < 0 {
            return (nil, tr("error_cannot_be_negative"))
        }
        
        if value > 100 {
            return (nil, tr("error_cannot_exceed_100"))
        }
        
        return (value, nil)
    }
}
