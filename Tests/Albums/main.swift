
// No mount table, user preferences, NAS or real music files.
let temp = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
let root = temp.appendingPathComponent("两岸与潮声", isDirectory: true)
let fm = FileManager.default
func mkdir(_ d: URL) throws { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
func le<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.littleEndian) { Data($0) } }
func be<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.bigEndian) { Data($0) } }
func text(_ s: String) -> Data { Data(s.utf8) }
func image(_ width: Int, _ format: String = "public.jpeg") -> Data {
    let g = CGContext(data: nil, width: width, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let data = CFDataCreateMutable(nil, 0)!
    let dest = CGImageDestinationCreateWithData(data, format as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, g.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
    return data as Data
}
func sync(_ n: Int) -> Data { Data([21,14,7,0].map { UInt8((n >> $0) & 127) }) }
func id3(_ picture: Data, _ version: UInt8) -> Data {
    let data = Data([0]) + text("image/jpeg") + Data([0,3,0]) + picture
    let size = version == 4 ? sync(data.count) : be(UInt32(data.count))
    let frame = text("APIC") + size + Data([0,0]) + data
    return text("ID3") + Data([version, 0, 0]) + sync(frame.count) + frame
}
func chunk(_ key: String, _ content: Data) -> Data {
    text(key) + le(UInt32(content.count)) + content + Data(repeating: 0, count: content.count % 2)
}
func wave(_ tag: Data? = nil) -> Data {
    let fmt = Data([1,0,2,0]) + le(UInt32(44100)) + le(UInt32(176400)) + Data([4,0,16,0])
    var data = text("WAVE") + chunk("fmt ", fmt) + chunk("data", Data(repeating: 0, count: 44100*4))
    if let tag { data += chunk("id3 ", tag) }
    return chunk("RIFF", data)
}
func inspectTags() throws {
    let jpeg = image(23)
    let d = temp.appendingPathComponent("t.dsf")
    let w = temp.appendingPathComponent("t.wav")
    let f = temp.appendingPathComponent("t.dff")
    let header = text("DSD ") + Data(repeating: 0, count: 16) + le(UInt64(92)) + Data(repeating: 0, count: 64)
    try (header + id3(jpeg, 4)).write(to: d)
    try wave(id3(jpeg, 3)).write(to: w)
    let body = id3(jpeg, 3)
    let riff = text("FRM8") + be(UInt64(body.count + 16)) + text("DSD ") + text("ID3 ") + be(UInt64(body.count))
    try (riff + body).write(to: f)
    for path in [d, w, f] { precondition(TrackParser.embedded(path) == jpeg) }
    try (header + id3(jpeg, 4).dropLast()).write(to: d)
    precondition(TrackParser.embedded(d) == nil)
    try (text("DSD ") + Data(repeating: 255, count: 24)).write(to: d)
    precondition(TrackParser.embedded(d) == nil)
}
func incrementalScans() throws {
    let state = temp.appendingPathComponent("refresh")
    let music = state.appendingPathComponent("Music")
    let artist = music.appendingPathComponent("Artist")
    let album = artist.appendingPathComponent("专辑 #1")
    let other = artist.appendingPathComponent("Other")
    try mkdir(album)
    try mkdir(other)
    let first = album.appendingPathComponent("01.wav")
    let second = album.appendingPathComponent("02.wav")
    let unchanged = other.appendingPathComponent("03.wav")
    try wave().write(to: first)
    try wave().write(to: unchanged)
    let index = LibraryIndex()
    index.open(state)
    @discardableResult func scan(_ checked: Int, _ total: Int, mode: LibraryScanMode = .incremental) -> ScanJob {
        let job = ScanJob(index, mode: mode) { _,_ in }
        job.run([music.path])
        precondition(job.missing.isEmpty && job.checkedFiles == checked && index.files.count == total)
        return job
    }
    scan(2, 2) // Cold start without a directory cache.
    scan(0, 2)
    // Neither ancestor changes when a song appears in an existing album.
    try wave().write(to: second)
    scan(2, 3)
    precondition(index.files[second.path] != nil && index.files[unchanged.path] != nil)
    try fm.removeItem(at: first)
    scan(1, 2)
    precondition(index.files[first.path] == nil)
    let old = index.files[second.path]!.version
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 12345)], ofItemAtPath: second.path)
    scan(0, 2)
    precondition(index.files[second.path]!.version == old)
    scan(2, 2, mode: .full)
    precondition(index.files[second.path]!.version != old)
    scan(0, 2)

    // A failed first read must not hide a download completed in place.
    let extra = artist.appendingPathComponent("New")
    let download = extra.appendingPathComponent("04.wav")
    try mkdir(extra)
    try Data().write(to: download)
    precondition(scan(1, 2).failures == [download.path])
    try wave().write(to: download)
    scan(1, 3)
    let moved = artist.appendingPathComponent("Renamed")
    try fm.moveItem(at: extra, to: moved)
    scan(1, 3)
    precondition(index.files[download.path] == nil && index.folders[extra.path] == nil)
    try fm.removeItem(at: moved)
    scan(0, 2)
    precondition(Set(index.files.keys) == [second.path, unchanged.path])

    // A stale parent timestamp must never allow a cached child to lead
    // outside the selected tree after replacement with a directory symlink.
    let stamp = Date(timeIntervalSince1970: 12345)
    try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: artist.path)
    scan(0, 2)
    let outside = state.appendingPathComponent("Outside")
    try mkdir(outside)
    try wave().write(to: outside.appendingPathComponent("outside.wav"))
    try fm.removeItem(at: other)
    try fm.createSymbolicLink(at: other, withDestinationURL: outside)
    try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: artist.path)
    let replaced = ScanJob(index, mode: .incremental) { _,_ in }
    replaced.run([music.path])
    precondition(replaced.checkedFiles == 0 && Set(index.files.keys) == [second.path, unchanged.path])

    // A cancelled walk must not prune unvisited entries.
    let cancelled = ScanJob(index, mode: .incremental) { _,_ in }
    cancelled.cancel()
    cancelled.run([music.path])
    precondition(index.files.count == 2)
}
func exercise() throws {
    try inspectTags()
    try incrementalScans()
    let cover = root.appendingPathComponent("cover.jpg")
    let cd1 = root.appendingPathComponent("CD1")
    let cd2 = root.appendingPathComponent("CD2")
    for (n, d) in [cd1, cd2].enumerated() {
        try mkdir(d)
        try wave().write(to: d.appendingPathComponent("01.wav"))
        let cue = "TITLE \"两岸与潮声 CD\(n+1)\"\nFILE \"01.wav\" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00\n"
        try text(cue).write(to: d.appendingPathComponent("tracks.cue"))
    }
    try image(31).write(to: cover)
    try image(22).write(to: cd2.appendingPathComponent("folder.jpg"))
    let index = LibraryIndex()
    index.open(temp)
    let scan = ScanJob(index) { _,_ in }
    scan.run([root.path])
    let songs = index.snapshot().sorted { $0.disc < $1.disc }
    precondition(songs.count == 2 && songs.map(\.disc) == [1,2])
    let a = songs[0], b = songs[1]
    precondition(a.albumID == b.albumID && a.album == "两岸与潮声")
    precondition(a.id != b.id && a.id == a.path + "#cue:1" && a.number == 1)
    precondition(a.artworkID != b.artworkID && a.albumCoverTrack.artworkID == b.albumCoverTrack.artworkID)
    let cache = LibraryArtwork(directory: temp)
    func width(_ track: Track, from: URL = root, via: LibraryArtwork = cache, localOnly: Bool = false) -> Int? {
        var done = false
        var answer: Int?
        via.get(track, localOnly: localOnly, roots: [from.path]) { im in
            if let im { answer = Int(im.size.width) }
            done = true
        }
        let until = Date(timeIntervalSinceNow: 4)
        while !done && Date() < until { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        withExtendedLifetime(via) {}
        precondition(done)
        return answer
    }
    let scoped = LibraryArtwork(directory: temp.appendingPathComponent("private"))
    precondition(width(a, from: cd1, via: scoped) == nil)
    precondition(width(a) == 31 && width(b) == 22 && width(b.albumCoverTrack) == 31)
    try image(39, "public.png").write(to: cover, options: .atomic)
    let refresh = ScanJob(index, mode: .incremental) { _,_ in }
    refresh.run([root.path])
    precondition(refresh.checkedFiles == 2) // Both discs inherit the changed parent cover.
    cache.clear(refresh.invalidated)
    precondition(width(a) == 39 && width(b) == 22 && width(b.albumCoverTrack) == 39)
    try fm.removeItem(at: cover)
    try fm.createSymbolicLink(at: cover, withDestinationURL: cd2.appendingPathComponent("folder.jpg"))
    let symlink = ScanJob(index) { _,_ in }
    symlink.run([root.path])
    cache.clear(symlink.invalidated)
    precondition(width(a) == nil)
    // Legacy tags normalize even without a mounted disc.
    for (i,t) in songs.enumerated() {
        var old = t
        old.album += " (Disc \(i+1))"
        old.albumID = old.path + old.album
        old.setArtwork = nil
        let digest = SHA256.hash(data: Data(old.albumID.utf8)).map { String(format: "%02x", $0) }.joined()
        let previous = temp.appendingPathComponent("old/Artwork")
        try fm.createDirectory(at: previous, withIntermediateDirectories: true)
        try image(47+i).write(to: previous.appendingPathComponent(digest + ".jpg"))
        index.save(old.path, IndexEntry(version: "legacy", tracks: [old]))
    }
    index.flush()
    try fm.removeItem(at: root)
    let restored = LibraryIndex()
    restored.open(temp)
    let loaded = restored.snapshot()
    precondition(loaded.count == 2 && loaded.allSatisfy { $0.albumID == a.albumID })
    let migrated = LibraryArtwork(directory: temp.appendingPathComponent("old"))
    let first = loaded.first { $0.disc == 1 }!, second = loaded.first { $0.disc == 2 }!
    precondition(width(first.albumCoverTrack, via: migrated, localOnly: true) == 47)
    precondition(width(first, via: migrated, localOnly: true) == 47)
    precondition(width(second, via: migrated, localOnly: true) == 48)
    migrated.retryMissing()
    precondition(migrated.cached(first) == nil && migrated.cached(first.albumCoverTrack) == nil)
    precondition(width(first, via: migrated) == nil)
    var version = [a]
    version[0].album = "两岸与潮声 [Remaster] CD1"
    version[0].setArtwork = nil
    TrackParser.organizeDiscs(&version)
    precondition(version[0].album != a.album && version[0].albumID != a.albumID)
}
try exercise()
print("Album tests passed: incremental and full scans, CUE, multi-disc grouping, legacy cache, shared and per-disc artwork, scopes, symlinks and WAV/DSF/DFF APIC.")
