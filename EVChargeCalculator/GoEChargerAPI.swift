import Foundation
import Combine
import CoreFoundation

struct GoEChargerResult<T> {
    let success: Bool
    let data: T?
    let error: String?
}

struct GoEChargerLimitUpdate {
    let confirmed: Bool
    let readback: GoEChargerResult<Double>
    let error: String?
}

class GoEChargerAPI: ObservableObject {
    private let timeoutInterval: TimeInterval = 5.0
    
    func testConnection(ipAddress: String) async -> GoEConnectionStatus {
        guard !ipAddress.isEmpty, let url = URL(string: "http://\(ipAddress)/api/status?filter=car,typ") else {
            return .failed
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutInterval)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                return .failed
            }
            return .connected
        } catch let error as URLError {
            switch error.code {
            case .timedOut: return .timeout
            case .cannotConnectToHost: return .refused
            default: return .failed
            }
        } catch {
            return .failed
        }
    }

    func readEnergyLimit(ipAddress: String) async -> GoEChargerResult<Double> {
        let response = await requestLimit(ipAddress: ipAddress, endpoint: "status?filter=dwo")
        guard let json = response.data else {
            return GoEChargerResult(success: false, data: nil, error: response.error)
        }
        let value = json["dwo"]
        if value is NSNull {
            return GoEChargerResult(success: true, data: nil, error: nil)
        }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0 else {
            return GoEChargerResult(success: false, data: nil, error: "Invalid or missing dwo in charger status")
        }
        return GoEChargerResult(success: true, data: number.doubleValue, error: nil)
    }

    func setEnergyLimit(ipAddress: String, energyWh: Int) async throws -> GoEChargerLimitUpdate {
        var update = try await writeAndReadLimit(ipAddress: ipAddress, energyWh: energyWh)
        for _ in 0..<2 {
            if update.confirmed { break }
            try await Task.sleep(for: .milliseconds(500))
            update = try await writeAndReadLimit(ipAddress: ipAddress, energyWh: energyWh)
        }
        return update
    }

    private func writeAndReadLimit(ipAddress: String, energyWh: Int) async throws -> GoEChargerLimitUpdate {
        try Task.checkCancellation()
        let write = await requestLimit(ipAddress: ipAddress, endpoint: "set?dwo=\(energyWh)")
        try Task.checkCancellation()
        // The charger may have applied the value even if its reply was lost.
        let readback = await readEnergyLimit(ipAddress: ipAddress)
        try Task.checkCancellation()
        if readback.success && readback.data == Double(energyWh) {
            return GoEChargerLimitUpdate(confirmed: true, readback: readback, error: nil)
        }
        let error = write.error ?? (write.data?["dwo"] as? String) ?? readback.error
        return GoEChargerLimitUpdate(confirmed: false, readback: readback, error: error)
    }

    private func requestLimit(ipAddress: String, endpoint: String) async -> GoEChargerResult<[String: Any]> {
        guard let url = URL(string: "http://\(ipAddress)/api/\(endpoint)") else {
            return GoEChargerResult(success: false, data: nil, error: "Invalid IP address format")
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutInterval)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                return GoEChargerResult(success: false, data: nil, error: "Invalid response")
            }
            guard response.statusCode == 200 else {
                return GoEChargerResult(success: false, data: nil, error: "HTTP \(response.statusCode)")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return GoEChargerResult(success: false, data: nil, error: "Invalid JSON response")
            }
            return GoEChargerResult(success: true, data: json, error: nil)
        } catch {
            return GoEChargerResult(success: false, data: nil, error: error.localizedDescription)
        }
    }
}
