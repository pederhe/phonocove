import AppKit
import AudioToolbox
import CryptoKit
import ImageIO
import SQLite3

// Public-facing path is the original URL's path, never a copy. A CUE virtual
// track has a stable additional track number so it can be liked independently.
struct Track: Codable {
    var path: String
    var title: String
    var artist: String
    var album: String
    var format: String
    var rate: Double
    var bits: Int
    var duration: Double
    var start: Double
    var number: Int
    var added: Double
    var id: String
    var albumID: String
    var albumArtist: String
    var disc: Int
    var year: Int
    var editionYear: Int?
    var fields: [String: String]?
    var stamp: String?
    var suggestedYear: Int? {
        let folder = (albumID.components(separatedBy: "\u{1f}")[0] as NSString).lastPathComponent
        guard folder.count > 4, let y = Int(folder.prefix(4)), (1800...2099).contains(y),
              " -–—._".contains(folder.dropFirst(4).first!) else { return nil }
        return y
    }
    // nil for a normal album, false for a disc, true only in an album-wall
    // request. Old JSON rows omit this field. Album grouping and audio IDs
    // stay independent of the cover used by the current view.
    fileprivate var setArtwork: Bool?
    // Old local thumbnails are keyed by the original disc's albumID.
    fileprivate var priorArtworkID: String?
    var artworkID: String {
        guard let setArtwork else { return albumID }
        return albumID + "\u{1e}" + (setArtwork ? "set" : "disc\(disc)")
    }
    var albumCoverTrack: Track {
        guard setArtwork != nil else { return self }
        var copy = self
        copy.setArtwork = true
        return copy
    }

    init(
        path: String, title: String, artist: String, album: String, format: String, rate: Double, bits: Int,
        duration: Double,
        start: Double = 0, number: Int = 0, added: Double = Date().timeIntervalSince1970, id: String = "",
        albumID: String = "", albumArtist: String = "", disc: Int = 1, year: Int = 0
    ) {
        self.path = path
        self.title = title
        self.artist = artist
        self.album = album
        self.format = format
        self.rate = rate
        self.bits = bits
        self.duration = duration
        self.start = start
        self.number = number
        self.added = added
        self.id = id.isEmpty ? path : id
        self.albumID = albumID.isEmpty ? (path as NSString).deletingLastPathComponent + "\u{1f}" + album : albumID
        self.albumArtist = albumArtist.isEmpty ? artist : albumArtist
        self.disc = disc
        self.year = year
    }
}

private struct IndexEntry {
    var version: String
    var tracks: [Track]
}

enum LibraryScanMode {
    case incremental, full
}

// The startup scan builds this in memory. Only the direct contents of a
// directory can be reused: changes farther down need their own timestamp check.
private struct ScannedFolder {
    let modified: Date
    let shared: String
    let children: [(name: String, shared: String)]
    let audio: [String]
}

private struct LibraryOptions: Codable {
    var roots = [String]()
    var hidden = Set<String>()
    var network: NASOptions?
    func contains(_ path: String) -> Bool {
        roots.contains { $0 == path || path.hasPrefix($0 == "/" ? "/" : $0 + "/") }
    }
}

// Only accessed from a serial utility queue. Local state is independent of
// the availability of a mounted network volume.
private final class LibraryIndex {
    private var db: OpaquePointer?
    private var upsert: OpaquePointer?
    private var drop: OpaquePointer?
    private let coder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    var files: [String: IndexEntry] = [:]
    var folders: [String: ScannedFolder] = [:]
    var warning = false
    var touched = false
    private var lastSnapshot: [Track]?

    func open(_ directory: URL) {
        let path = directory.appendingPathComponent("tracks.sqlite").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else {
            warning = true
            return
        }
        exec(
            "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-1200; CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, stamp TEXT, rows BLOB NOT NULL);"
        )
        var query: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT path,stamp,rows FROM files ORDER BY rowid", -1, &query, nil) == SQLITE_OK {
            while sqlite3_step(query) == SQLITE_ROW {
                autoreleasepool {
                    guard let name = sqlite3_column_text(query, 0), let stamp = sqlite3_column_text(query, 1),
                        let raw = sqlite3_column_blob(query, 2)
                    else { return }
                    let data = Data(
                        bytesNoCopy: UnsafeMutableRawPointer(mutating: raw), count: Int(sqlite3_column_bytes(query, 2)),
                        deallocator: .none)
                    if var value = try? decoder.decode([Track].self, from: data) {
                        // Group existing 1.2 entries while offline, with no new audio I/O.
                        TrackParser.organizeDiscs(&value, fromIndex: true)
                        files[String(cString: name)] = IndexEntry(version: String(cString: stamp), tracks: value)
                    }
                }
            }
        } else {
            warning = true
        }
        sqlite3_finalize(query)
        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO files VALUES(?,?,?)", -1, &upsert, nil) != SQLITE_OK
            || sqlite3_prepare_v2(db, "DELETE FROM files WHERE path=?", -1, &drop, nil) != SQLITE_OK
        {
            warning = true
        }
    }
    func exec(_ sql: String) {
        if db == nil || sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { warning = true }
    }
    func save(_ key: String, _ entry: IndexEntry?) {
        lastSnapshot = nil
        files[key] = entry
        if !touched {
            exec("BEGIN")
            touched = true
        }
        guard let statement = entry == nil ? drop : upsert else {
            warning = true
            return
        }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        sqlite3_bind_text(statement, 1, key, -1, transient)
        if let entry {
            sqlite3_bind_text(statement, 2, entry.version, -1, transient)
            guard let data = try? coder.encode(entry.tracks) else {
                warning = true
                return
            }
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32(data.count), transient) }
        }
        if sqlite3_step(statement) != SQLITE_DONE { warning = true }
    }
    func flush() {
        if touched {
            exec("COMMIT")
            touched = false
        }
    }
    func snapshot() -> [Track] {
        if let lastSnapshot { return lastSnapshot }
        var rows = [Track]()
        rows.reserveCapacity(files.count)
        for item in files.values { rows.append(contentsOf: item.tracks) }
        rows.sort {
            if $0.added != $1.added { return $0.added > $1.added }
            return $0.path == $1.path ? $0.number < $1.number : $0.path < $1.path
        }
        lastSnapshot = rows
        return rows
    }
    deinit {
        sqlite3_finalize(upsert)
        sqlite3_finalize(drop)
        sqlite3_close_v2(db)
    }
}

private enum TrackParser {
    static let audioExtensions: Set<String> = [
        "flac", "m4a", "mp3", "wav", "wave", "aif", "aiff", "aifc", "aac", "caf", "ape", "dsf", "dff", "alac",
    ]
    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]
    static let namedArt = ["cover", "folder", "front", "album", "albumart", "artwork", "封面", "专辑封面"]
    static let timeExp = try! NSRegularExpression(pattern: #"^([0-9]+):([0-9]{1,2}):([0-9]{1,2})"#)
    static let fileNumber = try! NSRegularExpression(pattern: #"^([0-9]{1,3})(?:[\s._、-]+)(.+)$"#)
    static let discName = try! NSRegularExpression(pattern: #"(?i)^(?:cd|disc|disk)[\s_-]*([0-9]{1,3})$"#)
    private static let discSuffix = try! NSRegularExpression(
        pattern: #"(?i)^(.+?)(?:[\s._:·–—-]+|[\s._:·–—-]*[\[(（【])\s*(?:cd|disc|disk)[\s_-]*([0-9]{1,3})\s*[\])）】]?$"#)
    static func discFolder(_ name: String) -> Int? {
        guard (3...16).contains(name.utf8.count), name.last?.isNumber == true,
            let raw = match(discName, name)?.first, let n = Int(raw), n > 0 else { return nil }
        return n
    }
    static func organizeDiscs(_ tracks: inout [Track], fromIndex: Bool = false) {
        guard tracks.first?.setArtwork == nil, let path = tracks.first?.path, let slash = path.lastIndex(of: "/") else { return }
        let folder = path[..<slash]
        guard folder.last?.isNumber == true, let base = folder.lastIndex(of: "/"),
            let n = discFolder(String(folder[folder.index(after: base)...])) else { return }
        let albumRoot = String(folder[..<base])
        for i in tracks.indices {
            // A CD folder is stronger evidence than a stale 1/1 disc tag.
            // Strip only the matching disc suffix, never an edition/remaster label.
            if fromIndex { tracks[i].priorArtworkID = tracks[i].albumID }
            let name = tracks[i].album
            if let parts = match(discSuffix, name), Int(parts[1]) == n, !clean(parts[0]).isEmpty {
                tracks[i].album = clean(parts[0])
            }
            tracks[i].albumID = albumRoot + "\u{1f}" + tracks[i].album
            tracks[i].disc = n
            tracks[i].setArtwork = false
        }
    }
    static func match(_ re: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
    }
    static func clean(_ s: String) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).prefix(768))
    }

    private struct Metadata {
        var format: String = ""
        var rate: Double = 0
        var duration: Double = 0
        var bits: Int = 0
        var tag: [String: String] = [:]
        mutating func add(_ key: String, _ value: Any) {
            let k = key.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: "")
            guard
                [
                    "track", "tracknumber", "title", "artist", "album", "albumartist", "year", "date", "disc", "discnumber",
                    "recordeddate", "originaldate", "originalyear", "genre", "language", "composer", "lyricist",
                    "producer", "arranger", "label", "catalognumber", "country", "media", "copyright", "comment",
                    "replaygaintrackgain", "replaygainalbumgain", "replaygaintrackpeak", "replaygainalbumpeak",
                ].contains(k)
            else { return }
            let s = TrackParser.clean(String(describing: value))
            if !s.isEmpty { tag[k] = s }
        }
        func int(_ keys: [String]) -> Int {
            for k in keys {
                if let s = tag[k], let n = Int(s.prefix(while: { $0.isNumber }).prefix(5)) { return n }
            }
            return 0
        }
    }

    // Read only the FLAC metadata blocks, avoiding audio frames and large
    // embedded pictures during first indexing over Wi-Fi.
    private static func flac(_ url: URL, readingCover: Bool) -> (Metadata?, Data?) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return (nil, nil) }
        defer { try? file.close() }
        func read(_ n: Int) -> Data? {
            guard let d = try? file.read(upToCount: n), d.count == n else { return nil }
            return d
        }
        guard read(4) == Data("fLaC".utf8) else { return (nil, nil) }
        var info: Metadata?
        var offset: UInt64 = 4
        for _ in 0..<128 {
            guard let header = read(4) else { break }
            let count = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            offset += UInt64(4 + count)
            guard offset <= 128 * 1024 * 1024 else { break }
            switch header[0] & 127 {
            case 0 where !readingCover && count == 34:
                guard let b = read(count) else { return (nil, nil) }
                let sr = Int(b[10]) * 4096 + Int(b[11]) * 16 + Int(b[12] >> 4)
                let depth = Int(b[12] & 1) * 16 + Int(b[13] >> 4) + 1
                var samples = Int64(b[13] & 15)
                for i in 14..<18 { samples = samples * 256 + Int64(b[i]) }
                guard sr > 0 && samples > 0 else { return (nil, nil) }
                info = Metadata(format: "FLAC", rate: Double(sr), duration: Double(samples) / Double(sr), bits: depth)
            case 4 where !readingCover && count > 8 && count <= 2 * 1024 * 1024:
                guard let block = read(count) else { break }
                var i = 0
                func word() -> Int? {
                    guard i + 4 <= count else { return nil }
                    var n = 0
                    for p in (i..<(i + 4)).reversed() { n = n * 256 + Int(block[p]) }
                    i += 4
                    return n
                }
                guard let skip = word() else { break }
                i += skip
                guard let total = word() else { break }
                for _ in 0..<min(total, 8192) {
                    guard let size = word(), i + size <= count else { break }
                    defer { i += size }
                    guard size < 16384, let value = String(data: block[i..<(i + size)], encoding: .utf8),
                        let eq = value.firstIndex(of: "=")
                    else { continue }
                    info?.add(String(value[..<eq]), String(value[value.index(after: eq)...]))
                }
            case 6 where readingCover && count > 32:
                guard let block = read(count) else { break }
                var i = 4
                func skipPart() -> Int? {
                    guard i + 4 <= count else { return nil }
                    var n = 0
                    for _ in 0..<4 {
                        n = n * 256 + Int(block[i])
                        i += 1
                    }
                    return n
                }
                guard let m = skipPart() else { break }
                i += m
                guard let desc = skipPart() else { break }
                i += desc + 16
                guard let n = skipPart(), n > 0, i + n <= count else { break }
                return (info, block.subdata(in: i..<(i + n)))
            default: break
            }
            if header[0] & 128 != 0 { break }
            do { try file.seek(toOffset: offset) } catch { break }
        }
        return (info, nil)
    }

    private static func systemMetadata(_ url: URL) -> Metadata? {
        var ref: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &ref) == noErr, let f = ref else { return nil }
        defer { ExtAudioFileDispose(f) }
        var fmt = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: fmt))
        guard ExtAudioFileGetProperty(f, kExtAudioFileProperty_FileDataFormat, &size, &fmt) == noErr, fmt.mSampleRate > 0
        else { return nil }
        var frames: Int64 = 0
        size = 8
        ExtAudioFileGetProperty(f, kExtAudioFileProperty_FileLengthFrames, &size, &frames)
        var meta = Metadata(
            format: url.pathExtension.uppercased(), rate: fmt.mSampleRate, duration: Double(frames) / fmt.mSampleRate,
            bits: Int(fmt.mBitsPerChannel))
        switch fmt.mFormatID {
        case kAudioFormatAppleLossless: meta.format = "ALAC"
        case kAudioFormatFLAC: meta.format = "FLAC"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: meta.format = "AAC"
        case kAudioFormatMPEGLayer3: meta.format = "MP3"
        default:
            if meta.format == "AIF" || meta.format == "AIFC" { meta.format = "AIFF" }
            if meta.format == "WAVE" { meta.format = "WAV" }
        }
        var file: AudioFileID?
        size = UInt32(MemoryLayout.size(ofValue: file))
        if ExtAudioFileGetProperty(f, kExtAudioFileProperty_AudioFile, &size, &file) == noErr, let af = file {
            var depth: Int32 = 0
            size = 4
            if AudioFileGetProperty(af, kAudioFilePropertySourceBitDepth, &size, &depth) == 0 && depth != 0
                && !["MP3", "AAC"].contains(meta.format)
            {
                meta.bits = abs(Int(depth))
            }
            var raw: Unmanaged<CFDictionary>?
            size = UInt32(MemoryLayout.size(ofValue: raw))
            if AudioFileGetProperty(af, kAudioFilePropertyInfoDictionary, &size, &raw) == 0,
                let dict = raw?.takeRetainedValue() as? [String: Any]
            {
                for (k, v) in dict { meta.add(k, v) }
                if meta.duration <= 0, let d = dict["approximate duration in seconds"] as? NSNumber {
                    meta.duration = d.doubleValue
                }
            }
        }
        return meta
    }

    private static func probe(_ url: URL) -> Metadata? {
        let exe =
            Bundle.main.url(forAuxiliaryExecutable: "ffprobe")
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffprobe")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else { return nil }
        let p = Process()
        let pipe = Pipe()
        p.executableURL = exe
        p.arguments = [
            "-v", "error", "-protocol_whitelist", "file", "-select_streams", "a:0", "-show_entries",
            "stream=codec_name,sample_rate,duration,bits_per_sample,bits_per_raw_sample:format=duration:format_tags=album,title,artist,album_artist,date,year,track,disc,originaldate,genre,language,composer,lyricist,producer,arranger,label,catalognumber,country,media,replaygain_track_gain,replaygain_album_gain,replaygain_track_peak,replaygain_album_peak",
            "-of", "json", url.path,
        ]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak p] in
            if p?.isRunning == true { p?.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let stream = (root["streams"] as? [[String: Any]])?.first, let fields = root["format"] as? [String: Any]
        else { return nil }
        func num(_ v: Any?) -> Double { Double(String(describing: v ?? 0)) ?? 0 }
        var m = Metadata(
            format: url.pathExtension.uppercased(), rate: num(stream["sample_rate"]), duration: num(fields["duration"]))
        if m.duration <= 0 { m.duration = num(stream["duration"]) }
        m.bits = Int(max(num(stream["bits_per_raw_sample"]), num(stream["bits_per_sample"])))
        if (stream["codec_name"] as? String ?? "").hasPrefix("dsd"), m.rate.isFinite && m.rate < 1e8 {
            m.rate *= 8
            m.bits = 1
            m.format = "DSD\(Int((m.rate/44100).rounded()))"
        }
        for (k, v) in fields["tags"] as? [String: Any] ?? [:] { m.add(k, v) }
        return m
    }

    static func parse(_ url: URL, added: Double) -> Track? {
        let ext = url.pathExtension.lowercased()
        let info: Metadata?
        if ["ape", "dsf", "dff"].contains(ext) {
            info = probe(url)
        } else if ext == "flac" {
            info = flac(url, readingCover: false).0 ?? systemMetadata(url)
        } else {
            info = systemMetadata(url)
        }
        guard let meta = info, meta.duration.isFinite, meta.duration > 0, meta.rate.isFinite, meta.rate > 0 else {
            return nil
        }
        var name = url.deletingPathExtension().lastPathComponent
        var number = meta.int(["tracknumber", "track"])
        if let m = match(fileNumber, name) {
            if number == 0 { number = Int(m[0]) ?? 0 }
            name = m[1]
        }
        var guess: String?
        if let dash = name.range(of: " - ") {
            guess = clean(String(name[..<dash.lowerBound]))
            name = clean(String(name[dash.upperBound...]))
        }
        var folder = url.deletingLastPathComponent()
        var disc = meta.int(["discnumber", "disc"])
        if let n = discFolder(folder.lastPathComponent) {
            disc = n
            folder = folder.deletingLastPathComponent()
        }
        let album = meta.tag["album"] ?? folder.lastPathComponent
        let artist = meta.tag["artist"] ?? meta.tag["albumartist"] ?? guess ?? "未知艺人"
        var item = Track(
            path: url.path, title: meta.tag["title"] ?? name, artist: artist, album: album, format: meta.format,
            rate: meta.rate, bits: meta.bits, duration: meta.duration, number: number, added: added,
            albumID: folder.path + "\u{1f}" + album, albumArtist: meta.tag["albumartist"] ?? artist, disc: max(disc, 1),
            year: meta.int(["originaldate", "originalyear", "year", "date", "recordeddate"]))
        item.editionYear = meta.int(["year", "date"])
        let tags = meta.tag.filter { !["title", "artist", "album", "albumartist", "track", "tracknumber", "date", "year", "disc", "discnumber"].contains($0.key) }
        if !tags.isEmpty { item.fields = tags }
        return item
    }

    static func embedded(_ url: URL) -> Data? {
        let ext = url.pathExtension.lowercased()
        if ext == "flac", let d = flac(url, readingCover: true).1 { return d }
        if ext == "dsf" || ext == "dff" { return AttachedPicture.load(url, ext: ext) }
        if ext == "wav" || ext == "wave", let d = AttachedPicture.load(url, ext: ext) { return d }
        var f: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &f) == noErr, let af = f else { return nil }
        defer { AudioFileClose(af) }
        var artwork: Unmanaged<CFData>?
        var n = UInt32(MemoryLayout.size(ofValue: artwork))
        guard AudioFileGetProperty(af, kAudioFilePropertyAlbumArtwork, &n, &artwork) == 0 else { return nil }
        return artwork?.takeRetainedValue() as Data?
    }

    struct Cue {
        var number: Int
        var title: String = ""
        var artist: String = ""
        var album: String = ""
        var albumArtist: String = ""
        var start: Double = -1
    }
    static func cues(_ url: URL, audio: [URL]) -> [String: [Cue]] {
        guard let f = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? f.close() }
        guard let data = try? f.read(upToCount: 2_097_153), data.count <= 2_097_152 else { return [:] }
        let gb = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            text =
                String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb)
                ?? String(data: data, encoding: .isoLatin1)
        }
        guard let s = text else { return [:] }
        var current: String?
        var result = [String: [Cue]]()
        var title = ""
        var artist = ""
        var part: Cue?
        func commit() {
            if let path = current, let item = part, item.start >= 0 {
                result[path, default: []].append(item)
            }
            part = nil
        }
        func quoted(_ s: String) -> String {
            let text = clean(s)
            if text.first == "\"", let stop = text.dropFirst().lastIndex(of: "\"") {
                return clean(String(text[text.index(after: text.startIndex)..<stop]))
            }
            return text
        }
        let cleanSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        for line in s.components(separatedBy: .newlines) {
            let trim = line.trimmingCharacters(in: cleanSet)
            guard let space = trim.firstIndex(where: { $0.isWhitespace }) else { continue }
            let cmd = trim[..<space].uppercased()
            let arg = String(trim[space...]).trimmingCharacters(in: .whitespaces)
            switch cmd {
            case "FILE":
                commit()
                var name = quoted(arg)
                if !arg.hasPrefix("\""), let k = name.lastIndex(where: { $0.isWhitespace }) {
                    name = clean(String(name[..<k]))
                }
                // Never resolve paths supplied by a CUE outside the selected directory.
                name = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
                let base = (name as NSString).deletingPathExtension
                let match =
                    audio.first(where: { $0.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame })
                    ?? audio.first(where: {
                        $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(base) == .orderedSame
                    })
                current = match?.path
            case "TRACK":
                commit()
                if let n = Int(arg.prefix(while: { $0.isNumber })), (1...9999).contains(n),
                    arg.uppercased().contains("AUDIO")
                {
                    part = Cue(number: n, artist: artist, album: title, albumArtist: artist)
                }
            case "TITLE": if part == nil { title = quoted(arg) } else { part?.title = quoted(arg) }
            case "PERFORMER": if part == nil { artist = quoted(arg) } else { part?.artist = quoted(arg) }
            case "INDEX":
                let fields = arg.split(whereSeparator: { $0.isWhitespace })
                guard fields.count == 2, Int(fields[0]) == 1, let nums = match(timeExp, String(fields[1])),
                    let m = Double(nums[0]), m.isFinite, let sec = Double(nums[1]), sec < 60, let ff = Double(nums[2]),
                    ff < 75
                else { continue }
                part?.start = m * 60 + sec + ff / 75
            default: break
            }
        }
        commit()
        return result
    }
    static func split(_ track: Track, cues: [Cue]) -> [Track] {
        guard !cues.isEmpty, Set(cues.map(\.number)).count == cues.count else { return [track] }
        var out = [Track]()
        for i in cues.indices {
            let cue = cues[i]
            let end = (i + 1 < cues.count) ? cues[i + 1].start : track.duration
            guard end > cue.start, cue.start >= 0, cue.start < track.duration else { return [track] }
            var t = track
            t.number = cue.number
            t.duration = end - cue.start
            t.start = cue.start
            t.id = t.path + "#cue:\(cue.number)"
            if !cue.title.isEmpty {
                t.title = cue.title
            } else if cues.count > 1 {
                t.title = "\(track.title) · \(cue.number)"
            }
            if !cue.albumArtist.isEmpty { t.albumArtist = cue.albumArtist }
            if !cue.artist.isEmpty { t.artist = cue.artist }
            if !cue.album.isEmpty {
                t.album = cue.album
                t.albumID = (t.path as NSString).deletingLastPathComponent + "\u{1f}" + cue.album
            }
            out.append(t)
        }
        return out
    }
}

// AudioFile does not expose artwork for DSD or some RIFF/ID3 files.
// Follow metadata offsets only and never read a URL stored in a picture tag.
private enum AttachedPicture {
    static func load(_ url: URL, ext: String) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        func read(_ offset: UInt64, _ length: Int) -> Data? {
            guard offset <= size, UInt64(length) <= size - offset,
                (try? file.seek(toOffset: offset)) != nil,
                let d = try? file.read(upToCount: length), d.count == length else { return nil }
            return d
        }
        func tag(_ offset: UInt64, _ length: UInt64) -> Data? {
            guard length >= 10, let h = read(offset, 10), h.starts(with: "ID3".utf8),
                h[3] == 3 || h[3] == 4, h[5] & 0xc0 == 0,
                let n = number(h, at: 6, syncSafe: true), n > 10, n <= 32 * 1024 * 1024,
                UInt64(n) <= length - 10, let frames = read(offset + 10, n) else { return nil }
            return picture(frames, version: h[3])
        }
        if ext == "dsf" {
            guard let h = read(0, 28), h.starts(with: "DSD ".utf8) else { return nil }
            let offset = UInt64(littleEndian: h.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt64.self) })
            guard offset >= 92, offset < size else { return nil }
            return tag(offset, size - offset)
        }
        let dff = ext == "dff"
        guard let h = read(0, dff ? 16 : 12), h.starts(with: (dff ? "FRM8" : "RIFF").utf8),
            h.suffix(4).elementsEqual((dff ? "DSD " : "WAVE").utf8) else { return nil }
        var pos = UInt64(h.count)
        for _ in 0..<128 {
            guard let header = read(pos, dff ? 12 : 8) else { return nil }
            let length: UInt64 = header.withUnsafeBytes {
                dff ? UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self))
                    : UInt64(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
            }
            pos += UInt64(header.count)
            guard length <= size - pos else { return nil }
            if header.starts(with: "id3 ".utf8) || header.starts(with: "ID3 ".utf8) { return tag(pos, length) }
            pos += length + length % 2
            if pos >= size { break }
        }
        return nil
    }
    private static func number(_ d: Data, at index: Int, syncSafe: Bool) -> Int? {
        var n = 0
        for byte in d[index..<(index + 4)] {
            if syncSafe && byte >= 128 { return nil }
            n = n * (syncSafe ? 128 : 256) + Int(byte)
        }
        return n
    }
    private static func picture(_ d: Data, version: UInt8) -> Data? {
        var p = 0
        var alternate: Range<Int>?
        for _ in 0..<4096 {
            guard p + 10 <= d.count, d[p] != 0,
                let n = number(d, at: p + 4, syncSafe: version == 4), n > 0, n <= d.count - p - 10 else { break }
            let start = p + 10, end = start + n
            defer { p = end }
            guard d[p..<(p + 4)].elementsEqual("APIC".utf8), d[p + 9] == 0, n > 6, d[start] <= 3,
                let mimeEnd = d[(start + 1)..<end].firstIndex(of: 0), mimeEnd + 2 < end,
                !d[(start + 1)..<mimeEnd].elementsEqual("-->".utf8) else { continue }
            let utf16 = d[start] == 1 || d[start] == 2
            var i = mimeEnd + 2
            while i < end && (d[i] != 0 || (utf16 && (i + 1 >= end || d[i + 1] != 0))) {
                i += utf16 ? 2 : 1
            }
            i += utf16 ? 2 : 1
            guard i < end else { continue }
            if d[mimeEnd + 1] == 3 { return d.subdata(in: i..<end) }
            if alternate == nil { alternate = i..<end }
        }
        return alternate.map { d.subdata(in: $0) }
    }
}

private final class LibraryArtwork {
    private let folder: URL
    private let cache = NSCache<NSString, NSImage>()
    private var missing = [String: Date]()
    private var inFlight = [String: [(NSImage?) -> Void]]()
    private var pending = [(Track, Bool, [String])]()
    // Refresh may overlap a background thumbnail decode. Do not publish
    // a stale answer or serve yesterday's JPEG after an invalidation.
    private var retry = Set<String>()
    private var running = 0
    private let io = OperationQueue()
    init(directory: URL) {
        folder = directory.appendingPathComponent("Artwork", isDirectory: true)
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 72
        io.maxConcurrentOperationCount = 3
        io.qualityOfService = .utility
    }
    private static func thumbnail(_ source: CGImageSource?) -> CGImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
    private func keyURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(digest + ".jpg")
    }
    private static func read(_ url: URL) -> CGImage? {
        thumbnail(CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary))
    }
    func clear(_ keys: Set<String>) {
        for key in keys {
            cache.removeObject(forKey: key as NSString)
            missing[key] = nil
            if inFlight[key] != nil { retry.insert(key) }
        }
        guard !keys.isEmpty else { return }
        // Fence reads on this I/O queue only. No file removal on the UI thread.
        io.addBarrierBlock { [weak self] in
            guard let self else { return }
            for key in keys { try? FileManager.default.removeItem(at: self.keyURL(key)) }
        }
    }
    func retryMissing() {
        missing.removeAll()
        // Discard in-memory offline fallbacks when a source returns. New
        // covers stored on the share take precedence on the next request.
        cache.removeAllObjects()
    }
    private static func images(in directory: URL, roots: [String]) -> [URL] {
        guard roots.contains(where: { directory.path == $0 || directory.path.hasPrefix($0 == "/" ? "/" : $0 + "/") }),
            let properties = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
            properties.isDirectory == true, properties.isSymbolicLink == false else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return items.filter {
            guard TrackParser.pictureExtensions.contains($0.pathExtension.lowercased()),
                let properties = try? $0.resourceValues(forKeys: keys), let size = properties.fileSize,
                size > 0 && size <= 32 * 1024 * 1024 else { return false }
            return properties.isRegularFile == true && properties.isSymbolicLink == false
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private static func preferred(_ images: [URL], extra: [String] = []) -> CGImage? {
        for label in TrackParser.namedArt + extra {
            for item in images where item.deletingPathExtension().lastPathComponent.lowercased() == label {
                if let image = read(item) { return image }
            }
        }
        return nil
    }
    private func load(_ track: Track, localOnly: Bool, roots: [String]) -> CGImage? {
        let file = keyURL(track.artworkID)
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path), let image = Self.read(file) { return image }
        if localOnly {
            // No SMB operations and no new disk entries here. A set can
            // borrow its first disc's thumbnail, and a disc the set image.
            guard let set = track.setArtwork else { return nil }
            let other = track.albumID + "\u{1e}" + (set ? "disc\(track.disc)" : "set")
            let alternates = [track.priorArtworkID, other, track.albumID].compactMap { $0 }
            for previous in alternates {
                let local = keyURL(previous)
                if fm.fileExists(atPath: local.path), let image = Self.read(local) { return image }
            }
            return nil
        }
        let url = URL(fileURLWithPath: track.path, isDirectory: false)
        let parent = url.deletingLastPathComponent()
        guard let props = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
            props.isRegularFile == true, props.isSymbolicLink == false else { return nil }
        func sharedImage() -> CGImage? {
            guard track.setArtwork != nil, TrackParser.discFolder(parent.lastPathComponent) != nil else { return nil }
            let album = parent.deletingLastPathComponent()
            let images = Self.images(in: album, roots: roots)
            return Self.preferred(images, extra: [album.lastPathComponent.lowercased(), track.album.lowercased()])
        }
        // The album wall prefers the box cover. During playback the disc's
        // own cover or embedded image wins. Only CD folders can look up one level.
        var full = track.setArtwork == true ? sharedImage() : nil
        if full == nil {
            let images = Self.images(in: parent, roots: roots)
            full = Self.preferred(images, extra: [url.deletingPathExtension().lastPathComponent.lowercased(),
                                                 track.album.lowercased()])
            if full == nil, let data = TrackParser.embedded(url), data.count <= 32 * 1024 * 1024 {
                full = Self.thumbnail(
                    CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
            }
            if full == nil && track.setArtwork == false { full = sharedImage() }
            if full == nil, images.count == 1 { full = Self.read(images[0]) }
        }
        guard let image = full else { return nil }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = CFDataCreateMutable(nil, 0),
            let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        {
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(dest) { try? (data as Data).write(to: file, options: .atomic) }
        }
        return image
    }
    func cached(_ track: Track) -> NSImage? { cache.object(forKey: track.artworkID as NSString) }
    func get(_ track: Track, localOnly: Bool, roots: [String], completion: @escaping (NSImage?) -> Void) {
        let key = track.artworkID
        if let existing = cached(track) {
            DispatchQueue.main.async { completion(existing) }
            return
        }
        if let last = missing[key], Date().timeIntervalSince(last) < 90 {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            if let i = pending.firstIndex(where: { $0.0.artworkID == key }) {
                pending.remove(at: i)
                pending.append((track, localOnly, roots))
            }
            return
        }
        // Prefer the most recently requested covers while scrolling quickly.
        // Evict old *queued* requests rather than dropping the visible ones.
        if pending.count >= 64 {
            let old = pending.removeFirst()
            retry.remove(old.0.artworkID)
            let callbacks = inFlight.removeValue(forKey: old.0.artworkID) ?? []
            DispatchQueue.main.async { for callback in callbacks { callback(nil) } }
        }
        inFlight[key] = [completion]
        pending.append((track, localOnly, roots))
        startNext()
    }
    private func startNext() {
        guard running < 3, let (track, localOnly, roots) = pending.popLast() else { return }
        running += 1
        let key = track.artworkID
        io.addOperation { [weak self] in
            guard let self else { return }
            let image = autoreleasepool { self.load(track, localOnly: localOnly, roots: roots) }
            DispatchQueue.main.async {
                if self.retry.remove(key) != nil {
                    self.running -= 1
                    self.pending.append((track, localOnly, roots))
                    self.startNext()
                    return
                }
                let value = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                if let item = value, let image {
                    self.cache.setObject(item, forKey: key as NSString, cost: image.bytesPerRow * image.height)
                } else if !localOnly {
                    if self.missing.count > 2000 { self.missing.removeAll() }
                    self.missing[key] = Date()
                }
                self.running -= 1
                let callbacks = self.inFlight.removeValue(forKey: key) ?? []
                self.startNext()
                for callback in callbacks { callback(value) }
            }
        }
    }
}

// One run inspects siblings together so CUE references and cover sidecars are
// resolved without separate file-system walks for every audio file.
private final class ScanJob {
    private let index: LibraryIndex
    private let mode: LibraryScanMode
    private var completedFolders = [String: ScannedFolder]()
    private let progress: (Int, [Track]?) -> Void
    private let lock = NSLock()
    private var cancelled = false
    private var playing = false
    var stopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
    var lowImpact: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return playing
        }
        set {
            lock.lock()
            playing = newValue
            lock.unlock()
        }
    }
    var missing = Set<String>()
    var previouslyOffline = Set<String>()
    var invalidated = Set<String>()
    private(set) var skipped = 0
    private(set) var failures = [String]()
    private(set) var checkedFiles = 0
    private var dirty = 0
    private var lastUpdate = Date.timeIntervalSinceReferenceDate
    private let now = Date().timeIntervalSince1970
    private var seen = Set<String>()
    private var root = ""
    var network = NASOptions()
    private var verifyingVolume: String?
    private var mountLost = false
    private var lastCheck: TimeInterval = 0
    private func verifyMount() -> Bool {
        guard let volume = verifyingVolume else { return true }
        if mountLost { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastCheck > 1 {
            lastCheck = now
            if network.state(volume, in: NAS.mounts) != .online {
                mountLost = true
                missing.insert(root)
            }
        }
        return !mountLost
    }
    private let fm = FileManager.default
    private let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
    ]
    init(_ index: LibraryIndex, mode: LibraryScanMode = .full, progress: @escaping (Int, [Track]?) -> Void) {
        self.index = index
        self.mode = mode
        self.progress = progress
    }
    private func notify() {
        let t = Date.timeIntervalSinceReferenceDate
        let light = lowImpact
        guard t - lastUpdate > (light ? 4 : 1.4) || (!light && dirty > 0 && index.files.count < 160 && t - lastUpdate > 0.55)
        else { return }
        lastUpdate = t
        index.flush()
        progress(checkedFiles, dirty == 0 ? nil : index.snapshot())
        dirty = 0
    }
    private func stamp(_ file: URL) -> String? {
        guard let props = try? file.resourceValues(forKeys: keys), let size = props.fileSize,
            let changed = props.contentModificationDate
        else { return nil }
        return String(size) + "/" + String(changed.timeIntervalSince1970.bitPattern)
    }
    private func invalidate(_ tracks: [Track]) {
        for t in tracks {
            invalidated.insert(t.artworkID)
            invalidated.insert(t.albumCoverTrack.artworkID)
        }
    }
    private func inspect(_ url: URL, _ cue: [TrackParser.Cue], _ suffix: String, shared: String = "") {
        notify()
        guard !stopped, verifyMount() else { return }
        let path = url.path
        guard seen.insert(path).inserted else { return }
        checkedFiles += 1
        let old = index.files[path]
        guard let fileStamp = stamp(url) else {
            missing.insert(root)
            return
        }
        let audioStamp = "3/" + fileStamp + suffix
        let version = audioStamp + shared
        guard old?.version != version else { return }
        // A changed box cover does not warrant opening each audio file again.
        if let old, old.version.prefix(while: { $0 != ":" }) == audioStamp {
            invalidate(old.tracks)
            index.save(path, IndexEntry(version: version, tracks: old.tracks))
            return
        }
        if lowImpact {
            Thread.sleep(forTimeInterval: 0.03)
            if stopped { return }
        }
        guard var base = TrackParser.parse(url, added: old?.tracks.first?.added ?? now) else {
            skipped += 1
            failures.append(path)
            return
        }
        base.stamp = fileStamp
        var updated = TrackParser.split(base, cues: cue)
        TrackParser.organizeDiscs(&updated)
        if let old {
            invalidate(old.tracks)
            invalidate(updated)
        }
        index.save(path, IndexEntry(version: version, tracks: updated))
        dirty += 1
    }
    // Read only trees explicitly selected by the user. In particular never
    // traverse package contents, directory symlinks, or CUE path references.
    private func folder(_ dir: URL, shared: String) -> [(URL, String)] {
        guard verifyMount() else { return [] }
        let path = dir.path
        guard let info = try? dir.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey,
        ]), info.isDirectory == true, info.isSymbolicLink == false, info.isPackage != true
        else {
            missing.insert(root)
            return []
        }
        if mode == .incremental, !previouslyOffline.contains(root), let cached = index.folders[path],
            cached.modified == info.contentModificationDate, cached.shared == shared
        {
            completedFolders[path] = cached
            seen.formUnion(cached.audio)
            // Recreate child URLs so Foundation cannot return resource values
            // prefetched by an earlier scan. Never skip an entire subtree.
            return cached.children.map { (dir.appendingPathComponent($0.name, isDirectory: true), $0.shared) }
        }
        if lowImpact {
            Thread.sleep(forTimeInterval: 0.015)
            if stopped { return [] }
        }
        guard
            let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        else {
            missing.insert(root)
            return []
        }
        var dirs = [URL]()
        var audio = [URL]()
        var cues = [URL]()
        var related = [String]()
        // Preserve the selected root spelling even if Foundation expands /var to /private/var.
        let expanded = items.first.map { $0.deletingLastPathComponent().path != dir.path } ?? false
        for child in items {
            let item = expanded ? dir.appendingPathComponent(child.lastPathComponent, isDirectory: child.hasDirectoryPath) : child
            if stopped { return [] }
            guard let props = try? item.resourceValues(forKeys: keys) else {
                missing.insert(root)
                continue
            }
            if props.isSymbolicLink == true || props.isPackage == true { continue }
            if props.isDirectory == true {
                // Skip a shared trash folder only on an implicit walk of the
                // volume root. An explicitly chosen folder is always visited.
                if path == verifyingVolume, item.lastPathComponent == "#recycle" { continue }
                dirs.append(item)
                continue
            }
            guard props.isRegularFile == true else { continue }
            let ext = item.pathExtension.lowercased()
            if TrackParser.audioExtensions.contains(ext) {
                audio.append(item)
            } else if ext == "cue" || TrackParser.pictureExtensions.contains(ext) {
                if ext == "cue" { cues.append(item) }
                related.append(item.lastPathComponent + (stamp(item) ?? ""))
            }
        }
        // Reuse this enumeration for CD1, CD2, etc. The signature stops
        // after one level and never requires a walk above the selected root.
        var parentStamp: String?
        let children = dirs.map { folder -> (URL, String) in
            guard !related.isEmpty, TrackParser.discFolder(folder.lastPathComponent) != nil else {
                return (folder, "")
            }
            if parentStamp == nil {
                let data = Data(related.sorted().joined(separator: "\u{1f}").utf8)
                parentStamp = ":" + SHA256.hash(data: data).description.suffix(24)
            }
            return (folder, parentStamp ?? "")
        }
        let failuresBefore = skipped
        defer {
            // A partially copied or unreadable file must be retried even if
            // finishing the write doesn't change the directory timestamp.
            if let modified = info.contentModificationDate, !stopped, !missing.contains(root), skipped == failuresBefore {
                completedFolders[path] = ScannedFolder(
                    modified: modified, shared: shared,
                    children: children.map { ($0.0.lastPathComponent, $0.1) }, audio: audio.map(\.path))
            }
        }
        guard !audio.isEmpty else { return children }
        let suffix =
            related.isEmpty
            ? "" : String(SHA256.hash(data: Data(related.sorted().joined(separator: "\u{1f}").utf8)).description.suffix(24))
        var split = [String: [TrackParser.Cue]]()
        for sheet in cues.sorted(by: { $0.path < $1.path }) {
            if stopped { break }
            split.merge(TrackParser.cues(sheet, audio: audio)) { $0.count >= $1.count ? $0 : $1 }
        }
        for item in audio {
            if stopped { break }
            autoreleasepool { inspect(item, split[item.path] ?? [], suffix, shared: shared) }
        }
        return children
    }
    private func visit(_ path: String) {
        root = path
        verifyingVolume = network.volume(for: path)
        mountLost = false
        if let volume = verifyingVolume, network.state(volume, in: NAS.mounts) != .online {
            missing.insert(path)
            return
        }
        let location = URL(fileURLWithPath: path, isDirectory: false)
        guard let props = try? location.resourceValues(forKeys: keys), props.isSymbolicLink != true else {
            missing.insert(path)
            return
        }
        if props.isDirectory == true {
            var stack = [(location.appendingPathComponent("", isDirectory: true), "")]
            while let (dir, shared) = stack.popLast(), !stopped {
                let children = autoreleasepool { folder(dir, shared: shared) }
                stack.append(contentsOf: children)
            }
        } else if location.pathExtension.lowercased() == "cue" {
            let siblings =
                (try? fm.contentsOfDirectory(
                    at: location.deletingLastPathComponent(), includingPropertiesForKeys: Array(keys),
                    options: .skipsHiddenFiles)) ?? []
            let items = siblings.filter {
                TrackParser.audioExtensions.contains($0.pathExtension.lowercased())
                    && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
            }
            let split = TrackParser.cues(location, audio: items)
            let stamp = stamp(location) ?? ""
            if split.isEmpty { skipped += 1; failures.append(location.path) }
            for item in items where split[item.path] != nil { inspect(item, split[item.path] ?? [], stamp) }
        } else if TrackParser.audioExtensions.contains(location.pathExtension.lowercased()) {
            inspect(location, [], "")
        } else {
            skipped += 1
            failures.append(location.path)
        }
    }
    func run(_ roots: [String]) {
        defer {
            index.flush()
            // Keep only completed directories reached in this run. Removed
            // trees and unvisited parts of an interrupted scan are not reusable.
            index.folders = completedFolders
        }
        // CUE explicitly selected together with audio files takes precedence.
        let chosen = roots.sorted { a, b in
            if a.lowercased().hasSuffix(".cue") != b.lowercased().hasSuffix(".cue") {
                return a.lowercased().hasSuffix(".cue")
            }
            return a.count < b.count
        }
        for path in chosen {
            if stopped { return }
            autoreleasepool { visit(path) }
        }
        guard !stopped else { return }
        // A vanished mount can leave a readable but empty mountpoint behind.
        // Verify the exact network share a second time before removing any entries.
        if !network.protected.isEmpty {
            let table = NAS.mounts
            for path in network.protected where network.state(path, in: table) != .online {
                missing.formUnion(roots.filter { $0 == path || $0.hasPrefix(path + "/") })
            }
        }
        // Incomplete walks and disconnected roots never purge cached items.
        let offline = LibraryOptions(roots: Array(missing))
        let cueDirs = Set(
            missing.filter { $0.lowercased().hasSuffix(".cue") }.map { ($0 as NSString).deletingLastPathComponent })
        for file in Array(index.files.keys) where !seen.contains(file) && !offline.contains(file) {
            if stopped { return }
            if !cueDirs.isEmpty && cueDirs.contains((file as NSString).deletingLastPathComponent),
                let track = index.files[file]?.tracks.first, track.path != track.id
            {
                continue
            }
            index.save(file, nil)
        }
    }
}

final class Library {
    private let optionsURL: URL
    private let directory: URL
    private var options: LibraryOptions
    private let thumbs: LibraryArtwork
    private let queue = DispatchQueue(label: "PhonoCove.localIndex", qos: .utility)
    private let storage = DispatchQueue(label: "PhonoCove.preferences", qos: .utility)
    private let index = LibraryIndex()
    private var active: ScanJob?
    private var source: [Track] = []
    private var loaded = false
    private var revision = 0
    private var scanID = 0
    private var observers = [NSObjectProtocol]()

    private(set) var tracks: [Track] = []
    var roots: [String] { options.roots }
    private(set) var offline: Set<String> = []
    private(set) var status = ""
    private(set) var failures = [String]()
    private(set) var scanning = false
    var changed: (() -> Void)?
    var hiddenCount: Int { options.hidden.count }
    var hiddenIDs: Set<String> { options.hidden }
    var indexedTracks: [Track] { source }
    // Restore writes only visibility flags. Keep this Mac's authorized roots.
    func replaceHiddenForRestore(_ ids: Set<String>) throws {
        var updated = options
        updated.hidden = ids
        try storage.sync { try JSONEncoder().encode(updated).write(to: optionsURL, options: .atomic) }
        options = updated
        visible()
    }
    private var maintenance = NASMaintenance()
    private var maintenanceTimer: Timer?
    private var automaticScan = false
    var connectionChanged: (() -> Void)?
    private(set) var reconnecting = false {
        didSet { connectionChanged?() }
    }
    private(set) var network = NASOptions()
    var playing = false {
        didSet {
            active?.lowImpact = playing
            if playing, automaticScan, let job = active, !job.stopped {
                maintenance.waitingForIdle = true
                job.cancel()
                scheduleTimer()
            }
        }
    }

    init(directory: URL) {
        self.directory = directory
        optionsURL = directory.appendingPathComponent("sources.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        options = (try? JSONDecoder().decode(LibraryOptions.self, from: Data(contentsOf: optionsURL))) ?? LibraryOptions()
        thumbs = LibraryArtwork(directory: directory)
        network = options.network ?? NASOptions()
        rememberNetwork(migration: options.network == nil)
        #if !NAS_OFFLINE_TEST
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
                let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    guard let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
                    self?.volumeChanged(volume.path, mounted: name == NSWorkspace.didMountNotification)
                }
                observers.append(token)
            }
        #endif
    }
    private func volumeChanged(_ path: String, mounted: Bool) {
        guard loaded else { return }
        let matching = roots.filter { $0 == path || $0.hasPrefix(path + "/") }
        guard !matching.isEmpty else { return }
        if mounted {
            rememberNetwork()
            maintenance.connected(path)
            checkMaintenance()
        } else {
            active?.cancel()
            maintenance.waitingForIdle = false
            if network.protected.contains(path) { maintenance.disconnected(path) }
            offline.formUnion(matching)
            status = L("library.unavailableSources", offline.count)
            changed?()
        }
    }
    deinit {
        active?.cancel()
        maintenanceTimer?.invalidate()
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }
    private func rememberNetwork(migration: Bool = false, selection: Set<String> = []) {
        let old = network
        network.reconcile(roots, NAS.mounts, migration: migration, selection: selection)
        if old.shares != network.shares {
            maintenance.retries = maintenance.retries.filter { network.shares[$0.key] != nil }
        }
        if old != network || (migration && !roots.isEmpty) { saveOptions() }
        if old.minutes != network.minutes { maintenance.schedule(network.minutes) }
        scheduleTimer()
    }
    func canAccess(_ path: String) -> Bool {
        guard let root = network.volume(for: path) else { return true }
        return network.state(root, in: NAS.mounts) == .online
    }
    func setAutoReconnect(_ on: Bool) {
        network.reconnect = on && !network.reconnectable.isEmpty
        saveOptions()
        scheduleTimer()
    }
    func setScanMinutes(_ minutes: Int) {
        guard NASOptions.intervals.contains(minutes), !roots.isEmpty else { return }
        network.minutes = minutes
        maintenance.schedule(minutes)
        saveOptions()
        scheduleTimer()
    }
    private func scheduleTimer() {
        guard loaded, network.active || maintenance.waitingForIdle else {
            maintenanceTimer?.invalidate()
            maintenanceTimer = nil
            return
        }
        guard maintenanceTimer == nil else { return }
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkMaintenance()
        }
        maintenanceTimer?.tolerance = 5
    }
    private func checkMaintenance() {
        let busy = playing || scanning || reconnecting
        let action = maintenance.action(options: network, mounts: busy ? NAS.Mounts() : NAS.mounts, busy: busy)
        switch action {
        case .none: break
        case .refresh: refresh(.full, automatic: true)
        case .connect(let volume): retryNAS(volume)
        }
        scheduleTimer()
    }
    // Never switches to another local mountpoint or appends a new source.
    func retryNAS(_ volume: String, _ result: ((String) -> Void)? = nil) {
        guard !reconnecting else { result?(L("library.reconnectingToNAS")); return }
        guard let share = network.shares[volume] else { result?(L("library.selectTheNASFolderAgain")); return }
        switch network.state(volume, in: NAS.mounts) {
        case .online:
            let busy = playing || scanning
            maintenance.connected(volume)
            checkMaintenance()
            result?(busy ? L("library.connectedPhonoCoveWillRefreshTheLibrary") : L("library.connectedTo") + share.label)
            return
        case .conflict, .unknown:
            result?(L("library.theMountPointIsUnavailableOr"))
            return
        case .absent: break
        }
        guard share.scheme == "smb" else { result?(L("library.connectInFinderFirst") + share.label); return }
        reconnecting = true
        maintenance.attempted(volume)
        NAS.connect(share) { [weak self] path in
            guard let self else { return }
            self.reconnecting = false
            guard self.network.shares[volume] == share else { return }
            guard path == volume, self.network.state(volume, in: NAS.mounts) == .online else {
                result?(path == nil ? L("library.connectInFinderFirst") + share.label : L("library.theMountPointChangedYourLibrary"))
                return
            }
            self.maintenance.connected(volume)
            self.checkMaintenance()
            result?(L("library.connectedTo") + share.label)
        }
    }
    private func saveOptions() {
        options.network = network
        let url = optionsURL
        let value = options
        storage.async { [weak self] in
            do { try JSONEncoder().encode(value).write(to: url, options: .atomic) } catch {
                DispatchQueue.main.async {
                    self?.status = L("library.couldntSaveLibrarySettings")
                    self?.changed?()
                }
            }
        }
    }
    private func visible() {
        tracks = options.hidden.isEmpty ? source : source.filter { !options.hidden.contains($0.id) }
    }
    func hide(_ track: Track) {
        options.hidden.insert(track.id)
        saveOptions()
        visible()
        changed?()
    }
    func restoreHidden() {
        options.hidden.removeAll()
        saveOptions()
        visible()
        changed?()
    }
    func load(afterScan: (() -> Void)? = nil) {
        guard !loaded else { return }
        loaded = true
        scheduleTimer()
        let directory = directory
        let index = index
        let generation = revision
        let hasSources = !roots.isEmpty
        queue.async { [weak self] in
            index.open(directory)
            let list = hasSources ? index.snapshot() : []
            let warning = index.warning
            DispatchQueue.main.async {
                guard let self, self.revision == generation else { return }
                self.source = list
                self.visible()
                if warning { self.status = L("library.localLibraryIndexTemporarilyUnavailable") }
                self.changed?()
            }
        }
        if !roots.isEmpty { refresh(.full, automatic: false, afterScan: afterScan) }
    }
    func add(_ urls: [URL], afterScan: (() -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        var unique = Set(roots)
        for url in urls where url.isFileURL {
            let p = url.standardizedFileURL.path
            if unique.insert(p).inserted { options.roots.append(p) }
        }
        rememberNetwork(selection: Set(urls.filter(\.isFileURL).map { $0.standardizedFileURL.path }))
        saveOptions()
        refresh(.full, automatic: false, afterScan: afterScan)
    }
    func refresh(_ mode: LibraryScanMode = .incremental) { refresh(mode, automatic: false) }
    private func refresh(_ mode: LibraryScanMode, automatic: Bool, afterScan: (() -> Void)? = nil) {
        if !loaded {
            load(afterScan: afterScan)
            return
        }
        active?.cancel()
        if mode == .full {
            maintenance.waitingForIdle = false
            maintenance.schedule(network.minutes)
        }
        automaticScan = automatic
        scanning = true
        status = mode == .incremental ? L("library.checkingChangedFolders") : L("library.checkingMusicSources")
        let target = roots
        let index = index
        scanID += 1
        let generation = scanID
        let job = ScanJob(index, mode: mode) { [weak self] n, snapshot in
            DispatchQueue.main.async {
                guard let self, self.scanID == generation, self.active?.stopped == false else { return }
                self.status = L("library.filesChecked", n)
                if let snapshot {
                    self.source = snapshot
                    self.visible()
                }
                self.changed?()
            }
        }
        job.lowImpact = playing
        job.network = network
        job.previouslyOffline = offline
        active = job
        changed?()
        queue.async { [weak self] in
            if !job.stopped { job.run(target) }
            let rows = index.snapshot()
            let warning = index.warning
            DispatchQueue.main.async {
                guard let self, self.active === job else { return }
                self.active = nil
                self.scanning = false
                self.automaticScan = false
                self.source = rows
                self.failures = job.failures
                self.visible()
                if !self.offline.isSubset(of: job.missing) { self.thumbs.retryMissing() }
                self.offline = job.stopped ? self.offline.union(job.missing) : job.missing
                self.thumbs.clear(job.invalidated)
                var issues = [String]()
                if job.stopped {
                    issues.append(self.maintenance.waitingForIdle ? L("library.libraryWillRefreshAfterPlayback") : L("library.scanStopped"))
                }
                if !self.offline.isEmpty { issues.append(L("library.unavailableSources", self.offline.count)) }
                if job.skipped > 0 { issues.append(L("library.unrecognizedFiles", job.skipped)) }
                if warning { issues.append(L("library.couldntSaveTheEntireLocalIndex")) }
                if rows.isEmpty && !target.isEmpty && issues.isEmpty { issues.append(L("library.noSupportedMusicFilesFound")) }
                self.status = issues.joined(separator: " · ")
                self.changed?()
                if !job.stopped { afterScan?() }
            }
        }
    }
    func cancel() {
        guard let active else { return }
        maintenance.waitingForIdle = false
        active.cancel()
        status = L("library.stoppingScan")
        changed?()
    }
    func remove(_ root: String) {
        guard roots.contains(root) else { return }
        revision += 1
        options.roots.removeAll { $0 == root }
        offline.remove(root)
        rememberNetwork()
        saveOptions()
        if options.roots.isEmpty {
            source = []
            visible()
        }
        refresh(.full)
    }
    func art(_ track: Track, completion: @escaping (NSImage?) -> Void) {
        let local = !canAccess(track.path) || offline.contains { $0 == track.path || track.path.hasPrefix($0 + "/") }
        thumbs.get(track, localOnly: local, roots: roots, completion: completion)
    }
    func cachedArt(_ track: Track) -> NSImage? { thumbs.cached(track) }
}
