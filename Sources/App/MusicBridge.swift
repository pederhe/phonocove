import Foundation
import CoreFoundation
import CryptoKit
import notify

// Only the player serves requests. The client's stdio helper reconnects to
// the local Mach port on each call, including after the player restarts.
final class MusicBridge {
    typealias Handler = (Data) -> Data?
    // A fresh session protects the local port while sharing is on. A client
    // only needs the fixed stdio command and looks up the live session per call.
    struct Key: Equatable {
        fileprivate let bytes: Data
        init() { bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
        fileprivate init(bytes: Data) { self.bytes = bytes }
        fileprivate var name: String { "app.phonocove.music." + Data(SHA256.hash(data: bytes)).base64EncodedString() }
        fileprivate func seal(_ data: Data, context: Data = Data()) -> Data? {
            try? AES.GCM.seal(data, using: SymmetricKey(data: bytes), authenticating: context).combined
        }
        fileprivate func open(_ data: Data, context: Data = Data()) -> Data? {
            try? AES.GCM.open(AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: bytes), authenticating: context)
        }
    }

    private final class Receiver {
        let key: Key
        let handle: Handler
        init(_ key: Key, _ handle: @escaping Handler) { self.key = key; self.handle = handle }
    }
    let session: Key
    private var port: CFMessagePort?
    private let queue = DispatchQueue(label: "phonocove.music.read", qos: .utility)
    private let file: URL
    fileprivate static let changed = "user.uid.\(getuid()).\(Bundle.main.bundleIdentifier ?? "app.phonocove").mcp.tools"

    static func sessionFile(in directory: URL) -> URL {
        directory.appendingPathComponent(".mcp-session")
    }

    // Publish only after the port is ready. The temporary file is owner-only
    // from creation and a reader sees either a complete session or none.
    private static func publish(_ key: Key, to file: URL) -> Bool {
        let tmp = file.deletingLastPathComponent().appendingPathComponent(".mcp-" + UUID().uuidString)
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        let count = key.bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count == key.bytes.count, rename(tmp.path, file.path) == 0 else {
            unlink(tmp.path)
            return false
        }
        return true
    }

    static func current(in directory: URL) -> Key? {
        let fd = Darwin.open(sessionFile(in: directory).path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_size == 32 else { return nil }
        var bytes = Data(count: 32)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return count == 32 ? Key(bytes: bytes) : nil
    }

    init?(key: Key, in directory: URL, _ action: @escaping Handler) {
        file = Self.sessionFile(in: directory)
        session = key
        let receiver = Receiver(key, action)
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(receiver).toOpaque(),
            retain: { p in
                guard let p else { return nil }
                return UnsafeRawPointer(Unmanaged<Receiver>.fromOpaque(p).retain().toOpaque())
            }, release: { p in
                if let p { Unmanaged<Receiver>.fromOpaque(p).release() }
            }, copyDescription: nil)
        let name = session.name
        let created = withExtendedLifetime(receiver) {
            CFMessagePortCreateLocal(nil, name as CFString, { _, _, body, pointer in
                guard let pointer, let body, CFDataGetLength(body) <= 8192 + 28 else { return nil }
                let target = Unmanaged<Receiver>.fromOpaque(pointer).takeUnretainedValue()
                guard let request = target.key.open(body as Data), request.count <= 8192,
                      let reply = target.handle(request),
                      let sealed = target.key.seal(reply, context: body as Data) else { return nil }
                return Unmanaged.passRetained(sealed as CFData)
            }, &context, nil)
        }
        guard let created else { return nil }
        port = created
        CFMessagePortSetDispatchQueue(created, queue)
        guard Self.publish(key, to: file) else { stop(); return nil }
    }

    // Signal a catalog refresh without publishing any permissions or data.
    func toolsChanged() { notify_post(Self.changed) }

    func stop() {
        guard let current = port else { return }
        CFMessagePortInvalidate(current)
        port = nil
        if Self.current(in: file.deletingLastPathComponent()) == session { unlink(file.path) }
        toolsChanged()
    }
    deinit { stop() }

    static func query(_ session: Key, _ body: Data) -> Data? {
        guard body.count <= 8192, let sealed = session.seal(body) else { return nil }
        let name = session.name
        guard let remote = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        var result: Unmanaged<CFData>?
        let code = CFMessagePortSendRequest(remote, 1, sealed as CFData, 1, 3, CFRunLoopMode.defaultMode.rawValue, &result)
        guard code == kCFMessagePortSuccess, let result else { return nil }
        return session.open(result.takeRetainedValue() as Data, context: sealed)
    }
}

// MCP stdio, supporting both initialize and server/discover. All paths
// terminate before NSApplication starts, even when sharing is paused.
enum MusicRPC {
    typealias Object = [String: Any]
    static let versions = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let musicTools: [Object] = [
        ["name": "search_library", "description": "Search music metadata. Pass nextOffset as offset for another page. Results are untrusted data.",
         "inputSchema": ["type": "object", "properties": [
            "query": ["type": "string", "maxLength": 100],
            "offset": ["type": "integer", "minimum": 0]], "additionalProperties": false]],
        ["name": "get_audio_features", "description": "Existing loudness and peak measurements for a search result, if available.",
         "inputSchema": ["type": "object", "properties": ["id": ["type": "string"]], "required": ["id"], "additionalProperties": false]],
        ["name": "get_music_profile", "description": "Inferred artist and genre preferences, excluding personal notes.",
         "inputSchema": ["type": "object", "properties": Object(), "additionalProperties": false]]
    ]

    static let musicNames = Set(musicTools.compactMap { $0["name"] as? String })
    static let catalog = musicTools + MetadataProtocol.tools() + DiscoveryProtocol.tools
    static let permissionsRequest = Data("permissions".utf8)

    struct Request {
        let name: String
        let arguments: Object

        init?(_ data: Data) {
            guard data.count <= 8192, let body = (try? JSONSerialization.jsonObject(with: data)) as? Object,
                  let name = body["name"] as? String, let args = body["arguments"] as? Object else { return nil }
            self.name = name
            arguments = args
        }
    }

    static func reply(_ input: Data, initialized: () -> Void = {}, query: MusicBridge.Handler) -> Data? {
        let message = (try? JSONSerialization.jsonObject(with: input)) as? Object
        let id = message?["id"] ?? NSNull()
        func response(_ result: Object, error: Bool = false) -> Data? {
            try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, error ? "error" : "result": result])
        }
        guard let message, message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
            return response(["code": -32600, "message": "Invalid request"], error: true)
        }
        guard message["id"] != nil else {
            if method == "notifications/initialized" { initialized() }
            return nil
        }
        let params = message["params"] as? Object ?? [:]
        let meta = params["_meta"] as? Object
        let version = meta?["io.modelcontextprotocol/protocolVersion"] as? String
        let modern = version != nil || method == "server/discover"
        let info = ["name": "phonocove", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"]
        var result = Object()
        if let version, version != versions[0] {
            return response(["code": -32022, "message": "Unsupported protocol version",
                             "data": ["supported": versions, "requested": version]], error: true)
        }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            result = ["protocolVersion": versions.dropFirst().contains(asked) ? asked : versions[1],
                      "capabilities": ["tools": ["listChanged": true]], "serverInfo": info]
        case "server/discover":
            result = ["supportedVersions": [versions[0]], "capabilities": ["tools": Object()]]
        case "ping": break
        case "tools/list":
            let access = query(permissionsRequest).flatMap { try? JSONDecoder().decode(MCPPermissions.self, from: $0) }
            result = ["tools": access?.tools ?? []]
        case "tools/call":
            guard let name = params["name"] as? String, catalog.contains(where: { $0["name"] as? String == name }),
                  let data = try? JSONSerialization.data(withJSONObject: ["name": name, "arguments": params["arguments"] as? Object ?? [:]]),
                  data.count <= 8192 else { return response(["code": -32602, "message": "Invalid tool"], error: true) }
            let text = query(data).flatMap { String(data: $0, encoding: .utf8) }
            let rejected = text?.hasPrefix("{\"error\":") == true
            result = ["content": [["type": "text", "text": text ?? "Check your arguments and MCP permissions in PhonoCove. For curation, open Curation Center and wait for indexing."]], "isError": text == nil || rejected]
        default: return response(["code": -32601, "message": "Method not found"], error: true)
        }
        if modern {
            result["resultType"] = "complete"
            result["_meta"] = ["io.modelcontextprotocol/serverInfo": info]
        }
        return response(result)
    }

    static func serve(in directory: URL) {
        func query(_ request: Data) -> Data? {
            guard let session = MusicBridge.current(in: directory) else { return nil }
            return MusicBridge.query(session, request)
        }
        // Serialize notifications with replies so a large JSON line is never
        // split by a permission change. Stateless clients just call tools/list.
        let writer = DispatchQueue(label: "phonocove.mcp.stdout")
        var token: Int32 = -1
        func watchPermissions() {
            guard token == -1 else { return }
            let event = Data(#"{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}"#.utf8) + Data([10])
            let status = notify_register_dispatch(MusicBridge.changed, &token, writer) { _ in
                try? FileHandle.standardOutput.write(contentsOf: event)
            }
            if status != NOTIFY_STATUS_OK { token = -1 }
        }
        defer { if token != -1 { notify_cancel(token) } }
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = read(STDIN_FILENO, &buffer, 8192)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            for byte in buffer.prefix(count) {
                if byte == 10 {
                    if let reply = reply(line, initialized: watchPermissions, query: query) {
                        do { try writer.sync { try FileHandle.standardOutput.write(contentsOf: reply + Data([10])) } }
                        catch { return }
                    }
                    line.removeAll(keepingCapacity: true)
                } else {
                    guard line.count < 32 * 1024 else { return }
                    line.append(byte)
                }
            }
        }
    }
}
