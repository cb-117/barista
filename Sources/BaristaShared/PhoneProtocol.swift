import CryptoKit
import Foundation

public enum PhoneError: Error {
    case invalid, expired, unavailable, denied, storage
}

/// Remote commands deliberately have no path to the general desktop control protocol.
public enum PhoneCommand: Codable, Equatable, Sendable {
    case status, start(minutes: Int), extend(minutes: Int), stopTimer, stopTask(id: String), stopAll
}

public struct PhoneState: Codable, Sendable {
    public struct Completion: Codable, Sendable {
        public let reason: String
        public let ended: Date
        public init(reason: String, ended: Date) { self.reason = reason; self.ended = ended }
    }

    public struct Usage: Codable, Sendable {
        public let period: String
        public let agent: String
        public let tokens: Int
        public let cost: Double?
        public init(period: String, agent: String, tokens: Int, cost: Double?) {
            self.period = period; self.agent = agent; self.tokens = tokens; self.cost = cost
        }
    }

    public let name: String
    public let platform: String
    public let revision: String
    public let snapshot: WidgetSnapshot
    public let control: Bool
    public let battery: Int?
    public let history: [Completion]
    public let usage: [Usage]
    public var rejected = false
    /// Whether this desktop holds a wake route after this request. Older desktops omit it.
    public var wakeRegistered: Bool?

    public init(name: String, platform: String, revision: String, snapshot: WidgetSnapshot, control: Bool,
                battery: Int?, history: [Completion], usage: [Usage]) {
        self.name = name; self.platform = platform; self.revision = revision; self.snapshot = snapshot
        self.control = control; self.battery = battery; self.history = history; self.usage = usage
    }
}

private struct Invitation: Codable {
    let version: Int
    let relay: URL
    let publicKey: Data
    let secret: Data
    let expires: Date

    var id: String {
        SHA256.hash(data: secret).map { String(format: "%02x", $0) }.joined()
    }

    func validate(_ now: Date) throws {
        guard version == 1, publicKey.count == 32, secret.count == 32,
              relay.scheme == "wss", relay.host?.isEmpty == false, relay.path == "/v1",
              relay.user == nil, relay.password == nil, relay.query == nil, relay.fragment == nil,
              relay.port == nil || relay.port == 443 else { throw PhoneError.invalid }
        guard expires > now, expires.timeIntervalSince(now) <= 300 else { throw PhoneError.expired }
    }

    func pair(local: Curve25519.KeyAgreement.PrivateKey, phoneKey: Data, remote: Data) throws -> PairedDevice {
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
        let secretKey = try local.sharedSecretFromKeyAgreement(with: key)
        let root = secretKey.hkdfDerivedSymmetricKey(using: SHA256.self, salt: secret,
            sharedInfo: Data("Barista/v1/".utf8) + publicKey + phoneKey, outputByteCount: 32)
        return PairedDevice(id: id, relay: relay, phoneKey: phoneKey, root: root.withUnsafeBytes { Data($0) })
    }
}

/// Only the desktop holds the private key. Discard the invite on first authenticated status.
public struct PhoneInvite: Sendable {
    private let invitation: Invitation
    private let key: Curve25519.KeyAgreement.PrivateKey
    public var id: String { invitation.id }
    public var expires: Date { invitation.expires }
    public var relay: URL { invitation.relay }

    public init(relay: String, now: Date = Date()) throws {
        guard let address = URL(string: relay), relay.utf8.count <= 240 else { throw PhoneError.invalid }
        key = .init()
        invitation = Invitation(version: 1, relay: address, publicKey: key.publicKey.rawRepresentation,
                                secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) },
                                expires: now.addingTimeInterval(300))
        try invitation.validate(now)
    }

    public func code() throws -> String {
        String(decoding: try CoffeeJSON.encoder().encode(invitation), as: UTF8.self)
    }

    public func accept(_ data: Data, now: Date = Date()) throws -> PairedDevice {
        try invitation.validate(now)
        let publicKey = Data(data.prefix(32))
        let pair = try invitation.pair(local: key, phoneKey: publicKey, remote: publicKey)
        let request = try pair.receive(data, now: now)
        guard request.command == .status else { throw PhoneError.denied }
        return pair
    }
}

public struct PhoneRequest: Codable, Sendable {
    public let counter: UInt64
    let issued: Date
    let nonce: UUID
    public let revision: String
    public let command: PhoneCommand
    public let wakeToken: String?

    public var registeredWakeToken: String? {
        guard let token = wakeToken, (32...256).contains(token.utf8.count),
              token.utf8.count.isMultiple(of: 2), token.allSatisfy(\.isHexDigit) else { return nil }
        return token
    }
}

public struct OutgoingRequest: Sendable {
    public let data: Data
    public let request: PhoneRequest
}

public struct PairedDevice: Codable, Identifiable, Sendable {
    public let id: String
    public let relay: URL
    fileprivate let phoneKey: Data
    fileprivate let root: Data
    public var control = false
    public var shareUsage = false
    public var counter: UInt64 = 0
    public var name = "My Mac"

    public static func scan(_ code: String, now: Date = Date()) throws -> PairedDevice {
        guard code.utf8.count < 1024 else { throw PhoneError.invalid }
        let invite = try CoffeeJSON.decoder().decode(Invitation.self, from: Data(code.utf8))
        try invite.validate(now)
        let key = Curve25519.KeyAgreement.PrivateKey()
        return try invite.pair(local: key, phoneKey: key.publicKey.rawRepresentation, remote: invite.publicKey)
    }

    private func key(_ purpose: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: root), salt: Data(id.utf8),
                               info: Data(purpose.utf8), outputByteCount: 32)
    }

    public func opaqueID(_ value: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: key("ids"))).base64EncodedString()
    }

    public func request(_ command: PhoneCommand, revision: String = "", now: Date = Date(), wakeToken: String? = nil) throws -> OutgoingRequest {
        guard counter < UInt64.max else { throw PhoneError.invalid }
        let message = PhoneRequest(counter: counter + 1, issued: now, nonce: UUID(), revision: revision, command: command, wakeToken: wakeToken)
        let encrypted = try ChaChaPoly.seal(CoffeeJSON.encoder().encode(message), using: key("request"), authenticating: phoneKey)
        return OutgoingRequest(data: phoneKey + encrypted.combined, request: message)
    }

    public func receive(_ data: Data, now: Date = Date()) throws -> PhoneRequest {
        guard data.count <= 4096, data.prefix(32) == phoneKey else { throw PhoneError.invalid }
        let encrypted = try ChaChaPoly.SealedBox(combined: Data(data.dropFirst(32)))
        let message = try CoffeeJSON.decoder().decode(PhoneRequest.self, from:
            ChaChaPoly.open(encrypted, using: key("request"), authenticating: phoneKey))
        guard message.counter > counter, abs(message.issued.timeIntervalSince(now)) <= 30 else { throw PhoneError.expired }
        return message
    }

    public func reply(_ state: PhoneState, to request: PhoneRequest) throws -> Data {
        try ChaChaPoly.seal(CoffeeJSON.encoder().encode(state), using: key("reply"),
                            authenticating: Data(request.nonce.uuidString.utf8)).combined
    }

    public func open(_ data: Data, for outgoing: OutgoingRequest) throws -> PhoneState {
        guard data.count <= 65536 else { throw PhoneError.invalid }
        let encrypted = try ChaChaPoly.SealedBox(combined: data)
        let bytes = try ChaChaPoly.open(encrypted, using: key("reply"),
                                        authenticating: Data(outgoing.request.nonce.uuidString.utf8))
        return try CoffeeJSON.decoder().decode(PhoneState.self, from: bytes)
    }
}
