@testable import BaristaCore
import Foundation

func workspaceChecks() throws {
    for (identifier, label, vendor) in [
        ("claude-opus-5-5", "Claude Opus 5.5", "claude"),
        ("claude-3-5-sonnet-20241022", "Claude 3.5 Sonnet · 20241022", "claude"),
        ("anthropic/claude-haiku-4-5", "Claude Haiku 4.5", "claude"),
        ("gpt-5.4-mini", "GPT-5.4 Mini", "openai"),
        ("gpt-4o", "GPT-4o", "openai"),
        ("openai/gpt-5-3-codex", "GPT-5.3 Codex", "openai"),
        ("my-custom-gpt", "my-custom-gpt", nil)
    ] {
        let model = ModelIdentity(identifier)
        precondition(model.title == label && model.vendor == vendor)
    }
    precondition(!AccountProfile.codex.shouldInspect(hovered: false, selected: false, privateMode: false))
    precondition(!AccountProfile.codex.shouldInspect(hovered: true, selected: true, privateMode: true))
    precondition(AccountProfile.claude.shouldInspect(hovered: false, selected: true, privateMode: false))
    precondition(AccountProfile.chatGPT.shouldInspect(hovered: true, selected: false, privateMode: false))
    precondition(!AccountProfile.chatGPTApp.shouldInspect(hovered: true, selected: true, privateMode: false))
    let sample = "reader@example.invalid"
    precondition(ProfileStatus.claude(["loggedIn": true, "email": sample]) == .signedIn(sample))
    precondition(ProfileStatus.claude(["loggedIn": false, "email": sample]) == .signedOut)
    precondition(ProfileStatus.claude(["email": sample]) == .unavailable)
    precondition(ProfileStatus.codex(["account": ["type": "chatgpt", "email": sample]]) == .signedIn(sample))
    precondition(ProfileStatus.codex(["account": NSNull()]) == .signedOut)
    precondition(ProfileStatus.codex(["account": ["type": "apiKey", "email": sample]]) == .noIdentity)
    precondition(ProfileStatus.codex(["account": ["type": "chatgpt", "email": "invalid"]]) == .noIdentity)
    let key = AccountProfile.chatGPT.nicknameKey(for: .signedIn(sample))
    precondition(!key.contains(sample) && key != AccountProfile.codex.nicknameKey(for: .signedIn(sample)))
    precondition(key != AccountProfile.chatGPT.nicknameKey(for: .signedIn("another@example.invalid")))
    precondition(AccountProfile.nickname("  Sample\n Name  ") == "Sample Name")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let midnight = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
    let next = midnight.addingTimeInterval(23 * 3600)
    let now = next.addingTimeInterval(3600)
    var data = UsageIndex()
    let first = "/private/work/=secret<repo>"
    let second = "/private/home/other"
    data.events = [
        .init(agent: .claude, project: first, model: "alpha", session: "a", date: midnight,
              tokens: 120, reads: 40, input: 60, cost: 0.1),
        .init(agent: .codex, project: second, model: "beta", session: "a", date: midnight,
              tokens: 75, reads: 0, input: 75, cost: nil),
        .init(agent: .codex, project: "/excluded/future", model: "gamma", session: "b", date: next,
              tokens: 800, reads: 0, input: 800, cost: 1.25)
    ]
    for path in [first, second] {
        data.runs.append(.init(agent: path == first ? .claude : .codex, project: path,
                               start: Int(midnight.timeIntervalSince1970) - 600,
                               end: Int(next.timeIntervalSince1970) + 120))
    }
    var query = UsageQuery(range: .yesterday)
    let yesterday = data.select(query, now: now, calendar: calendar)
    precondition(yesterday.total.seconds == 82_800, "Overlaps count once, clipped at DST midnights")
    precondition(yesterday.total.tokens == 195 && yesterday.total.sessions == 2)
    precondition(yesterday.total.unpriced == 75 && yesterday.total.cost == 0.1)
    precondition(yesterday.days.count == 1 && yesterday.hours.count == 23)
    let export = UsageExport(yesterday, names: false)
    for output in [export.html, export.csv] {
        for leak in ["/private", "secret", "other", "future", "gamma", "1.25", "800,"] {
            precondition(!output.contains(leak), "Export leaked \(leak)")
        }
    }
    let named = UsageExport(yesterday, names: true)
    precondition(!named.html.contains("/private") && named.html.contains("secret&lt;repo&gt;"))
    precondition(named.csv.contains("'=secret") && !named.csv.contains("/private"))
    query.project = first
    query.agent = .codex
    precondition(data.select(query, now: now, calendar: calendar).projects.isEmpty)
    query.agent = .claude
    query.model = "alpha"
    let model = data.select(query, now: now, calendar: calendar)
    precondition(model.total.tokens == 120 && model.total.seconds == 0 && model.total.cacheShare == 0.4)
    query = UsageQuery(range: .custom)
    query.from = midnight
    query.through = midnight
    precondition(data.select(query, now: next, calendar: calendar).total.tokens == 195,
                 "A report ending exactly at midnight must not contain the next day's first event")
    precondition(query.previous(now: now, calendar: calendar)?.through == midnight.addingTimeInterval(-86400))
    query.from = next
    query.through = next
    precondition(data.select(query, now: now, calendar: calendar).total.tokens == 800)
    print("Passed workspace checks for overlapping days, filters, pricing and export privacy.")
}
