import Foundation

public enum AutoEqFilterType: String, Codable, Equatable, Sendable {
    case pk = "PK"
    case lsc = "LSC"
    case hsc = "HSC"
    case lp = "LP"
    case hp = "HP"

    public static func parse(_ token: String) -> AutoEqFilterType? {
        switch token.uppercased() {
        case "PK", "PEQ": return .pk
        case "LSC", "LS": return .lsc
        case "HSC", "HS": return .hsc
        case "LP", "LPQ": return .lp
        case "HP", "HPQ": return .hp
        default: return nil
        }
    }
}

public enum AutoEqFormFactor: UInt8, Codable, Equatable, Hashable, Sendable {
    case overEar = 0
    case inEar = 1
    case earbud = 2
    case headphone = 3

    public var label: String {
        switch self {
        case .overEar: return "Over-Ear"
        case .inEar: return "In-Ear"
        case .earbud: return "Earbud"
        case .headphone: return "Headphone"
        }
    }

    public static func from(label: String) -> AutoEqFormFactor {
        let lower = label.lowercased()
        if lower.contains("over") { return .overEar }
        if lower.contains("in-ear") || lower.contains("inear") { return .inEar }
        if lower.contains("earbud") { return .earbud }
        return .headphone
    }
}

public struct AutoEqFilter: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var enabled: Bool
    public var type: AutoEqFilterType
    public var frequency: Double
    public var gainDB: Double
    public var q: Double

    public init(
        id: Int,
        enabled: Bool = true,
        type: AutoEqFilterType,
        frequency: Double,
        gainDB: Double,
        q: Double
    ) {
        self.id = id
        self.enabled = enabled
        self.type = type
        self.frequency = max(10.0, min(24000.0, frequency))
        self.gainDB = max(-24.0, min(24.0, gainDB))
        self.q = max(0.1, min(20.0, q))
    }
}

public struct AutoEqIndexEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: String { relativePath }
    public let name: String
    public let source: String
    public let formFactorKind: AutoEqFormFactor
    public let relativePath: String
    public let popularityRank: UInt8

    public var formFactor: String { formFactorKind.label }

    public init(
        name: String,
        source: String,
        formFactor: String,
        relativePath: String,
        popularityRank: Int = 5
    ) {
        self.name = name
        self.source = source
        self.formFactorKind = AutoEqFormFactor.from(label: formFactor)
        self.relativePath = relativePath
        self.popularityRank = UInt8(min(255, max(0, popularityRank)))
    }

    public init(
        name: String,
        source: String,
        formFactorKind: AutoEqFormFactor,
        relativePath: String,
        popularityRank: UInt8 = 5
    ) {
        self.name = name
        self.source = source
        self.formFactorKind = formFactorKind
        self.relativePath = relativePath
        self.popularityRank = popularityRank
    }

    public var parametricEQURL: URL? {
        let leaf = relativePath.split(separator: "/").last.map(String.init) ?? ""
        guard !leaf.isEmpty else { return nil }
        let urlString = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/\(relativePath)/\(leaf)%20ParametricEQ.txt"
        return URL(string: urlString)
    }
}

public struct AutoEqProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String { relativePath }
    public let name: String
    public let source: String
    public let formFactor: String
    public let relativePath: String
    public let preampDB: Double
    public let filters: [AutoEqFilter]

    public init(
        name: String,
        source: String,
        formFactor: String,
        relativePath: String,
        preampDB: Double,
        filters: [AutoEqFilter]
    ) {
        self.name = name
        self.source = source
        self.formFactor = formFactor
        self.relativePath = relativePath
        self.preampDB = preampDB
        self.filters = filters
    }

    public func asIndexEntry() -> AutoEqIndexEntry {
        AutoEqIndexEntry(
            name: name,
            source: source,
            formFactor: formFactor,
            relativePath: relativePath
        )
    }
}

public enum AutoEqParser {
    private static let indexRegex = try! NSRegularExpression(
        pattern: #"^-\s+\[([^\]]+)\]\(\./(.+?)\)\s+by\s+(.+)$"#,
        options: []
    )

    public static func parseIndexMarkdown(_ markdown: String) -> [AutoEqIndexEntry] {
        var entries: [AutoEqIndexEntry] = []
        entries.reserveCapacity(9000)

        for rawLine in markdown.split(whereSeparator: \.isNewline) {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespaces)
            guard trimmedLine.hasPrefix("- [") else { continue }
            let nsLine = trimmedLine as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            guard let match = indexRegex.firstMatch(in: trimmedLine, options: [], range: range),
                  match.numberOfRanges == 4 else {
                continue
            }

            let name = nsLine.substring(with: match.range(at: 1))
            let relPath = nsLine.substring(with: match.range(at: 2))
            let source = nsLine.substring(with: match.range(at: 3))

            let decodedPath = relPath.removingPercentEncoding ?? relPath
            let kind: AutoEqFormFactor
            if decodedPath.contains("over-ear") {
                kind = .overEar
            } else if decodedPath.contains("in-ear") {
                kind = .inEar
            } else if decodedPath.contains("earbud") {
                kind = .earbud
            } else {
                kind = .headphone
            }

            let rank = sourceRank(source: source, relativePath: decodedPath)
            entries.append(
                AutoEqIndexEntry(
                    name: name,
                    source: source,
                    formFactorKind: kind,
                    relativePath: relPath,
                    popularityRank: rank
                )
            )
        }
        return entries
    }

    private static func sourceRank(source: String, relativePath: String) -> UInt8 {
        let lower = source.lowercased()
        let pathLower = relativePath.lowercased()
        if lower.contains("oratory1990") { return 0 }
        if lower.contains("crinacle") && (pathLower.contains("4620") || pathLower.contains("43ag") || pathLower.contains("711")) {
            return 1
        }
        if lower.contains("crinacle") { return 2 }
        if lower.contains("super review") || lower.contains("hypethesonics") { return 3 }
        if lower.contains("rtings") || lower.contains("innerfidelity") { return 4 }
        return 5
    }

    public static func parseParametricEQ(_ text: String, entry: AutoEqIndexEntry) -> AutoEqProfile {
        var preampDB = 0.0
        var filters: [AutoEqFilter] = []
        filters.reserveCapacity(12)
        var nextIndex = 1

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.lowercased().hasPrefix("preamp:") {
                let valuePart = line.dropFirst("preamp:".count)
                    .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: ",", with: ".")
                    .trimmingCharacters(in: .whitespaces)
                if let val = Double(valuePart) {
                    preampDB = val
                }
                continue
            }

            guard line.lowercased().hasPrefix("filter") else { continue }
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let rhs = line[line.index(after: colonIdx)...]
            let tokens = rhs.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 4 else { continue }

            let stateToken = tokens[0].uppercased()
            let isEnabled = (stateToken == "ON")
            guard stateToken == "ON" || stateToken == "OFF" else { continue }

            guard let fType = AutoEqFilterType.parse(tokens[1]) else { continue }

            var fc: Double?
            var gain: Double = 0.0
            var q: Double = 0.7071

            var i = 2
            while i < tokens.count {
                let tok = tokens[i].uppercased()
                if tok == "FC", i + 1 < tokens.count {
                    fc = Double(tokens[i + 1].replacingOccurrences(of: ",", with: "."))
                    i += 2
                } else if tok == "GAIN", i + 1 < tokens.count {
                    gain = Double(tokens[i + 1].replacingOccurrences(of: ",", with: ".")) ?? 0.0
                    i += 2
                } else if tok == "Q", i + 1 < tokens.count {
                    q = Double(tokens[i + 1].replacingOccurrences(of: ",", with: ".")) ?? 0.7071
                    i += 2
                } else {
                    i += 1
                }
            }

            if let fc, isEnabled {
                filters.append(
                    AutoEqFilter(
                        id: nextIndex,
                        enabled: true,
                        type: fType,
                        frequency: fc,
                        gainDB: gain,
                        q: q
                    )
                )
                nextIndex += 1
            }
        }

        return AutoEqProfile(
            name: entry.name,
            source: entry.source,
            formFactor: entry.formFactor,
            relativePath: entry.relativePath,
            preampDB: preampDB,
            filters: filters
        )
    }

    public static func search(_ entries: [AutoEqIndexEntry], query: String, limit: Int = 50) -> [AutoEqIndexEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(entries.sorted {
                if $0.popularityRank != $1.popularityRank { return $0.popularityRank < $1.popularityRank }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }.prefix(limit))
        }

        let lowerQuery = trimmed.lowercased()
        let tokens = lowerQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        var scored: [(entry: AutoEqIndexEntry, score: Int)] = []
        scored.reserveCapacity(min(limit * 2, 128))

        for entry in entries {
            let nameLower = entry.name.lowercased()
            let sourceLower = entry.source.lowercased()
            let formLower = entry.formFactor.lowercased()
            var allMatched = true
            for tok in tokens {
                if !nameLower.contains(tok) && !sourceLower.contains(tok) && !formLower.contains(tok) {
                    allMatched = false
                    break
                }
            }
            guard allMatched else { continue }

            var score = Int(entry.popularityRank) * 10
            if nameLower == lowerQuery {
                score -= 100
            } else if nameLower.hasPrefix(lowerQuery) {
                score -= 40
            } else if nameLower.contains(lowerQuery) {
                score -= 20
            }
            score += max(0, entry.name.count / 12)
            scored.append((entry, score))
        }

        scored.sort {
            if $0.score != $1.score { return $0.score < $1.score }
            return $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
        }
        return Array(scored.prefix(limit).map(\.entry))
    }
}

public final class AutoEqService {
    private static let indexURL = URL(string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/INDEX.md")!

    private let session: URLSession

    public static let starterCatalog: [AutoEqIndexEntry] = [
        AutoEqIndexEntry(name: "Sennheiser HD 650", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Sennheiser%20HD%20650", popularityRank: 0),
        AutoEqIndexEntry(name: "Sennheiser HD 600", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Sennheiser%20HD%20600", popularityRank: 0),
        AutoEqIndexEntry(name: "Sennheiser HD 800 S", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Sennheiser%20HD%20800%20S", popularityRank: 0),
        AutoEqIndexEntry(name: "Sennheiser HD 560S", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Sennheiser%20HD%20560S", popularityRank: 0),
        AutoEqIndexEntry(name: "HIFIMAN Sundara", source: "by crinacle on GRAS 43AG-7", formFactor: "Over-Ear", relativePath: "crinacle/GRAS%2043AG-7%20over-ear/HIFIMAN%20Sundara", popularityRank: 1),
        AutoEqIndexEntry(name: "HIFIMAN Edition XS", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/HIFIMAN%20Edition%20XS", popularityRank: 0),
        AutoEqIndexEntry(name: "HIFIMAN Ananda", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/HIFIMAN%20Ananda", popularityRank: 0),
        AutoEqIndexEntry(name: "Beyerdynamic DT 770 Pro", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Beyerdynamic%20DT%20770%20Pro", popularityRank: 0),
        AutoEqIndexEntry(name: "Beyerdynamic DT 990 Pro", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Beyerdynamic%20DT%20990%20Pro", popularityRank: 0),
        AutoEqIndexEntry(name: "Beyerdynamic DT 1990 Pro", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Beyerdynamic%20DT%201990%20Pro", popularityRank: 0),
        AutoEqIndexEntry(name: "Audio-Technica ATH-M50x", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Audio-Technica%20ATH-M50x", popularityRank: 0),
        AutoEqIndexEntry(name: "AKG K702", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/AKG%20K702", popularityRank: 0),
        AutoEqIndexEntry(name: "AKG K371", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/AKG%20K371", popularityRank: 0),
        AutoEqIndexEntry(name: "Focal Clear", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Focal%20Clear", popularityRank: 0),
        AutoEqIndexEntry(name: "Sony WH-1000XM4", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Sony%20WH-1000XM4", popularityRank: 0),
        AutoEqIndexEntry(name: "Apple AirPods Max", source: "by oratory1990", formFactor: "Over-Ear", relativePath: "oratory1990/over-ear/Apple%20AirPods%20Max", popularityRank: 0),
        AutoEqIndexEntry(name: "Moondrop Blessing 2", source: "by crinacle on 711", formFactor: "In-Ear", relativePath: "crinacle/711%20in-ear/Moondrop%20Blessing%202", popularityRank: 1),
        AutoEqIndexEntry(name: "Moondrop Aria", source: "by oratory1990", formFactor: "In-Ear", relativePath: "oratory1990/in-ear/Moondrop%20Aria", popularityRank: 0),
        AutoEqIndexEntry(name: "Truthear HEXA", source: "by crinacle on 711", formFactor: "In-Ear", relativePath: "crinacle/711%20in-ear/Truthear%20HEXA", popularityRank: 1),
        AutoEqIndexEntry(name: "7Hz Timeless", source: "by crinacle on 711", formFactor: "In-Ear", relativePath: "crinacle/711%20in-ear/7Hz%20Timeless", popularityRank: 1)
    ]

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            // Ephemeral session with zero URLCache prevents stale HTTP responses and eliminates cache RAM overhead
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 25
            self.session = URLSession(configuration: config)
        }
        Self.purgeLegacyDiskCache()
    }

    private static func purgeLegacyDiskCache() {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }
        let legacyDir = appSupport.appendingPathComponent("ZH3Control/AutoEqCache", isDirectory: true)
        if FileManager.default.fileExists(atPath: legacyDir.path) {
            try? FileManager.default.removeItem(at: legacyDir)
        }
    }

    private func liveRequest(for url: URL) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("no-cache, no-store, max-age=0", forHTTPHeaderField: "Cache-Control")
        req.setValue("no-cache", forHTTPHeaderField: "Pragma")
        return req
    }

    /// Always fetches the latest live AutoEQ catalog directly from GitHub (no stale disk/HTTP cache).
    public func syncFullCatalog(force: Bool = true) async throws -> [AutoEqIndexEntry] {
        _ = force
        let (data, response) = try await session.data(for: liveRequest(for: Self.indexURL))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let markdown = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "AutoEqService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unable to download live AutoEQ catalog from GitHub."])
        }

        let parsed = AutoEqParser.parseIndexMarkdown(markdown)
        guard !parsed.isEmpty else {
            throw NSError(domain: "AutoEqService", code: -2, userInfo: [NSLocalizedDescriptionKey: "AutoEQ index returned zero headset profiles."])
        }
        return parsed
    }

    /// Always downloads the latest live `ParametricEQ.txt` for the requested headphone from GitHub.
    public func fetchProfile(for entry: AutoEqIndexEntry) async throws -> AutoEqProfile {
        guard let url = entry.parametricEQURL else {
            throw NSError(domain: "AutoEqService", code: -3, userInfo: [NSLocalizedDescriptionKey: "Invalid AutoEQ profile path."])
        }

        let (data, response) = try await session.data(for: liveRequest(for: url))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "AutoEqService", code: -4, userInfo: [NSLocalizedDescriptionKey: "Failed to download live ParametricEQ.txt for \(entry.name)."])
        }

        return AutoEqParser.parseParametricEQ(text, entry: entry)
    }
}
