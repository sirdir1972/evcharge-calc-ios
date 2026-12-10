import Foundation

/*
 Minimal client for the unofficial My Renault API (Gigya login + Kamereon vehicle data),
 modelled on https://github.com/hacf-fr/renault-api. Renault offers no public API, so this
 may break whenever Renault changes its backend or API keys.
 */

/// Everything needed to call Kamereon again later; the password is never kept.
struct RenaultSession: Codable, Equatable {
    var loginToken: String
    var personId: String
    var accountId: String
    var country: String
}

struct RenaultVehicle: Codable, Equatable, Identifiable {
    let vin: String
    let label: String
    var id: String { vin }
}

struct RenaultBattery: Equatable {
    let level: Int
    let timestamp: String?
    let autonomyKm: Int?
}

/// Raw attributes of each status endpoint; nil where the car or account reported nothing.
struct RenaultVehicleStatus: @unchecked Sendable {
    var battery: [String: Any]?
    var cockpit: [String: Any]?
    var hvac: [String: Any]?
    var chargeMode: [String: Any]?
    var location: [String: Any]?
    var lock: [String: Any]?
    var pressure: [String: Any]?
    var details: [String: Any]?

    var isEmpty: Bool {
        [battery, cockpit, hvac, chargeMode, location, lock, pressure, details].allSatisfy { $0 == nil }
    }
}

struct RenaultLogin {
    let session: RenaultSession
    let vehicles: [RenaultVehicle]
}

struct RenaultError: Error, Equatable {
    enum Kind { case invalidCredentials, sessionExpired, network, noVehicle, api }
    let kind: Kind
    let message: String?

    init(_ kind: Kind, _ message: String? = nil) {
        self.kind = kind
        self.message = message
    }
}

/// Sends one HTTP request and returns status code and body. Replaceable in tests.
protocol RenaultTransport: Sendable {
    func send(method: String, url: URL, headers: [String: String], body: Data?) async throws -> (Int, Data)
}

struct URLSessionTransport: RenaultTransport {
    func send(method: String, url: URL, headers: [String: String], body: Data?) async throws -> (Int, Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

actor RenaultAPI {
    static let gigyaRootEU = URL(string: "https://accounts.eu1.gigya.com")!
    static let kamereonRootEU = URL(string: "https://api-wired-prod-1-euw1.wrd-aws.com")!
    private static let kamereonApiKey = "YjkKtHmGfaceeuExUDKGxrLZGGvtVS0J"
    private static let gigyaKeyEU = "3_VgdkgtIRH3AdHvJm-cjV2ug2EFE0lxt0IJzMC4MFqZjFpn_GYFXVdNZ19L7wZX0N"
    private static let gigyaKeyLU = "3_zt44Wl_wT9mnqn-BHrR19PvXj3wYRPQKLcPbGWawlatFR837KdxSZZStbBTDaqnb"
    /// Gigya JWTs are requested with a 15 minute lifetime; reuse them for a little less.
    private static let jwtReuse: TimeInterval = 13 * 60
    /// Gigya: 403042 invalid login ID or password, 403047 login ID does not exist.
    private static let invalidLoginCodes: Set<Int> = [403042, 403047]

    /// European countries served by the EU backend (Kamereon `country` parameter).
    static let supportedCountries = [
        "AT", "BE", "CH", "CZ", "DE", "DK", "ES", "FI", "FR", "GB", "HR", "HU", "IE",
        "IT", "LU", "NL", "NO", "PL", "PT", "RO", "SE", "SI", "SK"
    ]

    static func gigyaApiKey(country: String) -> String {
        country == "LU" ? gigyaKeyLU : gigyaKeyEU
    }

    private let transport: RenaultTransport
    private let gigyaRoot: URL
    private let kamereonRoot: URL
    private let now: @Sendable () -> Date
    /// Debug builds only: receives Kamereon responses and Gigya error codes, never tokens.
    private let debugLog: (@Sendable (String) -> Void)?

    private var cachedJwt: (loginToken: String, jwt: String, validUntil: Date)?

    init(
        transport: RenaultTransport = URLSessionTransport(),
        gigyaRoot: URL = RenaultAPI.gigyaRootEU,
        kamereonRoot: URL = RenaultAPI.kamereonRootEU,
        now: @escaping @Sendable () -> Date = Date.init,
        debugLog: (@Sendable (String) -> Void)? = nil
    ) {
        self.transport = transport
        self.gigyaRoot = gigyaRoot
        self.kamereonRoot = kamereonRoot
        self.now = now
        self.debugLog = debugLog
    }

    func login(email: String, password: String, country: String) async throws -> RenaultLogin {
        try await wrapped {
            let apiKey = Self.gigyaApiKey(country: country)
            let loginResponse = try await gigya(
                "accounts.login",
                ["ApiKey": apiKey, "loginID": email.trimmingCharacters(in: .whitespaces), "password": password]
            ) { code, message in
                RenaultError(Self.invalidLoginCodes.contains(code) ? .invalidCredentials : .api, message)
            }
            guard let loginToken = (loginResponse["sessionInfo"] as? [String: Any])?["cookieValue"] as? String else {
                throw RenaultError(.api, "Login response without session")
            }

            let accountInfo = try await gigya("accounts.getAccountInfo", ["ApiKey": apiKey, "login_token": loginToken])
            guard let personId = (accountInfo["data"] as? [String: Any])?["personId"] as? String else {
                throw RenaultError(.api, "Account has no personId")
            }

            var session = RenaultSession(loginToken: loginToken, personId: personId, accountId: "", country: country)
            let person = try await kamereon(session, path: "/commerce/v1/persons/\(personId)")
            let accounts = person["accounts"] as? [[String: Any]] ?? []
            let account = accounts.first {
                $0["accountType"] as? String == "MYRENAULT" && $0["accountStatus"] as? String == "ACTIVE"
            } ?? accounts.first { $0["accountType"] as? String == "MYRENAULT" }
            guard let accountId = account?["accountId"] as? String else {
                throw RenaultError(.noVehicle, "No My Renault account")
            }
            session.accountId = accountId

            let vehicles = try await fetchVehicles(session)
            guard !vehicles.isEmpty else { throw RenaultError(.noVehicle) }
            return RenaultLogin(session: session, vehicles: vehicles)
        }
    }

    func vehicles(session: RenaultSession) async throws -> [RenaultVehicle] {
        try await wrapped { try await fetchVehicles(session) }
    }

    func batteryStatus(session: RenaultSession, vin: String) async throws -> RenaultBattery {
        try await wrapped {
            let response = try await kamereon(
                session,
                path: "/commerce/v1/accounts/\(session.accountId)/kamereon/kca/car-adapter/v2/cars/\(vin)/battery-status"
            )
            return try Self.parseBatteryStatus(response)
        }
    }

    /// Reads every status endpoint the car may support. Endpoints that fail are left out;
    /// only an expired session, or nothing at all, is reported as an error.
    func vehicleStatus(session: RenaultSession, vin: String) async throws -> RenaultVehicleStatus {
        try await wrapped {
            let car = "/commerce/v1/accounts/\(session.accountId)/kamereon/kca/car-adapter"
            // The first request also fetches the JWT that the parallel requests then share.
            let battery = try await attributes(session, "\(car)/v2/cars/\(vin)/battery-status")
            async let cockpit = attributes(session, "\(car)/v1/cars/\(vin)/cockpit", "\(car)/v2/cars/\(vin)/cockpit")
            async let hvac = attributes(session, "\(car)/v1/cars/\(vin)/hvac-status")
            async let chargeMode = attributes(session, "\(car)/v1/cars/\(vin)/charge-mode")
            async let location = attributes(session, "\(car)/v1/cars/\(vin)/location")
            async let lock = attributes(session, "\(car)/v1/cars/\(vin)/lock-status")
            async let pressure = attributes(session, "\(car)/v1/cars/\(vin)/pressure")
            async let details = vehicleDetails(session, vin: vin)

            let parts = [battery, try await cockpit, try await hvac, try await chargeMode,
                         try await location, try await lock, try await pressure]
            let status = RenaultVehicleStatus(
                battery: parts[0].value, cockpit: parts[1].value, hvac: parts[2].value,
                chargeMode: parts[3].value, location: parts[4].value, lock: parts[5].value,
                pressure: parts[6].value, details: await details.value
            )
            if status.isEmpty {
                throw parts.compactMap(\.error).first ?? RenaultError(.api, "No data")
            }
            return status
        }
    }

    static func parseBatteryStatus(_ response: [String: Any]) throws -> RenaultBattery {
        guard let attributes = (response["data"] as? [String: Any])?["attributes"] as? [String: Any] else {
            throw RenaultError(.api, "No battery data")
        }
        guard let level = number(attributes["batteryLevel"]), level.isFinite, (0...100).contains(level) else {
            throw RenaultError(.api, "Car did not report a battery level")
        }
        return RenaultBattery(
            level: Int(level.rounded()),
            timestamp: attributes["timestamp"] as? String,
            autonomyKm: number(attributes["batteryAutonomy"]).map { Int($0.rounded()) }
        )
    }

    // MARK: - Private

    private struct Fetched: @unchecked Sendable {
        var value: [String: Any]?
        var error: RenaultError?
    }

    /// The `data.attributes` of the first path that answers; errors other than an expired
    /// session are kept so they can be shown if no endpoint answers at all.
    private func attributes(_ session: RenaultSession, _ paths: String...) async throws -> Fetched {
        var firstError: RenaultError?
        for path in paths {
            do {
                let response = try await kamereon(session, path: path)
                return Fetched(value: (response["data"] as? [String: Any])?["attributes"] as? [String: Any])
            } catch let error as RenaultError {
                if error.kind == .sessionExpired { throw error }
                firstError = firstError ?? error
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code != .cancelled {
                firstError = firstError ?? RenaultError(.network, error.localizedDescription)
            }
        }
        return Fetched(error: firstError)
    }

    /// The `vehicleDetails` of this car from the account's vehicle list, if available.
    private func vehicleDetails(_ session: RenaultSession, vin: String) async -> Fetched {
        guard let response = try? await kamereon(session, path: "/commerce/v1/accounts/\(session.accountId)/vehicles")
        else { return Fetched() }
        let link = (response["vehicleLinks"] as? [[String: Any]] ?? []).first {
            ($0["vin"] as? String ?? ($0["vehicleDetails"] as? [String: Any])?["vin"] as? String) == vin
        }
        return Fetched(value: link?["vehicleDetails"] as? [String: Any])
    }

    private func fetchVehicles(_ session: RenaultSession) async throws -> [RenaultVehicle] {
        let response = try await kamereon(session, path: "/commerce/v1/accounts/\(session.accountId)/vehicles")
        let links = response["vehicleLinks"] as? [[String: Any]] ?? []
        return links.compactMap { link in
            let details = link["vehicleDetails"] as? [String: Any]
            guard let vin = link["vin"] as? String ?? details?["vin"] as? String else { return nil }
            let model = (details?["model"] as? [String: Any])?["label"] as? String
            let plate = details?["registrationNumber"] as? String
            let label = [model, plate].compactMap { $0 }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .joined(separator: " · ")
            return RenaultVehicle(vin: vin, label: label.isEmpty ? vin : label)
        }
    }

    private func jwt(_ session: RenaultSession, forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let cached = cachedJwt, cached.loginToken == session.loginToken, now() < cached.validUntil {
            return cached.jwt
        }
        let response = try await gigya(
            "accounts.getJWT",
            [
                "ApiKey": Self.gigyaApiKey(country: session.country),
                "login_token": session.loginToken,
                "fields": "data.personId,data.gigyaDataCenter",
                "expiration": "900"
            ]
        ) { _, message in
            // Any Gigya error here means the stored login token is no longer accepted.
            RenaultError(.sessionExpired, message)
        }
        guard let token = response["id_token"] as? String else {
            throw RenaultError(.api, "No id_token in getJWT response")
        }
        cachedJwt = (session.loginToken, token, now().addingTimeInterval(Self.jwtReuse))
        return token
    }

    private func gigya(
        _ method: String,
        _ params: [String: String],
        onError: (Int, String?) -> RenaultError = { _, message in RenaultError(.api, message) }
    ) async throws -> [String: Any] {
        let body = params.sorted { $0.key < $1.key }
            .map { "\(Self.formEncode($0.key))=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
        let (code, data) = try await transport.send(
            method: "POST",
            url: gigyaRoot.appendingPathComponent(method),
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: Data(body.utf8)
        )
        guard let response = Self.parseObject(data) else { throw RenaultError(.api, "HTTP \(code)") }
        let errorCode = (response["errorCode"] as? NSNumber)?.intValue ?? 0
        debugLog?("Gigya \(method): HTTP \(code), errorCode \(errorCode)")
        if errorCode != 0 {
            throw onError(errorCode, response["errorDetails"] as? String ?? response["errorMessage"] as? String)
        }
        return response
    }

    private func kamereon(_ session: RenaultSession, path: String) async throws -> [String: Any] {
        var components = URLComponents(url: kamereonRoot.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "country", value: session.country)]
        var retried = false
        while true {
            let (code, data) = try await transport.send(
                method: "GET",
                url: components.url!,
                headers: [
                    "Content-Type": "application/vnd.api+json",
                    "apikey": Self.kamereonApiKey,
                    "x-gigya-id_token": try await jwt(session, forceRefresh: retried)
                ],
                body: nil
            )
            debugLog?("Kamereon \(path): HTTP \(code) \(String(decoding: data, as: UTF8.self))")
            if (code == 401 || code == 403) && !retried {
                retried = true
                continue
            }
            guard (200...299).contains(code) else {
                throw RenaultError(.api, Self.kamereonError(data) ?? "HTTP \(code)")
            }
            guard let object = Self.parseObject(data) else { throw RenaultError(.api, "Invalid response") }
            return object
        }
    }

    private func wrapped<T>(_ block: () async throws -> T) async throws -> T {
        do {
            return try await block()
        } catch let error as RenaultError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw RenaultError(.network, error.localizedDescription)
        } catch {
            throw RenaultError(.api, error.localizedDescription)
        }
    }

    private static func kamereonError(_ data: Data) -> String? {
        guard let first = (parseObject(data)?["errors"] as? [[String: Any]])?.first else { return nil }
        return first["errorMessage"] as? String ?? first["errorCode"] as? String
    }

    private static func parseObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func formEncode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._*")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
