import Foundation

enum ArticleAction: Decodable, Equatable {
    case checkApp(String), checkCopies(String), chooseApp, none

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let legacy = try? value.decode(String.self) {
            switch legacy {
            case "installChrome": self = .checkApp("com.google.Chrome")
            case "checkPhotoshop": self = .checkCopies("com.adobe.Photoshop")
            case "chooseApp": self = .chooseApp
            case "none": self = .none
            default: throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown article action")
            }
            return
        }
        let fields = try value.decode([String: String].self)
        switch fields["type"] {
        case "checkApp", "checkCopies":
            guard fields.count == 2, let id = fields["bundleID"], VersionApprovals.validBundleID(id) else { break }
            self = fields["type"] == "checkApp" ? .checkApp(id) : .checkCopies(id)
            return
        case "chooseApp" where fields.count == 1: self = .chooseApp; return
        case "none" where fields.count == 1: self = .none; return
        default: break
        }
        throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid article action")
    }
}

struct Article: Decodable, Identifiable {
    let id: String
    let kbNumber: String?
    let title: String
    let question: String
    let aliases: [String]
    let answer: String
    let steps: [String]
    let action: ArticleAction
    let installAliases: [String]

    private enum CodingKeys: String, CodingKey {
        case id, kbNumber, title, question, aliases, answer, steps, action, installAliases
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        kbNumber = try fields.decodeIfPresent(String.self, forKey: .kbNumber)
        question = try fields.decode(String.self, forKey: .question)
        title = try fields.decodeIfPresent(String.self, forKey: .title) ?? question
        answer = try fields.decode(String.self, forKey: .answer)
        aliases = try fields.decodeIfPresent([String].self, forKey: .aliases) ?? []
        steps = try fields.decodeIfPresent([String].self, forKey: .steps) ?? []
        action = fields.contains(.action) ? try fields.decode(ArticleAction.self, forKey: .action) : .none
        installAliases = try fields.decodeIfPresent([String].self, forKey: .installAliases) ?? []
    }
}
struct KnowledgeBase: Decodable {
    let schema: Int
    let articles: [Article]
    enum Match {
        case one(Article)
        case choices([Article])
        case clarify(String, Article)
        case unknown
    }

    private static let ignoredWords: Set<String> = [
        "a", "about", "after", "an", "and", "are", "can", "could", "do", "does",
        "for", "from", "have", "help", "how", "i", "in", "is", "it", "me", "my",
        "of", "on", "please", "the", "this", "to", "was", "what", "when", "where",
        "which", "why", "with", "would", "want"
    ]
    static func load(_ url: URL) -> Self? {
        decode(RuntimeFile.knowledgeBase.bundled(url).data)
    }

    static func decode(_ data: Data?) -> Self? {
        guard let data, data.count <= RuntimeFile.knowledgeBase.limit,
              let shape = VersionApprovals.JSONShape(data), shape.rootIntegers.contains("schema"),
              let kb = try? JSONDecoder().decode(Self.self, from: data),
              kb.schema == 1, (1...1_000).contains(kb.articles.count),
              Set(kb.articles.map { referenceKey($0.id) }).count == kb.articles.count,
              kb.articles.allSatisfy({ article in
                  validReference(article.id) && (article.kbNumber.map(validReference) ?? true)
                      && hasText(article.title, limit: 200) && hasText(article.question, limit: 500)
                      && hasText(article.answer, limit: 4_000, multiline: true)
                      && article.steps.count <= 12 && article.steps.allSatisfy { hasText($0, limit: 1_000, multiline: true) }
                      && article.aliases.count <= 30 && article.aliases.allSatisfy { hasText($0, limit: 500) }
                      && article.installAliases.count <= 20 && article.installAliases.allSatisfy { hasText($0, limit: 120) }
              }) else { return nil }
        return kb
    }

    static func bundled(_ base: URL?, addition: URL?) -> Self? {
        guard let base, let primary = load(base) else { return nil }
        return primary.adding(Self.decode(RuntimeFile.knowledgeBase.bundled(addition).data)) ?? primary
    }

    func adding(_ extra: Self?) -> Self? {
        guard let extra, Set(articles.map { Self.referenceKey($0.id) })
            .isDisjoint(with: extra.articles.map { Self.referenceKey($0.id) }) else { return nil }
        return Self(schema: schema, articles: articles + extra.articles)
    }

    static func referenceKey(_ value: String) -> String {
        value.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.uppercased()
    }

    private static func validReference(_ value: String) -> Bool {
        (1...80).contains(value.count) && !referenceKey(value).isEmpty
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_. ".contains($0)) }
    }

    private static func hasText(_ value: String, limit: Int, multiline: Bool = false) -> Bool {
        value.unicodeScalars.count <= limit && value.unicodeScalars.contains { !$0.properties.isWhitespace }
            && !value.unicodeScalars.contains { VersionApprovals.isControl($0) && !(multiline && "\r\n\t".unicodeScalars.contains($0)) }
    }

    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.map(canonicalToken).joined(separator: " ")
    }

    func match(_ question: String) -> Match {
        guard question.unicodeScalars.count <= 500 else { return .unknown }
        let reference = Self.referenceKey(question)
        if !reference.isEmpty {
            if let exact = articles.first(where: { Self.referenceKey($0.id) == reference }) { return .one(exact) }
            let matches = articles.filter { $0.kbNumber.map(Self.referenceKey) == reference }
            if matches.count == 1 { return .one(matches[0]) }
            if !matches.isEmpty { return .choices(matches) }
        }
        let queryTokens = Self.tokens(question)
        guard !queryTokens.isEmpty else { return .unknown }
        let q = queryTokens.joined(separator: " ")

        if let product = Self.negatedInstallSubject(q) {
            let guidance = articles.filter { article in
                article.installAliases.contains { alias in
                    let term = Self.normalize(alias)
                    return !term.isEmpty && (product == term || product.hasPrefix(term + " "))
                }
            }
            if guidance.count == 1 {
                return .clarify("Do you want installation help, or are you trying to keep the app uninstalled?", guidance[0])
            }
            return guidance.isEmpty ? .unknown : .choices(Array(guidance.prefix(3)))
        }

        let exact = articles.filter { article in
            ([article.question] + article.aliases).contains { Self.normalize($0) == q }
        }
        if exact.count == 1 { return .one(exact[0]) }
        if exact.count > 1 { return .choices(Array(exact.prefix(3))) }

        let queryWords = Set(queryTokens.filter { !Self.ignoredWords.contains($0) })
        let ranked = articles.compactMap { article -> (Article, Double)? in
            let score = ([article.question] + article.aliases)
                .map { Self.score(queryWords, Set(Self.tokens($0).filter { !Self.ignoredWords.contains($0) })) }
                .max() ?? 0
            return score >= 0.46 ? (article, score) : nil
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.id < rhs.0.id : lhs.1 > rhs.1
        }
        guard let best = ranked.first else { return .unknown }
        let suggestions = ranked.prefix(3).filter { best.1 - $0.1 < 0.20 }.map(\.0)
        let hasIntent = queryWords.count >= 2
        let margin = ranked.dropFirst().first.map { best.1 - $0.1 } ?? 1
        if hasIntent && best.1 >= 0.84 && margin >= 0.12 {
            return .one(best.0)
        }
        return .choices(suggestions.isEmpty ? [best.0] : suggestions)
    }

    private static func tokens(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    private static func canonicalToken(_ token: String) -> String {
        switch token {
        case "apps": return "app"
        case "instal", "installs", "installed", "installing", "instll": return "install"
        case "downloads", "downloaded", "downloading": return "download"
        case "opens", "opened", "opening", "opne": return "open"
        case "versions": return "version"
        case "photoshops": return "photoshop"
        case "chorme", "chome", "crome", "crhome": return "chrome"
        case "photosop", "photoshoop": return "photoshop"
        default: return token
        }
    }

    private static let negatedInstall = try! NSRegularExpression(
        pattern: #"\b(?:dont|do not|never|without) (?:(?:want|need|plan) to )?(?:install|download|get|add) (?:the )?(.+)$|\b(?:dont|do not) (?:want|need) (.+?) install\b|^(?:i (?:think|want) )?(?:the )?(.+?) (?:should|must) not (?:be )?install\b"#
    )

    private static func negatedInstallSubject(_ phrase: String) -> String? {
        guard let match = negatedInstall.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase)) else { return nil }
        for index in 1..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: phrase) { return String(phrase[range]) }
        }
        return nil
    }

    private static func score(_ query: Set<String>, _ phrase: Set<String>) -> Double {
        guard !query.isEmpty, !phrase.isEmpty else { return 0 }
        let matchedPhrase = phrase.filter { term in query.contains { wordsMatch($0, term) } }
        let matchedQuery = query.filter { term in phrase.contains { wordsMatch($0, term) } }
        let phraseCoverage = Double(matchedPhrase.count) / Double(phrase.count)
        let queryCoverage = Double(matchedQuery.count) / Double(query.count)
        return phraseCoverage * 0.72 + queryCoverage * 0.28
    }

    private static func wordsMatch(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs else { return true }
        let shorter = min(lhs.count, rhs.count)
        guard (4...64).contains(shorter), abs(lhs.count - rhs.count) <= 1 else { return false }
        let distance = editDistance(lhs, rhs)
        return distance <= (shorter >= 8 ? 2 : 1)
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        var previous = Array(0...b.count)
        for (i, left) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, right) in b.enumerated() {
                current[j + 1] = min(
                    current[j] + 1,
                    previous[j + 1] + 1,
                    previous[j] + (left == right ? 0 : 1)
                )
            }
            previous = current
        }
        return previous[b.count]
    }
}

