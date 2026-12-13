import Foundation
import Security

/// Each platform stores its pairing keys and last accepted counters in a single device-only item.
/// Never fall back to UserDefaults or a shared widget container for pairing keys.
public enum PhoneVault {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "barista") + ".pairings.v1",
            kSecAttrAccount as String: "computers"
        ]
    }

    public static func load() throws -> [PairedDevice] {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw PhoneError.storage }
        return try CoffeeJSON.decoder().decode([PairedDevice].self, from: data)
    }

    public static func save(_ devices: [PairedDevice]) throws {
        if devices.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw PhoneError.storage }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: try CoffeeJSON.encoder().encode(devices),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let record = query.merging(attributes) { _, new in new }
            guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else { throw PhoneError.storage }
        } else if status != errSecSuccess { throw PhoneError.storage }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum PhoneTransport {
    private static let session: URLSession = {
        let options = URLSessionConfiguration.ephemeral
        options.httpShouldSetCookies = false
        options.urlCredentialStorage = nil
        options.timeoutIntervalForRequest = 10
        return URLSession(configuration: options, delegate: NoRedirect(), delegateQueue: nil)
    }()

    public static func connect(_ url: URL, room: String, computer: Bool) -> URLSessionWebSocketTask {
        let socket = session.webSocketTask(with: url, protocols: ["coffee-v1", computer ? "computer" : "phone", room])
        socket.maximumMessageSize = computer ? 4096 : 65536
        socket.resume()
        return socket
    }

    public static func exchange(_ outgoing: OutgoingRequest, peer: PairedDevice) async throws -> PhoneState {
        let socket = connect(peer.relay, room: peer.id, computer: false)
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            timeout.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
        }
        return try await withTaskCancellationHandler {
            try await socket.send(.data(outgoing.data))
            guard case let .data(data) = try await socket.receive() else { throw PhoneError.invalid }
            return try peer.open(data, for: outgoing)
        } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
    }
}
