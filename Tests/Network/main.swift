#if NAS_OFFLINE_TEST
private let primary = NAS.Share("smb", server: "studio.local", path: "Archive")!
private let secondary = NAS.Share("smb", server: "192.0.2.5", path: "Archive")!

private func identityChecks() throws {
    let path = "/Volumes/Archive-1"
    let dummyLogin = ["test", "secret"].joined(separator: ":")
    let child = path + "/音乐/现场 Live"
    let target = NAS.destination("smb://192.0.2.5:1445/收藏%20集/音乐/现场 Live/")!
    precondition(target.share.host == "192.0.2.5" && target.share.port == 1445)
    precondition(target.share.path == "收藏 集" && target.subfolder == "音乐/现场 Live")
    precondition(NAS.destination(target.share.smbURL!.absoluteString)?.share == target.share)
    for invalid in ["smb://host", "smb:///dir", "smb://\(dummyLogin)@host/share", "smb://user@host/share",
                    "smb://host/share/../other", "smb://host/share/%2e%2e", "file:///tmp", "smb://host:65536/share"] {
        precondition(NAS.destination(invalid) == nil, invalid)
    }
    var table = NAS.Mounts()
    precondition(table.state(path, expected: primary) == .absent)
    for source in ["//other/Archive", "//studio.local/home/Archive", "//studio.local/Archive/extra",
                   "//studio.local/other", "//\(primary.host)@other.local/Archive", "//studio.local@/Archive"] {
        var conflict = NAS.Mounts()
        conflict.record(path, type: "smbfs", source: source, owned: true)
        precondition(conflict.state(path, expected: primary) == .conflict, source)
    }
    table.record(path, type: "smbfs", source: "//studio.local/Archive", owned: false)
    table.record(path, type: "apfs", source: "//studio.local/Archive", owned: true)
    precondition(table.shares.isEmpty && table.state(path, expected: primary) == .conflict)
    table.record(path, type: "smbfs", source: "//\(dummyLogin)@STUDIO._smb._tcp.local./Archive", owned: true)
    precondition(table.state(path, expected: primary) == .online)
    precondition(NAS.destination("smb://studio.local:445/ARCHIVE")!.share.matches(primary))
    precondition(table.volume(for: child) == path)
    table.record(path + "/local", type: "apfs", source: "/dev/disk", owned: true)
    precondition(table.volume(for: path + "/local/song.wav") == nil)
    table.record("/Volumes/Archive", type: "smbfs", source: "//192.0.2.5/Archive", owned: true)
    table.record("/mnt/Live", type: "smbfs", source: "//192.0.2.5:1445/收藏%20集", owned: true)
    precondition(table.state("/mnt/Live", expected: target.share) == .online)
    table.record("/mnt/nfs", type: "nfs", source: "storage:/export/Archive", owned: false)
    table.record("/mnt/dav", type: "webdav", source: "https://\(dummyLogin)@server.example/files/", owned: true)
    var options = NASOptions()
    let roots = [child, path + "/B/track.wav", "/mnt/nfs/Art", "/mnt/dav/audio", "/Volumes/Archive"]
    options.reconcile(roots, table)
    precondition(options.shares.isEmpty) // A path alone cannot grant reconnect permission.
    options.reconcile(roots, table, selection: Set(roots))
    precondition(options.shares.count == 4 && options.reconnectable.count == 2)
    precondition(options.volume(for: child) == path && options.volume(for: path + "0") == nil)
    precondition(options.shares[path] == primary && options.shares["/Volumes/Archive"] == secondary)
    let data = try JSONEncoder().encode(options)
    precondition(!String(decoding: data, as: UTF8.self).contains("secret"))
    let restored = try JSONDecoder().decode(NASOptions.self, from: data)
    precondition(restored == options)
    options.reconnect = true
    table.shares[path] = secondary
    options.reconcile([child], table, selection: [child])
    precondition(options.shares == [path: primary] && options.state(path, in: table) == .conflict)
    options.reconcile([], table)
    precondition(options.protected.isEmpty && !options.reconnect)

    let old = #"{"bound":["/Volumes/music"],"pending":[],"minutes":15,"reconnect":true}"#
    var legacy = try JSONDecoder().decode(NASOptions.self, from: Data(old.utf8))
    let volume = "/Volumes/music"
    let song = volume + "/B/track.wav"
    table.shares[volume] = secondary
    legacy.reconcile([song], table)
    precondition(!legacy.reconnect && legacy.pending == [volume] && legacy.minutes == 15)
    precondition(legacy.state(volume, in: table) == .unknown)
    legacy.reconcile([song], table, selection: [song])
    precondition(legacy.shares == [volume: secondary] && legacy.pending.isEmpty)
    var older = NASOptions()
    older.reconcile([song], NAS.Mounts(), migration: true)
    precondition(older.pending == [volume])
}

private func noticeChecks() {
    let share = "/Volumes/Archive", other = "/Volumes/Archive-1"
    let roots = [share + "/A", share + "/B", other + "/C", "/Music"]
    var options = NASOptions()
    let absent = NAS.Mounts()
    let online = NAS.Mounts(shares: [share: primary])
    precondition(options.notice(roots: roots, offline: ["/Music"], in: absent) == nil)
    options.shares = [share: primary]
    precondition(options.notice(roots: roots, offline: ["/Music"], in: online) == nil)
    precondition(options.notice(roots: roots, offline: [], in: absent) == .disconnected(share))
    precondition(options.notice(roots: roots, offline: [roots[1]], in: online) == .unavailable(1))
    precondition(options.notice(roots: roots, offline: [], in: NAS.Mounts(readable: false)) == .unavailable(2))
    precondition(options.notice(roots: roots, offline: [], in: NAS.Mounts(shares: [share: secondary])) == .unavailable(2))
    options.pending.insert(other)
    precondition(options.notice(roots: roots, offline: [], in: online) == .unavailable(1))
    options.pending.remove(other)
    options.shares[other] = secondary
    precondition(options.notice(roots: roots, offline: [roots[0], "/Music"], in: online) == .unavailable(2))
    precondition(options.notice(roots: roots, offline: [roots[0]], in: absent) == .unavailable(3))
}

private func schedulerChecks() {
    var plan = NASMaintenance()
    let root = "/Volumes/Archive"
    let other = "/Volumes/Archive-1"
    var options = NASOptions()
    let now = Date(timeIntervalSince1970: 1_000)
    func action(_ seconds: Double, _ mounts: NAS.Mounts = NAS.Mounts(), _ busy: Bool = false) -> NASMaintenance.Action {
        plan.action(now: now.addingTimeInterval(seconds), options: options, mounts: mounts, busy: busy)
    }
    options.shares = [root: primary]
    precondition(action(0) == .none)
    options.reconnect = true
    precondition(action(0) == .connect(root))
    precondition(action(0, NAS.Mounts(), true) == .none)
    precondition(action(0, NAS.Mounts(readable: false)) == .none)
    precondition(action(0, NAS.Mounts(occupied: [root])) == .none)
    precondition(action(0, NAS.Mounts(shares: [other: primary])) == .none)
    plan.attempted(root, now: now)
    precondition(action(59) == .none && action(60) == .connect(root))
    plan.attempted(root, now: now.addingTimeInterval(60))
    precondition(action(179) == .none && action(180) == .connect(root))
    plan.disconnected(root, now: now)
    precondition(action(599) == .none && action(600) == .connect(root))
    options.shares[other] = secondary
    precondition(action(0) == .connect(other))
    precondition(action(600, NAS.Mounts(shares: [root: primary])) == .connect(other))
    precondition(action(600, NAS.Mounts(shares: [other: secondary])) == .connect(root))
    options.reconnect = false
    options.minutes = 15
    plan.schedule(15, now: now)
    precondition(action(899) == .none && action(900) == .refresh)
    precondition(action(900, NAS.Mounts(), true) == .none)
    plan.connected(root)
    precondition(action(3) == .refresh)
}

private extension Library {
    func exerciseNetwork(_ volume: URL) throws {
        let path = volume.path
        let online = NAS.Mounts(shares: [path: primary], occupied: [path])
        let song = volume.appendingPathComponent("one.wav")
        func pump(_ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            precondition(condition())
        }
        NAS.mock = online
        add([volume])
        pump { !scanning }
        precondition(tracks.count == 1 && !network.reconnect && network.shares == [path: primary])
        precondition(maintenanceTimer == nil && canAccess(song.path))
        setAutoReconnect(true)
        setScanMinutes(15)
        precondition(maintenanceTimer != nil)
        let due = maintenance.dueRefresh
        refresh()
        let quick = active!
        pump { !scanning }
        precondition(quick.checkedFiles == 0 && tracks.count == 1 && maintenance.dueRefresh == due)
        refresh(.full)
        let full = active!
        pump { !scanning }
        precondition(full.checkedFiles == 1 && tracks.count == 1)
        NAS.mock = NAS.Mounts(shares: [path: secondary], occupied: [path])
        volumeChanged(path, mounted: false)
        // Simulate a conflicting empty disk with the same label.
        try FileManager.default.removeItem(at: song)
        refresh()
        pump { !scanning }
        precondition(offline == [path] && !canAccess(song.path) && tracks.count == 1)
        retryNAS(path)
        precondition(NAS.attempts.isEmpty)
        NAS.mock = NAS.Mounts()
        checkMaintenance()
        precondition(NAS.attempts.isEmpty)
        var transitions: [Bool] = []
        connectionChanged = { [unowned self] in transitions.append(self.reconnecting) }
        maintenance.retries.removeAll()
        playing = true
        checkMaintenance()
        precondition(NAS.attempts.isEmpty)
        playing = false
        checkMaintenance()
        precondition(NAS.attempts == [primary] && reconnecting)
        pump { !reconnecting }
        precondition(transitions == [true, false])
        checkMaintenance()
        precondition(NAS.attempts == [primary] && tracks.count == 1)
        // A different mountpoint must not be appended to selected roots.
        retryNAS(path)
        NAS.mock = NAS.Mounts(shares: [path + "-1": primary])
        pump { !reconnecting }
        precondition(transitions == [true, false, true, false])
        connectionChanged = nil
        precondition(roots == [path] && !canAccess(song.path) && tracks.count == 1)
        try fixture().write(to: song)
        NAS.mock = online
        playing = true
        volumeChanged(path, mounted: true)
        precondition(!scanning && maintenance.waitingForIdle)
        playing = false
        checkMaintenance()
        precondition(scanning && automaticScan)
        playing = true
        pump { !scanning }
        precondition(maintenance.waitingForIdle && tracks.count == 1)
        playing = false
        checkMaintenance()
        let reconnected = active!
        pump { !scanning }
        precondition(reconnected.checkedFiles == 1)
        precondition(offline.isEmpty && tracks.count == 1 && canAccess(song.path))
        precondition(network.notice(roots: roots, offline: offline, in: NAS.mock) == nil)
        maintenance.dueRefresh = .distantPast
        checkMaintenance()
        precondition(scanning && automaticScan)
        cancel()
        pump { !scanning }
        precondition(!maintenance.waitingForIdle && tracks.count == 1)
        let child = volume.appendingPathComponent("音乐/现场 Live", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let live = child.appendingPathComponent("live.wav")
        try fixture().write(to: live)
        add([child])
        pump { !scanning }
        precondition(tracks.count == 2)
        remove(path)
        pump { !scanning }
        precondition(roots == [child.path] && network.shares == [path: primary])
        precondition(tracks.map(\.path) == [live.path] && canAccess(live.path))
        NAS.mock = NAS.Mounts(shares: [path: secondary])
        refresh()
        pump { !scanning }
        precondition(offline == [child.path] && tracks.count == 1 && !canAccess(live.path))
        remove(child.path)
        pump { !scanning }
        precondition(!network.reconnect && network.shares.isEmpty && maintenanceTimer == nil)
        NAS.mock = online
        let trash = volume.appendingPathComponent("#recycle", isDirectory: true)
        add([trash])
        pump { !scanning }
        precondition(tracks.map(\.path) == [trash.appendingPathComponent("deleted.wav").path])
    }
}
private func fixture() -> Data {
    // One short stereo PCM header and a few zero samples for metadata parsing.
    var file = Data("RIFF".utf8) + Data([100,0,0,0]) + Data("WAVEfmt ".utf8)
    file += Data([16,0,0,0,1,0,2,0,68,172,0,0,16,177,2,0,4,0,16,0])
    file += Data("data".utf8) + Data([64,0,0,0]) + Data(repeating: 0, count: 64)
    return file
}
try identityChecks()
noticeChecks()
schedulerChecks()
let test = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
precondition(test.lastPathComponent.hasPrefix("phonocove-network."))
let volume = test.appendingPathComponent("随便取名", isDirectory: true)
try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: false)
try fixture().write(to: volume.appendingPathComponent("one.wav"))
let trash = volume.appendingPathComponent("#recycle", isDirectory: true)
try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
try fixture().write(to: trash.appendingPathComponent("deleted.wav"))
let library = Library(directory: test.appendingPathComponent("state"))
try library.exerciseNetwork(volume)
print("NAS tests passed: notices, reconnect transitions, identity, provisional migration, path conflicts, backoff, idle refresh, interrupt, offline cache, opt-in and removal. No real mounts.")
#endif
