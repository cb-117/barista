import BaristaCore
import CoreFoundation
import Foundation

typealias MCPObject = [String: Any]

private struct RPCError: Error {
    let code: Int
    let message: String
    static let invalid = RPCError(code: -32602, message: "Invalid parameters.")
}

struct MCPFailure: Error {
    let code: String
    let message: String
    init(_ code: String, _ message: String) { self.code = code; self.message = message }
}

private struct MCPTool {
    let name: String
    let description: String
    let access: [String]
    let resource: Bool
    let list: String?
    let properties: [String: MCPObject]
    let required: [String]

    init(_ definition: MCPObject, arguments: [String: MCPObject]) {
        name = "barista_" + (definition["name"] as! String)
        description = definition["description"] as! String
        access = definition["access"] as! [String]
        resource = definition["resource"] as? Bool == true
        required = definition["required"] as? [String] ?? []
        list = definition["list"] as? String
        var props = arguments.filter { (definition["args"] as? [String] ?? []).contains($0.key) }
        if list != nil {
            props["limit"] = arguments["limit"]
            props["cursor"] = arguments["cursor"]
            props["fields"] = ["type": "array", "minItems": 1, "uniqueItems": true,
                               "items": ["type": "string", "enum": definition["fields"] as! [String]] as MCPObject]
        }
        properties = props
    }

    var uri: String { "barista://" + name.dropFirst(8) }
    var metadata: MCPObject {
        let read = !access.contains("sessionControl")
        return ["name": name, "description": description,
                "inputSchema": ["type": "object", "additionalProperties": false, "required": required, "properties": properties] as MCPObject,
                "annotations": ["readOnlyHint": read, "destructiveHint": false, "idempotentHint": read || name == "barista_release", "openWorldHint": false]]
    }

    func validate(_ args: MCPObject) throws {
        guard Set(args.keys).isSubset(of: properties.keys), Set(required).isSubset(of: args.keys) else { throw RPCError.invalid }
        for (key, value) in args {
            let schema = properties[key]!
            let invalid = MCPFailure("invalid_argument", "Invalid value for \(key).")
            switch schema["type"] as? String {
            case "string":
                guard let text = value as? String, text.unicodeScalars.count >= schema["minLength"] as? Int ?? 0,
                      text.unicodeScalars.count <= schema["maxLength"] as? Int ?? 128,
                      (schema["enum"] as? [String])?.contains(text) != false else { throw invalid }
                if key == "cursor", !text.utf8.allSatisfy({ (48...57).contains($0) }) { throw invalid }
            case "array":
                let allowed = (schema["items"] as! MCPObject)["enum"] as! [String]
                guard let fields = value as? [String], !fields.isEmpty, fields.count == Set(fields).count,
                      Set(fields).isSubset(of: allowed) else { throw invalid }
            case "boolean":
                guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw invalid }
            case "number", "integer":
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { throw invalid }
                let d = n.doubleValue
                guard d.isFinite, d >= (schema["minimum"] as? NSNumber)?.doubleValue ?? -.infinity,
                      d > (schema["exclusiveMinimum"] as? NSNumber)?.doubleValue ?? -.infinity,
                      d <= (schema["maximum"] as? NSNumber)?.doubleValue ?? .infinity,
                      schema["type"] as? String != "integer" || d.rounded() == d else { throw invalid }
            default: throw invalid
            }
        }
    }
}

/// One stdio connection owns its own leases and cache. Never trust a client-supplied ID as authority.
final class MCPServer {
    let connection: AgentConnection
    let monitor = SystemMonitor()
    var snapshot: UsageReport?
    private var owned = Set<String>()
    private var released: [String] = []
    private let tools: [MCPTool]
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let budget = 65536

    init(connection: AgentConnection) {
        self.connection = connection
        let catalog = try! JSONSerialization.jsonObject(with: Data(mcpCatalog.utf8)) as! MCPObject
        tools = (catalog["tools"] as! [MCPObject]).map { MCPTool($0, arguments: catalog["arguments"] as! [String: MCPObject]) }
    }

    private var permissions: [String: Bool] {
        let policy = MCPPermissions.load()
        return ["system": policy.system, "usage": policy.usage, "prompts": policy.prompts, "sessionControl": policy.sessionControl]
    }

    private func allowed(_ permissions: [String: Bool]) -> [MCPTool] {
        tools.filter { $0.access.allSatisfy { permissions[$0] == true } }
    }

    static func encode(_ object: MCPObject) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private func emit(_ message: MCPObject) {
        var data = (try? Self.encode(message)) ?? Data()
        if data.isEmpty || data.count > Self.budget {
            data = try! Self.encode(["jsonrpc": "2.0", "id": message["id"] ?? NSNull(),
                                     "error": ["code": -32603, "message": "Response too large."] as MCPObject])
        }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }

    func run() {
        var initialized = false
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let size = read(STDIN_FILENO, &chunk, chunk.count)
            if size < 0, errno == EINTR { continue }
            guard size > 0 else { break }
            for byte in chunk.prefix(size) {
                if byte == 10 {
                    handle(line, initialized: &initialized)
                    line.removeAll(keepingCapacity: true)
                } else if line.count <= 1_048_576 { line.append(byte) }
            }
        }
        if !line.isEmpty { handle(line, initialized: &initialized) }
    }

    private func handle(_ line: Data, initialized: inout Bool) {
        var responseID: Any = NSNull()
        do {
            guard line.count <= 1_048_576, let decoded = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed)
            else { throw RPCError(code: -32700, message: "Invalid or oversized JSON.") }
            guard let request = decoded as? MCPObject, request["jsonrpc"] as? String == "2.0",
                  let method = request["method"] as? String else { throw RPCError(code: -32600, message: "Expected a JSON-RPC request.") }
            guard let id = request["id"] else { return }
            guard ((id as? String)?.utf8.count ?? 1025) <= 1024 || ((id as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } == true)
            else { throw RPCError(code: -32600, message: "Invalid request ID.") }
            responseID = id
            guard request["params"] == nil || request["params"] is MCPObject else { throw RPCError.invalid }
            let params = request["params"] as? MCPObject ?? [:]
            let result: MCPObject
            if method == "initialize" {
                guard !initialized, let version = params["protocolVersion"] as? String else { throw RPCError.invalid }
                initialized = true
                result = ["protocolVersion": Self.versions.contains(version) ? version : Self.versions[0],
                          "capabilities": ["tools": ["listChanged": false], "resources": ["listChanged": false, "subscribe": false]],
                          "serverInfo": ["name": "barista", "title": "Barista", "version": BaristaVersion.current],
                          "instructions": "Acquire only during active work. Renew your own lease and release it when waiting. Never override a user stop."]
            } else if method == "ping" { result = [:] }
            else {
                guard initialized else { throw RPCError(code: -32000, message: "Initialize first.") }
                result = try dispatch(method, params)
            }
            emit(["jsonrpc": "2.0", "id": id, "result": result])
        } catch let error as RPCError {
            emit(["jsonrpc": "2.0", "id": responseID, "error": ["code": error.code, "message": error.message] as MCPObject])
        } catch {
            emit(["jsonrpc": "2.0", "id": responseID, "error": ["code": -32603, "message": "Internal error."] as MCPObject])
        }
    }

    private func dispatch(_ method: String, _ params: MCPObject) throws -> MCPObject {
        let policy = permissions
        let available = allowed(policy)
        let resource = method == "resources/read"
        if params["cursor"] != nil { throw RPCError.invalid }
        switch method {
        case "tools/list": return ["tools": available.map(\.metadata)]
        case "resources/list":
            return ["resources": available.filter(\.resource).map { ["uri": $0.uri, "name": $0.name, "mimeType": "application/json"] }]
        case "resources/templates/list": return ["resourceTemplates": []]
        case "tools/call", "resources/read": break
        default: throw RPCError(code: -32601, message: "Unsupported method.")
        }
        guard let tool = tools.first(where: { resource ? $0.resource && $0.uri == params["uri"] as? String : $0.name == params["name"] as? String })
        else { throw RPCError(code: resource ? -32002 : -32602, message: "Unknown tool or resource.") }
        var outcome = "invalid"
        defer { audit(tool.name, outcome) }
        guard params["arguments"] == nil || (!resource && params["arguments"] is MCPObject) else { throw RPCError.invalid }
        let args = params["arguments"] as? MCPObject ?? [:]
        do {
            guard available.contains(where: { $0.name == tool.name }) else { throw MCPFailure("permission_denied", "Access disabled in Barista.") }
            try tool.validate(args)
            guard let reply = try? connection.send(ControlRequest(action: .status)), reply.ok, let state = reply.state else {
                throw MCPFailure("unavailable", "Local agent access is disabled or unavailable.")
            }
            var object: MCPObject
            if tool.access.contains("sessionControl") { object = try control(tool.name, args, state) }
            else if tool.name == "barista_doctor" || tool.name == "barista_capabilities" {
                object = ["version": state.version, "connected": true, "permissions": policy, "maxResponseBytes": Self.budget, "tools": available.map(\.name)]
            } else if let sessions = try sessionData(tool.name, state) { object = sessions }
            else { object = try insights(tool.name, args, state) }
            if let key = tool.list { try page(&object, key, args) }
            let data = try Self.encode(object)
            guard data.count <= 50000 else { throw MCPFailure("too_large", "Request a narrower scope or fewer fields.") }
            outcome = "ok"
            if resource { return ["contents": [["uri": tool.uri, "mimeType": "application/json", "text": String(decoding: data, as: UTF8.self)]]] }
            return ["isError": false, "structuredContent": object,
                    "content": [["type": "text", "text": data.count < 4096 ? String(decoding: data, as: UTF8.self) : "See structuredContent for \(tool.name)."]]]
        } catch let failure as MCPFailure {
            outcome = failure.code
            if resource { throw RPCError(code: -32002, message: failure.message) }
            return ["isError": true, "content": [["type": "text", "text": failure.message]],
                    "structuredContent": ["error": ["code": failure.code, "message": failure.message]]]
        }
    }

    private func page(_ object: inout MCPObject, _ key: String, _ args: MCPObject) throws {
        let rows = object[key] as? [MCPObject] ?? []
        let offset = Int(args["cursor"] as? String ?? "0") ?? 0
        guard offset <= rows.count else { throw MCPFailure("invalid_argument", "Invalid cursor.") }
        let limit = args["limit"] as? Int ?? (key == "projects" ? 15 : 30)
        let fields = args["fields"] as? [String]
        var batch: [MCPObject] = []
        var bytes = 0
        for row in rows.dropFirst(offset).prefix(limit) {
            let selected = row.filter { fields?.contains($0.key) ?? true }
            bytes += try Self.encode(selected).count + 1
            if bytes > 24000 { break }
            batch.append(selected)
        }
        if offset + batch.count < rows.count {
            guard !batch.isEmpty else { throw MCPFailure("too_large", "Select fewer fields.") }
            object["nextCursor"] = String(offset + batch.count)
        }
        object[key] = batch
    }

    private func control(_ name: String, _ args: MCPObject, _ state: SessionSnapshot) throws -> MCPObject {
        let id = args["id"] as? String
        if let id, !owned.contains(id) {
            if name == "barista_release", released.contains(id) { return ["ok": true] }
            throw MCPFailure("not_owner", "Lease not owned by this connection.")
        }
        let request: ControlRequest
        switch name {
        case "barista_acquire":
            owned.formIntersection(state.sessions.map(\.id))
            request = ControlRequest(action: .acquire, title: args["title"] as? String, seconds: args["ttl_seconds"] as? Double ?? 300,
                                     display: args["display_awake"] as? Bool ?? false, processID: args["pid"] as? Int32,
                                     maxSeconds: args["max_awake_seconds"] as? Double ?? 28800, stopToken: state.stopToken)
        case "barista_heartbeat":
            request = ControlRequest(action: .heartbeat, id: id, seconds: args["ttl_seconds"] as? Double ?? 300,
                                     progress: args["progress"] as? Double, message: args["message"] as? String)
        case "barista_extend": request = ControlRequest(action: .extend, id: id, seconds: args["seconds"] as? Double)
        default: request = ControlRequest(action: .release, id: id)
        }
        guard let reply = try? connection.send(request), reply.ok else { throw MCPFailure("rejected", "Lease expired, stopped or refused by Barista.") }
        if name == "barista_acquire", let lease = reply.session { owned.insert(lease.id) }
        if name == "barista_release", let id {
            owned.remove(id)
            released = Array((released + [id]).suffix(128))
        }
        var result: MCPObject = ["ok": true]
        if let session = reply.session { result["session"] = try sessionRow(session) }
        return result
    }

    private func sessionRow(_ session: CoffeeLease) throws -> MCPObject {
        var row = try JSONSerialization.jsonObject(with: CoffeeJSON.encoder().encode(session)) as! MCPObject
        row.removeValue(forKey: "processIdentity")
        row.removeValue(forKey: "processID")
        row["owned"] = owned.contains(session.id)
        if !owned.contains(session.id) {
            for field in ["id", "message", "title"] { row.removeValue(forKey: field) }
        }
        return row
    }

    private func sessionData(_ name: String, _ state: SessionSnapshot) throws -> MCPObject? {
        guard ["barista_status","barista_sessions","barista_history","barista_activity"].contains(name) else { return nil }
        let sessions = try state.sessions.map(sessionRow)
        let history = state.history.map { ["source": $0.source.rawValue, "startedAt": $0.startedAt.ISO8601Format(),
                                           "endedAt": $0.endedAt.ISO8601Format(), "reason": $0.reason.rawValue] as MCPObject }
        switch name {
        case "barista_sessions": return ["sessions": sessions]
        case "barista_history": return ["history": history]
        case "barista_activity": return ["activity": (sessions + history).sorted { ($0["startedAt"] as? String ?? "") > ($1["startedAt"] as? String ?? "") }]
        default: return ["ok": true, "state": ["awake": state.awake, "displayAwake": state.displayAwake,
                                               "batteryBlocked": state.batteryBlocked, "batteryThreshold": state.batteryThreshold,
                                               "sessionCount": sessions.count, "sessions": Array(sessions.prefix(20))] as MCPObject]
        }
    }

    private func audit(_ tool: String, _ outcome: String) {
        let dir = UsageLocations.dataDirectory
        let file = dir.appendingPathComponent("mcp-calls.jsonl")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(file.path, O_APPEND | O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { return }
        if info.st_size >= 262144 { _ = ftruncate(fd, 0) }
        let data = try? Self.encode(["at": Date().ISO8601Format(), "tool": tool, "result": outcome])
        if let data { _ = (data + Data([10])).withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } }
    }
}
