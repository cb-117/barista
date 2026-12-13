import AppKit
import BaristaCore
import CoreImage.CIFilterBuiltins
import SwiftUI

/// One outbound socket per paired phone. No connection until the user displays a code.
@MainActor
final class PhoneLink: ObservableObject {
    static let shared = PhoneLink()
    @Published private(set) var peers: [PairedDevice] = []
    @Published private(set) var invitation: PhoneInvite?
    @Published private(set) var lastSeen: [String: Date] = [:]
    @Published private(set) var issue: String?
    @Published private(set) var connected: Set<String> = []
    private weak var runtime: AppRuntime?
    private var workers: [String: Task<Void, Never>] = [:]
    private var expiry: Task<Void, Never>?
    private var name = ""
    private var loaded = false
    private var privacy: Bool { UserDefaults.standard.bool(forKey: "privacyMode") }
    private struct WakeRoute {
        let token: String
        let expires: Date
        let revision: String
    }
    private var wakeRoutes: [String: WakeRoute] = [:]

    func start(runtime: AppRuntime) {
        self.runtime = runtime
        guard !loaded else { return }
        do {
            peers = try PhoneVault.load()
            loaded = true
            for peer in peers { listen(peer.id, at: peer.relay) }
        } catch { issue = "Unlock your keychain and reopen Barista to load paired phones." }
    }

    func shutdown() {
        expiry?.cancel()
        for work in workers.values { work.cancel() }
        workers.removeAll()
        wakeRoutes.removeAll()
        connected.removeAll()
        invitation = nil
        peers = []
        loaded = false
    }

    func pair(relay: String, name: String) {
        cancel()
        guard loaded, peers.count < 8, !privacy else { return }
        do {
            let code = try PhoneInvite(relay: relay.trimmingCharacters(in: .whitespacesAndNewlines))
            let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            self.name = label.isEmpty ? "My Mac" : label
            issue = nil
            invitation = code
            listen(code.id, at: code.relay)
            expiry = Task {
                try? await Task.sleep(for: .seconds(300))
                if self.invitation?.id == code.id { self.cancel() }
            }
        } catch { issue = "Use your relay’s secure WebSocket address, for example wss://relay.example.org/v1." }
    }

    func cancel() {
        guard let id = invitation?.id else { return }
        workers.removeValue(forKey: id)?.cancel()
        connected.remove(id)
        expiry?.cancel()
        invitation = nil
    }

    func remove(_ id: String) {
        do {
            try store(peers.filter { $0.id != id })
            workers.removeValue(forKey: id)?.cancel()
            connected.remove(id)
            lastSeen.removeValue(forKey: id)
            wakeRoutes.removeValue(forKey: id)
        } catch { issue = "Couldn’t revoke access. Unlock your keychain and retry." }
    }

    func change(_ id: String, _ field: WritableKeyPath<PairedDevice, Bool>, _ value: Bool) {
        guard let index = peers.firstIndex(where: { $0.id == id }) else { return }
        var updated = peers
        updated[index][keyPath: field] = value
        do { try store(updated) }
        catch { issue = "Couldn’t save phone permissions. Unlock your keychain and retry." }
    }

    private func store(_ updated: [PairedDevice]) throws {
        try PhoneVault.save(updated)
        peers = updated
        issue = nil
    }

    private func listen(_ id: String, at url: URL) {
        workers[id] = Task {
            var seconds = 2
            while !Task.isCancelled {
                let socket = PhoneTransport.connect(url, room: id, computer: true)
                let keepalive = Task {
                    while !Task.isCancelled {
                        do {
                            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                                socket.sendPing { error in
                                    if let error { continuation.resume(throwing: error) }
                                    else { continuation.resume() }
                                }
                            }
                            try Task.checkCancellation()
                            self.connected.insert(id)
                            if let route = self.wakeRoutes[id], let runtime = self.runtime,
                               let peer = self.peers.first(where: { $0.id == id }) {
                                let state = PhoneControl(session: runtime.session, peer: peer).state(usage: nil)
                                if route.expires < Date() {
                                    self.wakeRoutes[id] = nil
                                } else if state.revision != route.revision {
                                    self.wakeRoutes[id] = WakeRoute(token: route.token, expires: route.expires, revision: state.revision)
                                    try await socket.send(.string("wake:" + route.token))
                                }
                            }
                            try await Task.sleep(for: .seconds(30))
                        } catch {
                            socket.cancel(with: .goingAway, reason: nil)
                            return
                        }
                    }
                }
                do {
                    try await withTaskCancellationHandler {
                        var previous = Date.distantPast
                        while !Task.isCancelled {
                            let message = try await socket.receive()
                            guard !Task.isCancelled else { break }
                            guard case let .data(data) = message, Date().timeIntervalSince(previous) >= 0.5 else { continue }
                            previous = Date()
                            guard let response = try? answer(data, id: id) else { continue }
                            try await socket.send(.data(response))
                            seconds = 2
                        }
                    } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
                } catch { /* Reconnect below while the pairing is still active. */ }
                keepalive.cancel()
                connected.remove(id)
                socket.cancel(with: .goingAway, reason: nil)
                try? await Task.sleep(for: .seconds(seconds))
                seconds = min(60, seconds * 2)
            }
        }
    }

    private func answer(_ data: Data, id: String) throws -> Data {
        guard let runtime else { throw PhoneError.unavailable }
        var peer: PairedDevice
        if let invitation, invitation.id == id {
            guard !privacy else {
                cancel()
                throw PhoneError.denied
            }
            peer = try invitation.accept(data)
            peer.name = name
        } else {
            guard let stored = peers.first(where: { $0.id == id }) else { throw PhoneError.denied }
            peer = stored
        }
        let request = try peer.receive(data)
        peer.counter = request.counter
        // Commit the replay guard before touching the timer, including across restarts.
        do { try store(peers.filter { $0.id != id } + [peer]) }
        catch { issue = "Can’t update the pairing keychain. Phone commands are paused."; throw error }
        if invitation?.id == id { invitation = nil; expiry?.cancel() }
        lastSeen[id] = Date()
        if privacy { peer.shareUsage = false }
        let controller = PhoneControl(session: runtime.session, peer: peer)
        var rejected = false
        do { try controller.apply(request.command, revision: request.revision) }
        catch { rejected = true }
        var state = controller.state(usage: runtime.usage)
        state.rejected = rejected
        // Only an already-authenticated device can opt in. Routes expire or clear on restart.
        wakeRoutes[id] = request.registeredWakeToken.map { token in
            WakeRoute(token: token, expires: Date().addingTimeInterval(86400), revision: state.revision)
        }
        state.wakeRegistered = wakeRoutes[id] != nil
        return try peer.reply(state, to: request)
    }
}

struct PhoneSettingsView: View {
    @ObservedObject private var link = PhoneLink.shared
    @AppStorage("privacyMode") private var privacy = false
    @State private var address = ""
    @State private var name = "My Mac"
    @State private var removing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Phone").font(.title2.bold())
            Text("Pair with an iPhone through a relay you trust. Your Mac makes an outbound connection. The relay sees timing, network addresses and encrypted traffic. Keep the code private.")
            if let issue = link.issue { Text(issue).foregroundStyle(.orange) }
            if privacy {
                Label("Turn off Privacy Mode to pair a phone.", systemImage: "lock.fill")
            } else if let invite = link.invitation {
                if link.connected.contains(invite.id), let qr = image(invite) {
                    Image(nsImage: qr).interpolation(.none).resizable().frame(width: 240, height: 240)
                        .padding(18).background(.white).privacySensitive().accessibilityLabel("One-time phone pairing code")
                    Text("Scan in Barista on iPhone. Code expires \(invite.expires, style: .relative).")
                } else { Text("Waiting for your relay… Check the address if it stays offline.") }
                Button("Cancel pairing") { link.cancel() }
            } else if link.peers.count < 8 {
                TextField("Relay address", text: $address, prompt: Text("wss://relay.example.org/v1"))
                TextField("Name shown on phone", text: $name)
                Button("Pair a phone") { link.pair(relay: address, name: name) }.disabled(address.isEmpty)
            }
            ForEach(link.peers) { phone in
                Divider()
                HStack {
                    Text("Phone · \(phone.id.prefix(6))").font(.headline)
                    Text(link.connected.contains(phone.id) ? "Relay connected" : "Relay offline").foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove…", role: .destructive) { removing = phone.id }
                }
                if let last = link.lastSeen[phone.id] { Text("Last seen \(last, style: .relative)").font(.caption) }
                Toggle("Allow timer and session controls, including Stop all", isOn: binding(phone, \.control))
                Toggle("Share usage totals and plan limits", isOn: binding(phone, \.shareUsage))
            }
            Text("By default the phone gets status, battery, anonymous tasks and recent completion times. No titles, prompts or paths. Removing a phone stops future access.").font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { link.cancel() }
        .onChange(of: privacy) { enabled in if enabled { link.cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in link.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in link.cancel() }
        .confirmationDialog("Remove this phone?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove phone", role: .destructive) { if let removing { link.remove(removing) } }
        }
    }

    private func binding(_ peer: PairedDevice, _ field: WritableKeyPath<PairedDevice, Bool>) -> Binding<Bool> {
        Binding(get: { peer[keyPath: field] }, set: { link.change(peer.id, field, $0) })
    }

    private func image(_ invite: PhoneInvite) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        guard let code = try? invite.code() else { return nil }
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }
}
