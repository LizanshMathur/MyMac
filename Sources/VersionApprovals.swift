import Foundation

struct VersionApprovals: Sendable {
    struct Policy: Decodable, Sendable {
        let population: String
        let maxAgeHours: Int

        var isValid: Bool {
            VersionApprovals.validPopulation(population) && (1...8_760).contains(maxAgeHours)
        }
    }

    enum Reason: String, Sendable {
        case unavailable, malformed, invalidPolicy, noPolicy, wrongPopulation, stale, future
        case missingTarget, unconfiguredTarget, bundleUnverified

        var message: String {
            switch self {
            case .unavailable: return "IT-approved version snapshot unavailable."
            case .malformed: return "The version snapshot is invalid."
            case .invalidPolicy: return "The version snapshot policy is invalid."
            case .noPolicy: return "No approved version or snapshot policy is configured."
            case .wrongPopulation: return "The version snapshot is for a different population."
            case .stale: return "The version snapshot is outdated. Recheck after an updated snapshot is loaded."
            case .future: return "The version snapshot is dated in the future."
            case .missingTarget: return "The snapshot has no approval for this exact path and bundle identifier."
            case .unconfiguredTarget: return "No approved version is configured for this copy."
            case .bundleUnverified: return "The local bundle could not be verified for an approval comparison."
            }
        }
    }

    struct Approval: Sendable {
        let version: String
        let generatedAt: Date
        let expiresAt: Date
    }

    enum Resolution: Sendable {
        case valid(Approval)
        case unavailable(Reason)

        var reason: Reason? {
            if case .unavailable(let reason) = self { return reason }
            return nil
        }
    }

    private struct Snapshot: Decodable, Sendable {
        struct Target: Decodable, Sendable {
            let path: String
            let bundleId: String
            let approvedVersion: String
        }

        let schemaVersion: Int
        let population: String
        let generatedAt: String
        let targets: [Target]
    }

    private enum Input: Sendable {
        case rejected(Reason)
        case decoded(Snapshot, generatedAt: Date, expiresAt: Date)
    }

    private let input: Input

    static func load(_ url: URL?, policy: Policy) -> Self {
        decode(RuntimeFile.snapshot.bundled(url).data, policy: policy)
    }

    static func decode(_ data: Data?, policy: Policy?) -> Self {
        guard let policy, policy.isValid else { return Self(input: .rejected(.invalidPolicy)) }
        guard let data else { return Self(input: .rejected(.unavailable)) }
        guard data.count <= RuntimeFile.snapshot.limit,
              JSONShape(data)?.rootIntegers.contains("schemaVersion") == true,
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.schemaVersion == 1, validPopulation(snapshot.population),
              let generatedAt = timestamp(snapshot.generatedAt),
              (1...50).contains(snapshot.targets.count),
              Set(snapshot.targets.map(\.path)).count == snapshot.targets.count,
              snapshot.targets.allSatisfy({ AppCheck.pathComponents($0.path) != nil
                  && validBundleID($0.bundleId) && validVersion($0.approvedVersion) }) else {
            return Self(input: .rejected(.malformed))
        }
        guard snapshot.population == policy.population else { return Self(input: .rejected(.wrongPopulation)) }
        return Self(input: .decoded(snapshot, generatedAt: generatedAt,
                                    expiresAt: generatedAt.addingTimeInterval(Double(policy.maxAgeHours) * 3600)))
    }

    func unavailableReason(at now: Date) -> Reason? {
        switch input {
        case .rejected(let reason): return reason
        case .decoded(_, let generatedAt, let expiresAt):
            if now < generatedAt { return .future }
            return now > expiresAt ? .stale : nil
        }
    }

    func notice(now: Date = Date()) -> String? {
        unavailableReason(at: now)?.message
    }

    func resolve(for target: AppTarget, now: Date) -> Resolution {
        guard target.isManaged else { return .unavailable(.unconfiguredTarget) }
        if let reason = unavailableReason(at: now) { return .unavailable(reason) }
        guard case .decoded(let snapshot, let generatedAt, let expiresAt) = input,
              let entry = snapshot.targets.first(where: {
                  $0.path.utf8.elementsEqual(target.expectedPath.utf8) && $0.bundleId == target.bundleID
              }) else { return .unavailable(.missingTarget) }
        return .valid(.init(version: entry.approvedVersion, generatedAt: generatedAt, expiresAt: expiresAt))
    }

    static func validBundleID(_ value: String) -> Bool {
        value.utf8.count <= 255
            && value.range(of: #"\A[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+\z"#, options: .regularExpression) != nil
    }

    private static func validPopulation(_ value: String) -> Bool {
        value.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,119}\z"#, options: .regularExpression) != nil
    }

    static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
    }

    private static func validVersion(_ value: String) -> Bool {
        (1...60).contains(value.unicodeScalars.count)
            && !value.unicodeScalars.contains { isControl($0) || $0.properties.isWhitespace }
    }

    static func timestamp(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\z"#,
                          options: .regularExpression) != nil else { return nil }
        let fields = value.split(whereSeparator: { "-T:Z".contains($0) }).compactMap { Int($0) }
        let (year, month, day, hour, minute, second) = (fields[0], fields[1], fields[2], fields[3], fields[4], fields[5])
        guard year > 0, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
        // Foundation formatters use a historical Julian/Gregorian cutover. The contract uses a proleptic Gregorian calendar.
        let leap = (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 1 : 0
        let monthStarts = [0, 31, 59 + leap, 90 + leap, 120 + leap, 151 + leap, 181 + leap,
                           212 + leap, 243 + leap, 273 + leap, 304 + leap, 334 + leap, 365 + leap]
        guard (1...(monthStarts[month] - monthStarts[month - 1])).contains(day) else { return nil }
        let years = year - 1
        let days = 365 * years + years / 4 - years / 100 + years / 400 + monthStarts[month - 1] + day - 719_163
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60 + second))
    }

    // JSONDecoder validates the document but coerces numeric spellings and silently accepts repeated object keys.
    struct JSONShape {
        private static let tokens = try! NSRegularExpression(
            pattern: #"("(?:[^"\\]|\\.)*")([ \t\r\n]*:)?|[{}\[\]]|-?[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|true|false|null"#
        )
        var rootIntegers: Set<String> = []
        var policyHasIntegerAge = false

        init?(_ data: Data) {
            guard !data.starts(with: [0xEF, 0xBB, 0xBF]), let text = String(data: data, encoding: .utf8) else { return nil }
            let source = text as NSString
            var containers: [(name: String?, keys: Set<Data>)] = []
            var field: String?
            let decoder = JSONDecoder()
            for token in Self.tokens.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                let value = source.substring(with: token.range)
                if token.range(at: 2).location != NSNotFound {
                    guard !containers.isEmpty,
                          let key = try? decoder.decode(String.self, from: Data(source.substring(with: token.range(at: 1)).utf8)),
                          containers[containers.count - 1].keys.insert(Data(key.utf8)).inserted else { return nil }
                    field = key
                    continue
                }
                if let field, value.utf8.allSatisfy({ $0 == 45 || (48...57).contains($0) }) {
                    if containers.count == 1 { rootIntegers.insert(field) }
                    if containers.count == 2, containers.last?.name == "approvalSnapshot", field == "maxAgeHours" {
                        policyHasIntegerAge = true
                    }
                }
                switch value {
                case "{", "[": containers.append((field, []))
                case "}", "]": guard containers.popLast() != nil else { return nil }
                default: break
                }
                field = nil
            }
        }
    }
}
