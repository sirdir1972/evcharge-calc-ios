import Foundation
import Security

struct RenaultAccount: Codable, Equatable {
    var email: String
    var session: RenaultSession
    var vehicles: [RenaultVehicle]
    var selectedVin: String

    var selectedVehicle: RenaultVehicle? { vehicles.first { $0.vin == selectedVin } }
}

/// Keeps the Renault account, including its login token, in the Keychain for this device only,
/// so it is never part of a backup or iCloud Keychain. The password is never stored.
struct RenaultAccountStore {
    private let service = "EVChargeCalculator.renault"
    private let account = "account"

    func load() -> RenaultAccount? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(RenaultAccount.self, from: data)
    }

    func save(_ renaultAccount: RenaultAccount) {
        guard let data = try? JSONEncoder().encode(renaultAccount) else { return }
        SecItemDelete(baseQuery as CFDictionary)
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
