@testable import BaristaCore
import Foundation

@MainActor private final class CompanionTestPower: PowerAsserting {
    func activate(keepDisplayAwake: Bool) throws {}
    func deactivate() {}
}

@MainActor
func companionChecks() throws {
    func rejects(_ body: () throws -> Void) {
        do { try body(); preconditionFailure("Expected rejection") } catch {}
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    // Cross-platform vector generated from byte ranges by node relay/vector.mjs.
    let fixture = """
    {
      "id": "ca2a4fe727faaecf16ecd130a86e0885c5540c05375340445071c0657555fd42",
      "phoneKey": "NYBy1jZYgNGu6jKa35EhODhR7SGijjt16WXQ0s0WYlQ=",
      "root": "twswf6+spIDelOfHYENp/K2ArAmzsOvB1V/o31q398k=",
      "counter": 0,
      "shareUsage": false,
      "control": false,
      "name": "Fixture",
      "relay": "wss://relay.example.org/v1"
    }
    """
    let fixturePeer = try CoffeeJSON.decoder().decode(PairedDevice.self, from: Data(fixture.utf8))
    let frame = Data(base64Encoded: "NYBy1jZYgNGu6jKa35EhODhR7SGijjt16WXQ0s0WYlRgYWJjZGVmZ2hpamtjexNl9IG0ZgQ1bzcssEgU/S556SZV6fY/59Af8iDALajseHs09H1tvWRxnr3pzaQ3OZknNWiHe8eesh6koTW90mH2KaT9ZOps8S/XCjmPYEKwcfHBzeJG2pQfx1FwChfNLOjVCVS6BKQPxxcLaH7TBTWVNJLWyEci3Jf3c3PYVmh7whUsYfopMXSy3QaOKzk7yg==")!
    let decoded = try fixturePeer.receive(frame, now: now)
    precondition(decoded.counter == 1 && decoded.command == .status)

    let invite = try PhoneInvite(relay: "wss://relay.example.org/v1", now: now)
    let code = try invite.code()
    rejects { _ = try PhoneInvite(relay: "ws://untrusted.example.org/v1", now: now) }
    rejects { _ = try PhoneInvite(relay: "wss://login@untrusted.example.org/v1", now: now) }
    rejects { _ = try PairedDevice.scan(code, now: now.addingTimeInterval(300)) }
    let phone = try PairedDevice.scan(code, now: now)
    let initial = try phone.request(.status, now: now)
    let computer = try invite.accept(initial.data, now: now)
    precondition(phone.id == computer.id)
    var corrupt = initial.data
    corrupt[corrupt.endIndex - 1] ^= 1
    rejects { _ = try invite.accept(corrupt, now: now) }
    rejects { _ = try invite.accept(initial.data, now: now.addingTimeInterval(301)) }
    rejects { _ = try computer.receive(initial.data, now: now.addingTimeInterval(31)) }
    let request = try computer.receive(initial.data, now: now)
    var stored = computer
    stored.counter = request.counter
    let persisted = try CoffeeJSON.decoder().decode(PairedDevice.self, from: CoffeeJSON.encoder().encode(stored))
    rejects { _ = try persisted.receive(initial.data, now: now) }

    // A paired phone can verify that its wake route was cleared, without echoing its token.
    var sender = phone
    sender.counter = initial.request.counter
    let register = try sender.request(.status, now: now, wakeToken: String(repeating: "ef", count: 32))
    let enabled = try stored.receive(register.data, now: now)
    precondition(enabled.registeredWakeToken != nil)
    sender.counter = enabled.counter
    stored.counter = enabled.counter
    let optOut = try sender.request(.status, now: now, wakeToken: "")
    let cleared = try stored.receive(optOut.data, now: now)
    precondition(cleared.registeredWakeToken == nil)
    let awake = AwakeSession(power: CompanionTestPower(), schedulesTimer: false, now: { now }, batteryProvider: { nil })
    let work = try awake.acquire(title: "/private/test/example", source: .agent, duration: 300)
    var totals = UsageTotals()
    totals.inputTokens = 900
    totals.estimatedCost = nil
    let period = PeriodUsage(period: .week, start: nil, agents: [.init(agent: .claude, totals: totals, models: [])],
                             activeSeconds: 100, projects: [])
    let snapshot = WidgetSnapshot.make(sessions: awake.sessions, limits: [], now: now, periods: [period])
    let row = snapshot.current(at: now).summaries?.first { $0.agent == "claude" && $0.period == "week" }
    precondition(row?.tokens == 900 && row?.cost == nil)
    let hidden = WidgetSnapshot.make(sessions: awake.sessions, limits: [], today: period, now: now,
                                     privacy: true, periods: [period])
    precondition(hidden.today == nil && hidden.summaries == nil && hidden.tasks[0].title == "Private task")
    precondition(snapshot.current(at: now.addingTimeInterval(8 * 86400)).summaries?.isEmpty == true)
    let remote = PhoneControl(session: awake, peer: computer)
    let state = remote.state(usage: nil, now: now)
    var acknowledgement = state
    acknowledgement.wakeRegistered = cleared.registeredWakeToken != nil
    let confirmation = try sender.open(stored.reply(acknowledgement, to: cleared), for: optOut)
    precondition(confirmation.wakeRegistered == false && state.wakeRegistered == nil)
    rejects { _ = try sender.open(stored.reply(acknowledgement, to: enabled), for: optOut) }
    let payload = try CoffeeJSON.encoder().encode(state)
    precondition(!String(decoding: payload, as: UTF8.self).contains(work.title))
    precondition(state.snapshot.tasks.first?.id != work.id)
    let reply = try computer.reply(state, to: request)
    let opened = try phone.open(reply, for: initial)
    precondition(opened.snapshot.awake && !opened.control)
    rejects { _ = try phone.open(reply, for: phone.request(.status, now: now)) }
    rejects { try remote.apply(.start(minutes: 60), revision: state.revision) }
    stored.control = true
    let controller = PhoneControl(session: awake, peer: stored)
    try controller.apply(.start(minutes: 60), revision: state.revision)
    precondition(awake.manualSession != nil && awake.sessions.count == 2)
    rejects { try controller.apply(.stopTimer, revision: state.revision) }
    try controller.apply(.stopTimer, revision: controller.state(usage: nil, now: now).revision)
    precondition(awake.manualSession == nil && awake.sessions.first?.id == work.id)
    rejects { try controller.apply(.stopTask(id: work.id), revision: state.revision) }
    let active = controller.state(usage: nil, now: now)
    try controller.apply(.stopTask(id: active.snapshot.tasks[0].id), revision: active.revision)
    precondition(!awake.isActive)
    print("Passed encrypted companion pairing, expiry, replay, privacy, and session ownership checks.")
}
