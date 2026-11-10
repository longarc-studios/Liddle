import Foundation

public struct PowerModeProfile: Codable, Equatable, Sendable {
    public let lowPower: Bool
    public let highPower: Bool?

    public init(lowPower: Bool, highPower: Bool? = nil) throws {
        guard !(lowPower && highPower == true) else {
            throw SessionError("The energy mode settings are inconsistent.")
        }
        self.lowPower = lowPower
        self.highPower = highPower
    }

    private enum CodingKeys: String, CodingKey { case lowPower, highPower }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            lowPower: values.decode(Bool.self, forKey: .lowPower),
            highPower: values.decodeIfPresent(Bool.self, forKey: .highPower))
    }
}

public struct PowerModeSnapshot: Codable, Equatable, Sendable {
    public let battery: PowerModeProfile
    public let charger: PowerModeProfile

    public init(battery: PowerModeProfile, charger: PowerModeProfile) {
        self.battery = battery
        self.charger = charger
    }

    public var arguments: [String] {
        [
            battery.lowPower ? "1" : "0", battery.highPower.map { $0 ? "1" : "0" } ?? "-",
            charger.lowPower ? "1" : "0", charger.highPower.map { $0 ? "1" : "0" } ?? "-",
        ]
    }

    public var canonical: String { arguments.joined(separator: " ") }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 512 else { throw SessionError("Saved power settings are unreadable.") }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    public static func read() throws -> Self {
        let (status, output) = try ProcessIO.run(
            "/usr/bin/env",
            ["-i", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL=C", "/usr/bin/pmset", "-g", "custom"])
        guard status == 0 else { throw SessionError("Could not read the Mac's energy modes.") }
        return try parse(output)
    }

    public static func parse(_ output: String) throws -> Self {
        guard output.utf8.count <= 65_536 else {
            throw SessionError("The energy mode response is too large.")
        }
        var section: String?
        var sections = Set<String>()
        var values: [String: [String: Bool]] = [:]
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if line.hasSuffix(":") {
                section = ["Battery Power:", "AC Power:"].contains(line) ? line : nil
                if let section {
                    guard sections.insert(section).inserted else {
                        throw SessionError("The energy mode response repeats a power source.")
                    }
                }
                continue
            }
            guard let section else { continue }
            let fields = line.split { $0 == " " || $0 == "\t" || $0 == "\r" }
            guard let key = fields.first, ["lowpowermode", "highpowermode"].contains(String(key)) else {
                continue
            }
            guard fields.count == 2, fields[1] == "0" || fields[1] == "1",
                values[section]?[String(key)] == nil
            else { throw SessionError("The energy mode response is not recognized.") }
            values[section, default: [:]][String(key)] = fields[1] == "1"
        }
        func profile(_ name: String) throws -> PowerModeProfile {
            guard let source = values[name], let low = source["lowpowermode"] else {
                throw SessionError("This Mac's Low Power Mode settings are unavailable.")
            }
            return try PowerModeProfile(lowPower: low, highPower: source["highpowermode"])
        }
        return try Self(battery: profile("Battery Power:"), charger: profile("AC Power:"))
    }
}
