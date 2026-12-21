import AppKit
import Darwin
import NetFS

enum NAS {
    private static func text<T>(_ field: inout T) -> String {
        withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    enum State { case online, absent, conflict, unknown }

    static func volume(for path: String, among mounts: some Sequence<String>) -> String? {
        mounts.filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    // A mountpoint is not an identity. Keep only the server and complete
    // remote path, never the mount table's user info or login credentials.
    struct Share: Codable, Equatable {
        let scheme: String
        let host: String
        let port: Int?
        let path: String

        init?(_ scheme: String, server: String, path: String) {
            guard let parts = URLComponents(string: "\(scheme)://\(server)"),
                var name = parts.host?.lowercased(), !name.isEmpty,
                parts.user == nil, parts.password == nil, parts.path.isEmpty,
                parts.query == nil, parts.fragment == nil,
                name.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                name.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?#\\")) == nil,
                (1...65535).contains(parts.port ?? 1)
            else { return nil }
            if name.hasSuffix(".") { name.removeLast() }
            if scheme == "smb", name.hasSuffix("._smb._tcp.local") {
                name = String(name.dropLast("._smb._tcp.local".count)) + ".local"
            }
            let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !name.isEmpty, scheme != "smb" || !clean.isEmpty,
                !clean.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
                !clean.contains("\0") else { return nil }
            self.scheme = scheme
            host = name
            port = scheme == "smb" && parts.port == 445 ? nil : parts.port
            self.path = clean
        }

        var label: String { host + (port.map { ":\($0)" } ?? "") + "/" + path }
        var smbURL: URL? {
            guard scheme == "smb" else { return nil }
            var parts = URLComponents()
            parts.scheme = scheme
            parts.host = host
            parts.port = port
            parts.path = "/" + path
            return parts.url
        }
        func matches(_ other: Share) -> Bool {
            guard scheme == other.scheme, host == other.host, port == other.port else { return false }
            // Only the SMB share name is case insensitive. A server may
            // distinguish different cases for paths underneath the share.
            guard scheme == "smb" else { return path == other.path }
            let left = path.split(separator: "/", maxSplits: 1)
            let right = other.path.split(separator: "/", maxSplits: 1)
            return left.first?.lowercased() == right.first?.lowercased() && left.dropFirst() == right.dropFirst()
        }
    }

    // Mount just the share. A deeper URL selects the starting directory
    // in the folder picker and never implicitly adds its parent.
    static func destination(_ address: String) -> (share: Share, subfolder: String)? {
        // Decode just once, including mixed input like "收藏%20集/Live 现场".
        let prefix = "smb://"
        let remote = address.dropFirst(prefix.count)
        guard address.lowercased().hasPrefix(prefix), let slash = remote.firstIndex(of: "/"),
            !address.contains("?"), !address.contains("#"),
            let path = address[slash...].removingPercentEncoding, !path.contains("\0") else { return nil }
        let names = path.split(separator: "/")
        guard let first = names.first, !names.contains(where: { $0 == "." || $0 == ".." }),
            let share = Share("smb", server: String(remote[..<slash]), path: String(first))
        else { return nil }
        return (share, names.dropFirst().joined(separator: "/"))
    }

    struct Mounts {
        var readable = true
        var shares = [String: Share]()
        var occupied = Set<String>()

        func volume(for path: String) -> String? {
            guard readable, let mount = NAS.volume(for: path, among: occupied.union(shares.keys)),
                shares[mount] != nil else { return nil }
            return mount
        }

        func state(_ root: String, expected: Share?) -> State {
            guard readable, let expected else { return .unknown }
            if let current = shares[root] { return current.matches(expected) ? .online : .conflict }
            if shares.values.contains(where: { $0.matches(expected) })
                || occupied.contains(where: { $0.caseInsensitiveCompare(root) == .orderedSame }) {
                return .conflict
            }
            return .absent
        }
        mutating func record(_ path: String, type: String, source: String, owned: Bool) {
            guard path.hasPrefix("/"), path != "/" else { return }
            occupied.insert(path)
            switch type {
            case "smbfs", "afpfs":
                guard owned, source.hasPrefix("//") else { return }
                let parts = source.dropFirst(2).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2,
                    let server = parts[0].split(separator: "@", omittingEmptySubsequences: false).last else { return }
                let remote = String(parts[1])
                shares[path] = Share(type == "smbfs" ? "smb" : "afp", server: String(server),
                                     path: remote.removingPercentEncoding ?? remote)
            case "nfs":
                guard let split = source.range(of: ":/") else { return }
                shares[path] = Share("nfs", server: String(source[..<split.lowerBound]), path: String(source[split.upperBound...]))
            case "webdav":
                guard let parts = URLComponents(string: source), let scheme = parts.scheme,
                    scheme == "https" || scheme == "http", let host = parts.host else { return }
                shares[path] = Share(scheme, server: host + (parts.port.map { ":\($0)" } ?? ""), path: parts.path)
            default: break
            }
        }
    }
    #if NAS_OFFLINE_TEST
        static var mock = Mounts()
        static var attempts = [Share]()
    #endif
    /// Read the kernel's cached mount table only, never stat a network directory.
    static var mounts: Mounts {
        #if NAS_OFFLINE_TEST
            return mock
        #else
            var buffer: UnsafeMutablePointer<statfs>?
            let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
            guard count > 0, let entries = buffer else { return Mounts(readable: false) }
            defer { free(entries) }
            var table = Mounts()
            for i in 0..<Int(count) {
                var entry = entries[i]
                table.record(text(&entry.f_mntonname), type: text(&entry.f_fstypename),
                             source: text(&entry.f_mntfromname), owned: entry.f_owner == getuid())
            }
            return table
        #endif
    }

    // Only the explicit Add action may show the system login dialog.
    static func connect(_ share: Share, interactive: Bool = false, _ done: @escaping (String?) -> Void) {
        let table = mounts
        guard table.readable, let url = share.smbURL else { done(nil); return }
        func location(_ table: Mounts) -> String? {
            table.shares.first { $0.value.matches(share) }?.key
        }
        if let path = location(table) { done(path); return }
        #if NAS_OFFLINE_TEST
            precondition(!interactive)
            attempts.append(share)
            DispatchQueue.main.async { done(location(mock)) }
        #else
            let options = NSMutableDictionary(dictionary: [kNAUIOptionKey: interactive ? kNAUIOptionAllowUI : kNAUIOptionNoUI])
            if !interactive { options[kNetFSUseGuestKey] = false }
            let mount = NSMutableDictionary()
            if share.path.contains("/") { mount[kNetFSAllowSubMountsKey] = true }
            var request: AsyncRequestID?
            let result = NetFSMountURLAsync(
                url as CFURL, nil, nil, nil, options, mount, &request, DispatchQueue.main
            ) { _, _, _ in done(location(mounts)) }
            if result != 0 { done(nil) }
        #endif
    }
}

enum NASNotice: Equatable {
    case connecting, reconnecting
    case disconnected(String)
    case unavailable(Int)
}

struct NASOptions: Codable, Equatable {
    static let intervals = [0, 15, 60, 240]
    var shares = [String: NAS.Share]()
    var pending = Set<String>()
    var reconnect = false
    var minutes = 0
    var protected: Set<String> { Set(shares.keys).union(pending) }
    var reconnectable: [String] { shares.keys.filter { shares[$0]?.scheme == "smb" }.sorted() }
    var active: Bool { (reconnect && !reconnectable.isEmpty) || minutes != 0 }

    init() {}
    private enum CodingKeys: CodingKey { case shares, pending, reconnect, minutes }
    private enum LegacyKeys: CodingKey { case bound }
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        shares = try data.decodeIfPresent([String: NAS.Share].self, forKey: .shares) ?? [:]
        pending = try data.decode(Set<String>.self, forKey: .pending)
        reconnect = try data.decode(Bool.self, forKey: .reconnect)
        minutes = try data.decode(Int.self, forKey: .minutes)
        // Older versions stored only local paths. Do not trust a new
        // server mounted there until the user selects the source again.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        pending.formUnion(try legacy.decodeIfPresent(Set<String>.self, forKey: .bound) ?? [])
    }
    func volume(for path: String) -> String? {
        NAS.volume(for: path, among: protected)
    }
    func state(_ volume: String, in table: NAS.Mounts) -> NAS.State {
        table.state(volume, expected: shares[volume])
    }
    // Count affected library folders, even when several share a mount.
    // A direct retry is only meaningful for a single missing, known SMB share.
    func notice(roots: [String], offline: Set<String>, in mounts: NAS.Mounts) -> NASNotice? {
        let volumes = protected
        guard !volumes.isEmpty else { return nil }
        let states = Dictionary(uniqueKeysWithValues: volumes.map { ($0, state($0, in: mounts)) })
        let unavailable = roots.filter { path in
            guard let volume = NAS.volume(for: path, among: volumes) else { return false }
            return states[volume] != .online || offline.contains(path)
        }
        guard !unavailable.isEmpty else { return nil }
        if volumes.count == 1, let volume = volumes.first, states[volume] == .absent, shares[volume]?.scheme == "smb" {
            return .disconnected(volume)
        }
        return .unavailable(unavailable.count)
    }
    mutating func reconcile(_ roots: [String], _ table: NAS.Mounts, migration: Bool = false,
                            selection: Set<String> = []) {
        func selected(_ volume: String) -> Bool {
            roots.contains { $0 == volume || $0.hasPrefix(volume + "/") }
        }
        shares = shares.filter { selected($0.key) }
        pending = pending.filter(selected)
        if migration {
            // Pre-1.5 files had no network section at all.
            for path in roots {
                if let range = path.range(of: #"^/Volumes/music(?:-[0-9]+)?(?=/|$)"#, options: .regularExpression) {
                    pending.insert(String(path[range]))
                }
            }
        }
        if table.readable {
            for path in selection where roots.contains(path) {
                guard let mount = table.volume(for: path), shares[mount] == nil else { continue }
                shares[mount] = table.shares[mount]
                pending.remove(mount)
            }
        }
        if reconnectable.isEmpty { reconnect = false }
        if !Self.intervals.contains(minutes) || roots.isEmpty { minutes = 0 }
    }
}

// Only one background action at a time. Backoff and the eject grace
// period belong to each volume so one offline server cannot block others.
struct NASMaintenance {
    enum Action: Equatable { case none, refresh, connect(String) }
    var dueRefresh = Date.distantFuture
    var retries = [String: (due: Date, delay: Double)]()
    var waitingForIdle = false
    mutating func schedule(_ minutes: Int, now: Date = Date()) {
        dueRefresh = minutes > 0 ? now.addingTimeInterval(Double(minutes * 60)) : .distantFuture
    }
    mutating func disconnected(_ volume: String, now: Date = Date()) {
        retries[volume] = (now.addingTimeInterval(600), 60)
    }
    mutating func attempted(_ volume: String, now: Date = Date()) {
        let delay = retries[volume]?.delay ?? 60
        retries[volume] = (now.addingTimeInterval(delay), min(delay * 2, 900))
    }
    mutating func connected(_ volume: String) {
        retries.removeValue(forKey: volume)
        waitingForIdle = true
    }
    func action(now: Date = Date(), options: NASOptions, mounts: NAS.Mounts, busy: Bool) -> Action {
        guard !busy else { return .none }
        if waitingForIdle || (options.minutes > 0 && now >= dueRefresh) { return .refresh }
        if options.reconnect {
            let available = options.reconnectable.filter { options.state($0, in: mounts) == .absent }
            func due(_ volume: String) -> Date { retries[volume]?.due ?? .distantPast }
            if let next = available.min(by: { due($0) < due($1) }), due(next) <= now { return .connect(next) }
        }
        return .none
    }
}
