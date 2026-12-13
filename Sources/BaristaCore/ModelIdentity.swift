/// Presentation only. Filters, prices and transcript lookups always use the original ID.
public struct ModelIdentity: Sendable {
    public let title: String
    public let vendor: String?

    public init(_ identifier: String) {
        let components = identifier.lowercased().split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 1 || (components.count == 2 && ["anthropic", "openai"].contains(components[0])),
              let model = components.last else {
            title = identifier
            vendor = nil
            return
        }
        var parts = model.split(separator: "-").map(String.init)
        guard let family = parts.first, parts.count > 1, family == "claude" || family == "gpt" else {
            title = identifier
            vendor = nil
            return
        }
        vendor = family == "claude" ? "claude" : "openai"
        parts.removeFirst()
        var snapshot = ""
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) {
            snapshot = " · " + parts.removeLast()
        } else if parts.count > 3, parts.suffix(3).map(\.count) == [4, 2, 2],
                  parts.suffix(3).allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            snapshot = " · " + parts.suffix(3).joined(separator: "-")
            parts.removeLast(3)
        }
        if let major = parts.firstIndex(where: { $0.allSatisfy(\.isNumber) }),
           parts.indices.contains(major + 1), parts[major + 1].count <= 2, parts[major + 1].allSatisfy(\.isNumber) {
            let minor = parts.remove(at: major + 1)
            parts[major] += "." + minor
        }
        let words = parts.map { word in
            if word.first?.isNumber == true { return word }
            return word.uppercased() == "API" ? "API" : word.prefix(1).uppercased() + word.dropFirst()
        }
        let brand = family == "gpt" ? (words.first?.first?.isNumber == true ? "GPT-" : "GPT ") : "Claude "
        title = words.isEmpty ? identifier : brand + words.joined(separator: " ") + snapshot
    }
}
