import Foundation
import Combine
import CoreFoundation

struct GoEChargerStatus {
    let carState: Int?
    let currentAmpere: Int?
    let allowCharging: Bool?
    let energyLimit: Double?
}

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
    
    func testConnection(ipAddress: String) async -> GoEChargerResult<String> {
        guard !ipAddress.isEmpty else {
            return GoEChargerResult(success: false, data: nil, error: "IP address is empty")
        }
        
        guard let url = URL(string: "http://\(ipAddress)/api/status?filter=car,typ") else {
            return GoEChargerResult(success: false, data: nil, error: "Invalid IP address format")
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                return GoEChargerResult(success: false, data: nil, error: "Invalid response")
            }
            
            guard httpResponse.statusCode == 200 else {
                return GoEChargerResult(success: false, data: nil, error: "HTTP error: \(httpResponse.statusCode)")
            }
            
            // Parse JSON response
            do {
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let deviceType = json["typ"] as? String {
                        return GoEChargerResult(success: true, data: "Connected to \(deviceType)", error: nil)
                    } else {
                        return GoEChargerResult(success: true, data: "Connected successfully", error: nil)
                    }
                } else {
                    return GoEChargerResult(success: false, data: nil, error: "Invalid JSON response")
                }
            } catch {
                return GoEChargerResult(success: false, data: nil, error: "JSON parsing error: \(error.localizedDescription)")
            }
        } catch {
            if (error as NSError).code == NSURLErrorTimedOut {
                return GoEChargerResult(success: false, data: nil, error: "Connection timeout - charger not responding")
            } else if (error as NSError).code == NSURLErrorCannotConnectToHost {
                return GoEChargerResult(success: false, data: nil, error: "Connection refused - check IP address and network")
            } else {
                return GoEChargerResult(success: false, data: nil, error: "Network error: \(error.localizedDescription)")
            }
        }
    }
    
    func getStatus(ipAddress: String) async -> GoEChargerResult<GoEChargerStatus> {
        guard !ipAddress.isEmpty else {
            return GoEChargerResult(success: false, data: nil, error: "IP address is empty")
        }
        
        guard let url = URL(string: "http://\(ipAddress)/api/status?filter=car,amp,alw,dwo,acu") else {
            return GoEChargerResult(success: false, data: nil, error: "Invalid IP address format")
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                return GoEChargerResult(success: false, data: nil, error: "Invalid response")
            }
            
            guard httpResponse.statusCode == 200 else {
                return GoEChargerResult(success: false, data: nil, error: "HTTP error: \(httpResponse.statusCode)")
            }
            
            // Parse JSON response
            do {
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let status = GoEChargerStatus(
                        carState: json["car"] as? Int,
                        currentAmpere: json["acu"] as? Int,
                        allowCharging: json["alw"] as? Bool,
                        energyLimit: json["dwo"] as? Double
                    )
                    return GoEChargerResult(success: true, data: status, error: nil)
                } else {
                    return GoEChargerResult(success: false, data: nil, error: "Invalid JSON response")
                }
            } catch {
                return GoEChargerResult(success: false, data: nil, error: "JSON parsing error: \(error.localizedDescription)")
            }
        } catch {
            if (error as NSError).code == NSURLErrorTimedOut {
                return GoEChargerResult(success: false, data: nil, error: "Connection timeout")
            } else if (error as NSError).code == NSURLErrorCannotConnectToHost {
                return GoEChargerResult(success: false, data: nil, error: "Connection refused")
            } else {
                return GoEChargerResult(success: false, data: nil, error: "Network error: \(error.localizedDescription)")
            }
        }
    }
    
    func setCurrentLimit(ipAddress: String, ampere: Int) async -> GoEChargerResult<String> {
        guard !ipAddress.isEmpty else {
            return GoEChargerResult(success: false, data: nil, error: "IP address is empty")
        }
        
        guard ampere >= 6 && ampere <= 32 else {
            return GoEChargerResult(success: false, data: nil, error: "Current must be between 6 and 32 ampere")
        }
        
        guard let url = URL(string: "http://\(ipAddress)/api/set?amp=\(ampere)") else {
            return GoEChargerResult(success: false, data: nil, error: "Invalid IP address format")
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutInterval
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                return GoEChargerResult(success: false, data: nil, error: "Invalid response")
            }
            
            guard httpResponse.statusCode == 200 else {
                return GoEChargerResult(success: false, data: nil, error: "HTTP error: \(httpResponse.statusCode)")
            }
            
            do {
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let ampResult = json["amp"]
                    var isSuccess = false
                    
                    if let stringResult = ampResult as? String {
                        isSuccess = (stringResult == "true" || Int(stringResult) == ampere)
                    } else if let numResult = ampResult as? NSNumber {
                        isSuccess = (numResult.intValue == 1 || numResult.intValue == ampere)
                    }
                    
                    if isSuccess {
                        return GoEChargerResult(success: true, data: "Current limit set to \(ampere)A", error: nil)
                    } else {
                        return GoEChargerResult(success: false, data: nil, error: "Failed to set current: \(ampResult ?? "unknown")")
                    }
                } else {
                    return GoEChargerResult(success: false, data: nil, error: "Invalid JSON response")
                }
            } catch {
                return GoEChargerResult(success: false, data: nil, error: "JSON parsing error: \(error.localizedDescription)")
            }
        } catch {
            if (error as NSError).code == NSURLErrorTimedOut {
                return GoEChargerResult(success: false, data: nil, error: "Connection timeout")
            } else if (error as NSError).code == NSURLErrorCannotConnectToHost {
                return GoEChargerResult(success: false, data: nil, error: "Connection refused")
            } else {
                return GoEChargerResult(success: false, data: nil, error: "Network error: \(error.localizedDescription)")
            }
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

    func getCarStateDescription(carState: Int?) -> String {
        switch carState {
        case 0: return "Unknown/Error"
        case 1: return "Idle"
        case 2: return "Charging"
        case 3: return "Wait for car"
        case 4: return "Complete"
        case 5: return "Error"
        default: return "Unknown"
        }
    }
}
