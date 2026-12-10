import SwiftUI

/// Optional My Renault sign-in, used to read the current charge level from the car.
struct RenaultSettingsSection: View {
    @ObservedObject var settingsManager: SettingsManager
    @State private var email = ""
    @State private var password = ""
    @State private var country = RenaultSettingsSection.defaultCountry

    private static var defaultCountry: String {
        let region = Locale.current.region?.identifier ?? ""
        return RenaultAPI.supportedCountries.contains(region) ? region : "DE"
    }

    private var canSubmit: Bool {
        !settingsManager.renaultBusy && !email.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private func countryName(_ code: String) -> String {
        settingsManager.locale.localizedString(forRegionCode: code) ?? code
    }

    var body: some View {
        Section(
            header: Text(settingsManager.tr("renault_account")),
            footer: Text(settingsManager.renaultAccount == nil ? settingsManager.tr("renault_privacy_note") : "")
        ) {
            if let account = settingsManager.renaultAccount {
                Text(settingsManager.trFormat("renault_signed_in_as", account.email))
                HStack {
                    if account.vehicles.count > 1 {
                        Picker(settingsManager.tr("renault_vehicle"), selection: Binding(
                            get: { account.selectedVin },
                            set: { settingsManager.selectRenaultVehicle($0) }
                        )) {
                            ForEach(account.vehicles) { vehicle in
                                Text(vehicle.label).tag(vehicle.vin)
                            }
                        }
                    } else {
                        LabeledContent(
                            settingsManager.tr("renault_vehicle"),
                            value: account.selectedVehicle?.label ?? account.selectedVin
                        )
                    }
                    VehicleStatusButton(settingsManager: settingsManager)
                }
                Button(settingsManager.tr("renault_logout"), role: .destructive) {
                    settingsManager.renaultLogout()
                }
            } else {
                Text(settingsManager.tr("renault_account_desc"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField(settingsManager.tr("renault_email"), text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(settingsManager.tr("renault_password"), text: $password)
                    .textContentType(.password)
                    .onSubmit(submit)
                Picker(settingsManager.tr("renault_country"), selection: $country) {
                    ForEach(RenaultAPI.supportedCountries.sorted { countryName($0) < countryName($1) }, id: \.self) { code in
                        Text(countryName(code)).tag(code)
                    }
                }
                Button(action: submit) {
                    HStack {
                        Text(settingsManager.tr("renault_login"))
                            .fontWeight(.semibold)
                        if settingsManager.renaultBusy {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(!canSubmit)
            }

            if let error = settingsManager.renaultError {
                Text(settingsManager.renaultErrorText(error))
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        settingsManager.renaultLogin(email: email, password: password, country: country)
        password = ""
    }
}
