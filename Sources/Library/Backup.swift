import Cocoa
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// The manifest carries track IDs and local paths, never device IDs, gain,
// output preferences or playback state. Source paths are informational only.
private struct LibrarySnapshot: Codable {
    let created: Date
    let roots: [String]
    let hidden: Set<String>
    let liked: Set<String>
    let lists: [ListInfo]
    var categories: [SavedCategory]?
    let history: [String]
    var organization: AlbumRules
    // Absence means a 1.6 snapshot. Empty values in a newer backup explicitly
    // clear those settings instead of inheriting them from the destination.
    var artistRules: ArtistRules?
    var playCounts: [String: Int]?
    var collection: RecordShelf?

    init(_ prefs: Settings, roots: [String], hidden: Set<String>) {
        created = Date()
        self.roots = roots
        self.hidden = hidden
        liked = prefs.liked
        lists = prefs.lists
        categories = prefs.browsing.saved
        history = prefs.history
        organization = prefs.organization ?? AlbumRules()
        artistRules = prefs.artistRules ?? ArtistRules()
        playCounts = prefs.playCounts ?? [:]
        collection = prefs.shelf
    }

    var artworkKeys: Set<String> {
        var ids = Set(organization.covers.values)
        if let artistRules { ids.formUnion(artistRules.photos.values) }
        if let collection { for attachments in collection.booklets.values { ids.formUnion(attachments) } }
        return ids
    }

    mutating func omitUnavailable(_ unavailable: Set<String>) {
        guard !unavailable.isEmpty else { return }
        if let books = collection?.booklets { collection?.booklets = books.mapValues { $0.filter { !unavailable.contains($0) } } }
        organization.covers = organization.covers.filter { !unavailable.contains($0.value) }
        if var artists = artistRules {
            artists.photos = artists.photos.filter { !unavailable.contains($0.value) }
            artistRules = artists
        }
    }

    func validate(legacy: Bool = false) throws {
        func safe(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 16384 && !text.utf8.contains(0)
        }
        if legacy {
            guard artistRules == nil, playCounts == nil else { throw BackupError.invalid }
        } else {
            guard let artists = artistRules, artists.valid, let counts = playCounts,
                  counts.allSatisfy({ safe($0.key) && (0...Int(Int32.max)).contains($0.value) })
            else { throw BackupError.invalid }
        }
        if let categories {
            guard categories.count <= 10000, categories.allSatisfy(\.valid),
                  Set(categories.map(\.id)).count == categories.count else { throw BackupError.invalid }
        }
        guard (Date.distantPast...Date.distantFuture).contains(created), lists.count <= 10000, history.count <= 10000,
              roots.count <= 4096, roots.allSatisfy({ safe($0) && $0.hasPrefix("/") }),
              lists.allSatisfy({ safe($0.name) && $0.ids.allSatisfy(safe) && ($0.rule == nil || ($0.rule?.valid == true && $0.ids.isEmpty)) }),
              hidden.allSatisfy(safe), liked.allSatisfy(safe), history.allSatisfy(safe),
              organization.split.allSatisfy(safe),
              [organization.covers, organization.labels, organization.preferred, organization.families]
                .allSatisfy({ $0.allSatisfy { safe($0.key) && safe($0.value) } }),
              organization.covers.values.allSatisfy({ UUID(uuidString: $0) != nil }),
              collection?.valid ?? true
        else { throw BackupError.invalid }
        // Duplicated or overlapping joins can duplicate an album repeatedly.
        var members = Set<String>()
        for (head, ids) in organization.joined {
            guard ids.first == head, ids.allSatisfy({ safe($0) && members.insert($0).inserted })
            else { throw BackupError.invalid }
        }
    }

    func missingCount(in tracks: [Track]) -> Int {
        var refs = liked.union(hidden).union(history)
        for list in lists { refs.formUnion(list.ids) }
        if let playCounts { refs.formUnion(playCounts.keys) }
        if let collection { refs.formUnion(collection.known.keys) }
        for t in tracks where !refs.isEmpty { refs.remove(t.id) }
        return refs.count
    }

    func applying(to prefs: Settings) -> Settings {
        var result = prefs
        result.liked = liked
        result.history = history
        result.lists = lists
        if let categories {
            result.browsing.saved = categories
            result.browsing.positions = result.browsing.positions.filter { !$0.key.hasPrefix("custom:") }
        }
        result.organization = organization
        if let artistRules { result.artistRules = artistRules }
        if let playCounts { result.playCounts = playCounts }
        if let collection { result.collection = collection }
        return result
    }
}

private enum BackupError: LocalizedError {
    case invalid, size, cover, busy, unavailable, rollback
    var errorDescription: String? {
        switch self {
        case .invalid: return L("backup.unsupportedDamagedOrInvalidBackup")
        case .size: return L("backup.theBackupExceedsALimitMaximum")
        case .cover: return L("backup.aCoverBookletOrArtistPhoto")
        case .busy: return L("backup.waitForTheLibraryRefreshTo")
        case .rollback: return L("backup.couldntRestoreAllPreviousSettingsCheck")
        case .unavailable: return L("backup.cantReadTheFileChooseAn")
        }
    }
}

// Magic, length-prefixed JSON, one JPEG per distinct sorted artwork ID, then
// SHA-256 over all preceding bytes. v2 shares the JPEG table between album and
// artist images. A v1 reader must not silently discard artist data or counts.
private struct LibraryBackup {
    static let suffix = "phonocovebackup"
    static let type = UTType(filenameExtension: suffix, conformingTo: .data) ?? .data
    static let legacySuffix = "tingyubackup"
    static let importTypes = [type, UTType(filenameExtension: legacySuffix, conformingTo: .data) ?? .data]
    // The filename changed. Preserve the on-disk format and read all previous versions.
    private static let magic = Data("TingyuLibrary/3\n".utf8)
    private static let secondMagic = Data("TingyuLibrary/2\n".utf8)
    private static let legacyMagic = Data("TingyuLibrary/1\n".utf8)
    private static let limit = 128 << 20, textLimit = 96 << 20, imageLimit = 4 << 20
    let snapshot: LibrarySnapshot
    let images: [String: Data]

    private static func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw BackupError.unavailable }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw BackupError.unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0
        else { throw BackupError.unavailable }
        guard info.st_size <= limit else { throw BackupError.size }
        guard let bytes = try file.read(upToCount: Int(info.st_size)), bytes.count == info.st_size
        else { throw BackupError.invalid }
        return bytes
    }

    private static func checkImage(_ data: Data) throws {
        try autoreleasepool {
            guard data.starts(with: [0xff, 0xd8]), data.suffix(2) == Data([0xff, 0xd9]),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetType(src) as String? == "public.jpeg",
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, (1...1024).contains(w),
                  let h = props[kCGImagePropertyPixelHeight] as? Int, (1...1024).contains(h),
                  CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete
            else { throw BackupError.cover }
        }
    }

    private static func asset(_ key: String) -> URL? { LocalCover.file(key) ?? Booklet.url(key) }
    private static func maxSize(_ key: String) -> Int { Booklet.url(key) == nil ? imageLimit : Booklet.limit }
    private static func validateAsset(_ data: Data, _ key: String) throws {
        if Booklet.url(key) == nil { try checkImage(data) }
        else if !Booklet.valid(data,key) { throw BackupError.cover }
    }

    // A missing local override must not prevent recovery from a good copy.
    // Only the pre-restore snapshot may omit these, after an explicit warning.
    static func unavailableArtwork(_ keys: Set<String>) -> Set<String> {
        Set(keys.filter { key in
            guard let url = asset(key), let data = try? read(url, limit: maxSize(key)) else { return true }
            do { try validateAsset(data,key); return false } catch { return true }
        })
    }

    static func write(_ state: LibrarySnapshot, to url: URL) throws {
        try state.validate()
        guard url.isFileURL, url.pathExtension.lowercased() == suffix else { throw BackupError.invalid }
        var bytes = magic
        func append(_ data: Data) throws {
            guard bytes.count + 4 + data.count + 32 <= limit else { throw BackupError.size }
            var n = UInt32(data.count).bigEndian
            withUnsafeBytes(of: &n) { bytes.append(contentsOf: $0) }
            bytes.append(data)
        }
        let metadata = try JSONEncoder().encode(state)
        guard metadata.count <= textLimit else { throw BackupError.size }
        try append(metadata)
        for key in state.artworkKeys.sorted() {
            guard let local = asset(key),
                  let data = try? read(local, limit: maxSize(key)) else { throw BackupError.cover }
            try validateAsset(data,key)
            try append(data)
        }
        let hash = SHA256.hash(data: bytes)
        bytes.append(contentsOf: hash)
        try bytes.write(to: url, options: .atomic)
    }

    init(_ url: URL) throws {
        let bytes = try Self.read(url, limit: Self.limit)
        let end = bytes.count - 32
        let legacy = bytes.starts(with: Self.legacyMagic)
        let v2 = bytes.starts(with: Self.secondMagic)
        let header = legacy ? Self.legacyMagic : v2 ? Self.secondMagic : Self.magic
        guard bytes.starts(with: header), end > header.count,
              SHA256.hash(data: bytes.prefix(end)).elementsEqual(bytes.suffix(32)) else { throw BackupError.invalid }
        var pos = header.count
        func next(limit: Int) throws -> Data {
            guard pos + 4 <= end else { throw BackupError.invalid }
            let length = Int(bytes[pos..<(pos + 4)].reduce(0 as UInt32) { ($0 << 8) | UInt32($1) })
            pos += 4
            guard length > 0, length <= limit, length <= end - pos else { throw BackupError.invalid }
            defer { pos += length }
            return bytes.subdata(in: pos..<(pos + length))
        }
        guard let state = try? JSONDecoder().decode(LibrarySnapshot.self, from: next(limit: Self.textLimit))
        else { throw BackupError.invalid }
        guard (legacy || v2) == (state.collection == nil) else { throw BackupError.invalid }
        try state.validate(legacy: legacy)
        var pictures = [String: Data]()
        for key in state.artworkKeys.sorted() {
            let data = try next(limit: Self.maxSize(key))
            try Self.validateAsset(data,key)
            pictures[key] = data
        }
        guard pos == end else { throw BackupError.invalid }
        snapshot = state
        images = pictures
    }

    // Only the fresh, locally generated keys become file names. A restore
    // never overwrites current art, even if an incoming UUID matches.
    func stage() throws -> (LibrarySnapshot, [URL]) {
        if images.isEmpty { return (snapshot, []) }
        try FileManager.default.createDirectory(at: LocalCover.directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: Booklet.directory, withIntermediateDirectories: true)
        var result = snapshot
        var remap = [String: String](), staged = [URL]()
        do {
            for (key, data) in images {
                let fresh = UUID().uuidString + (Booklet.url(key) == nil ? "" : String(key.suffix(4)))
                guard let file = Self.asset(fresh) else { throw BackupError.cover }
                try data.write(to: file, options: .withoutOverwriting)
                staged.append(file)
                guard try Self.read(file, limit: Self.maxSize(key)) == data else { throw BackupError.cover }
                remap[key] = fresh
            }
            func replacement(_ source: String) throws -> String {
                guard let key = remap[source] else { throw BackupError.invalid }
                return key
            }
            result.organization.covers = try result.organization.covers.mapValues(replacement)
            if var artists = result.artistRules {
                artists.photos = try artists.photos.mapValues(replacement)
                result.artistRules = artists
            }
            if let books = result.collection?.booklets {
                result.collection?.booklets = try books.mapValues { try $0.map(replacement) }
            }
            try result.validate(legacy: snapshot.artistRules == nil)
            return (result, staged)
        } catch {
            for file in staged { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}

extension Player {
    private var backupSnapshot: LibrarySnapshot {
        LibrarySnapshot(prefs, roots: library.roots, hidden: library.hiddenIDs)
    }

    private func backupFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("backup.libraryOperationIncomplete")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    // Keep serialization, checksum verification and image I/O off the UI
    // thread. A sheet prevents concurrent library edits while staging.
    private func backupTask<T>(_ title: String, run: @escaping () throws -> T, done: @escaping (T) -> Void) {
        let sheet = NSPanel(contentRect: R(x: 0, y: 0, width: 300, height: 72), styleMask: [.titled],
                            backing: .buffered, defer: false)
        let spinner = NSProgressIndicator(frame: R(x: 22, y: 25, width: 22, height: 22))
        spinner.style = .spinning
        let text = NSTextField(labelWithString: title)
        text.frame = R(x: 58, y: 25, width: 218, height: 21)
        sheet.contentView?.addSubview(text)
        sheet.contentView?.addSubview(spinner)
        spinner.startAnimation(nil)
        window.beginSheet(sheet)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try run() }
            DispatchQueue.main.async {
                self.window.endSheet(sheet)
                do { done(try result.get()) } catch { self.backupFailure(error) }
            }
        }
    }

    func exportLibraryBackup() {
        guard window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [LibraryBackup.type]
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = L("backup.archiveName", stamp.string(from: Date()), LibraryBackup.suffix)
        panel.message = L("backup.savePlaylistsFavoritesHistoryPlayCounts")
        panel.prompt = L("backup.backUp")
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard let self, choice == .OK, let url = panel.url else { return }
            let snapshot = self.backupSnapshot
            self.backupTask(L("backup.backingUpLibrary")) {
                try LibraryBackup.write(snapshot, to: url)
            } done: {
                self.message(L("backup.saved", snapshot.lists.count, snapshot.liked.count))
            }
        }
    }

    func restoreLibraryBackup() {
        guard window.attachedSheet == nil else { return }
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LibraryBackup.importTypes
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("backup.checkBackup")
        panel.message = L("backup.chooseAPhonoCoveBackupReviewIts")
        panel.beginSheetModal(for: window) { [weak self] choice in
            guard let self, choice == .OK, let url = panel.url else { return }
            let tracks = self.library.indexedTracks
            let artwork = self.backupSnapshot.artworkKeys
            self.backupTask(L("backup.verifyingBackupAndImages")) {
                let backup = try LibraryBackup(url)
                return (backup, backup.snapshot.missingCount(in: tracks), LibraryBackup.unavailableArtwork(artwork))
            } done: { backup, unresolved, unavailable in
                self.confirmRestore(backup, unresolved, unavailable)
            }
        }
    }

    private func confirmRestore(_ backup: LibraryBackup, _ missingCount: Int, _ unavailable: Set<String>) {
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        let incoming = backup.snapshot
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("backup.restoreTheLibraryFrom", incoming.created.formatted(date: .numeric, time: .shortened))
        let extra: String
        if let artists = incoming.artistRules, let counts = incoming.playCounts {
            extra = L("backup.artistGroupsPhotosAndPlayCounts", Set(artists.photos.values).count, counts.count)
        } else {
            extra = L("backup.thisPhonoCove16BackupWill")
        }
        alert.informativeText = L("backup.restoreSummary", incoming.lists.count, incoming.liked.count, incoming.hidden.count, Set(incoming.organization.covers.values).count, extra, missingCount > 0 ? L("backup.unmatchedTracksPressOTo", missingCount) : L("backup.allTracksMatched"))
        if let saved = incoming.categories {
            alert.informativeText += L("category.restore", saved.count)
        }
        if let collection = incoming.collection {
            alert.informativeText += L("backup.restoreDetails", collection.edits.count, collection.booklets.count)
        }
        if !unavailable.isEmpty {
            alert.informativeText += L("backup.missingArt", unavailable.count)
        }
        if !incoming.roots.isEmpty {
            let scroll = NSScrollView(frame: R(x: 0, y: 0, width: 344, height: 82))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let paths = NSTextView(frame: R(x: 0, y: 0, width: 335, height: 78))
            paths.isEditable = false
            paths.isRichText = false
            paths.isVerticallyResizable = true
            paths.isAutomaticLinkDetectionEnabled = false
            paths.font = .systemFont(ofSize: 11.5)
            paths.string = L("backup.sourcesInTheBackupForReference") + incoming.roots.joined(separator: "\n")
            scroll.documentView = paths
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: L("action.cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: L("backup.backUpAndRestore")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard !playing, !library.scanning else { backupFailure(BackupError.busy); return }
        var previous = backupSnapshot
        previous.omitUnavailable(unavailable)
        let folder = homeDir.appendingPathComponent("Backups", isDirectory: true)
        let rollback = folder.appendingPathComponent(L("backup.rollbackName", UUID().uuidString, LibraryBackup.suffix))
        backupTask(L("backup.savingRollbackCopyAndImages")) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try LibraryBackup.write(previous, to: rollback)
            return try backup.stage()
        } done: { snapshot, staged in
            do {
                try self.commitBackup(snapshot)
            } catch {
                // If writing the original settings also failed, the durable
                // settings may still point at those fresh JPEGs.
                if (error as? BackupError) != .rollback {
                    for url in staged { try? FileManager.default.removeItem(at: url) }
                }
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = L("backup.restoreIncomplete")
                failure.informativeText = error.localizedDescription + L("backup.thePreviousLibraryWasSavedIn")
                failure.addButton(withTitle: L("action.close"))
                failure.addButton(withTitle: L("backup.showCopyInFinder"))
                if failure.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([rollback])
                }
                return
            }
            let receipt = NSAlert()
            receipt.messageText = L("backup.libraryRestored")
            receipt.informativeText = (missingCount > 0 ? L("backup.unmatchedTracksPressOToLabel", missingCount) : "")
                + L("backup.theRollbackCopyIsInPhonoCoves")
            receipt.addButton(withTitle: L("backup.done"))
            receipt.addButton(withTitle: L("backup.showCopyInFinder"))
            if receipt.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([rollback])
            }
        }
    }

    // Persist both stores before publishing the restored settings. The local
    // preference snapshot and authorized roots survive a failure in either.
    private func commitBackup(_ snapshot: LibrarySnapshot) throws {
        guard !playing, !library.scanning else { throw BackupError.busy }
        if lucky.original != nil || lucky.pending != nil { restoreLucky(resume: false) }
        var merged = snapshot.applying(to: prefs)
        merged.curationReceipt = nil
        _ = merged.shelf.capture(library.indexedTracks)
        try replaceStoredSettings(merged, hidden: snapshot.hidden)
        analysis?.cancel()
        analysis = nil
        previousEdits = nil
        lastArtistEdit = nil
        customArt.removeAllObjects()
        gradientKey = ""
        missing.removeAll()
        if mini { toggleMini() }
        revision += 1
        navigate(1)
        previous = 1
    }
    func replaceStoredSettings(_ merged: Settings, hidden: Set<String>) throws {
        saveJob?.cancel()
        let original = try JSONEncoder().encode(prefs)
        do {
            try writer.sync { try JSONEncoder().encode(merged).write(to: settingsURL, options: .atomic) }
        } catch {
            save()
            throw error
        }
        do {
            try library.replaceHiddenForRestore(hidden)
        } catch {
            do { try writer.sync { try original.write(to: settingsURL, options: .atomic) } }
            catch { throw BackupError.rollback }
            throw error
        }
        prefs = merged
        registryRevision &+= 1
        save()
    }
}

#if DEBUG
extension Player {
    // Only for the isolated PHONOCOVE_HOME fixture. No output, transport, or NAS access.
    func checkBackup() {
        let env = ProcessInfo.processInfo.environment
        precondition(env["PHONOCOVE_TEST"] != nil && env["PHONOCOVE_HOME"] != nil && library.roots.isEmpty && !playing)
        precondition(Set(LibraryBackup.importTypes.compactMap(\.preferredFilenameExtension)) ==
            [LibraryBackup.suffix, LibraryBackup.legacySuffix])
        let original = prefs
        let root = "/unmounted-test/Album"
        let one = root + "/01.wav", two = root + "/02.dsf"
        let custom = UUID().uuidString
        precondition(LocalCover.store(Bundle.main.url(forResource: "Amber", withExtension: "jpg")!, custom) != nil)
        let portrait = UUID().uuidString
        precondition(LocalCover.store(Bundle.main.url(forResource: "Blue", withExtension: "jpg")!, portrait) != nil)
        let missing = UUID().uuidString
        precondition(LibraryBackup.unavailableArtwork([custom, portrait, missing]) == [missing])
        var from = Settings()
        from.uid = "SECRET-UID"
        from.dop = true
        from.queue = ["SECRET-QUEUE"]
        from.gain = 0.99
        from.history = [two]
        from.liked = [one]
        let smart = SmartRule(quality: .dsd, text: "潮声", liked: true, days: 30)
        from.browsing.saved = [SavedCategory(name: "Jazz", folders: [root], rule: SmartRule(quality: .dsd))]
        from.lists = [ListInfo(name: "常听", ids: [two, one]), ListInfo(name: "智能", rule: smart)]
        var org = AlbumRules()
        org.covers = ["album": custom]
        org.labels["album"] = "测试版"
        org.joined["a"] = ["a", "b"]
        from.organization = org
        var artists = ArtistRules()
        let artistID = "artist:留声湾"
        artists.overrides = ["留聲灣": artistID]
        artists.names = [artistID: "留声湾"]
        artists.photos = [artistID: portrait, "artist:远岸": custom]
        from.artistRules = artists
        from.playCounts = [one: 37, two: 0, root + "/03.flac": 6]
        from.shelf.edits[one] = ["year":"1985","tags":"夜听"]
        from.shelf.ratings[one] = 5
        from.shelf.events[one] = [123]
        from.shelf.favorites = ["album"]
        let snapshot = LibrarySnapshot(from, roots: [root], hidden: [two])
        let url = homeDir.appendingPathComponent("test.\(LibraryBackup.suffix)")
        let rollback = homeDir.appendingPathComponent("before.\(LibraryBackup.suffix)")
        let oldURL = homeDir.appendingPathComponent("old.\(LibraryBackup.legacySuffix)")
        let rich = homeDir.appendingPathComponent("rich.\(LibraryBackup.suffix)")
        do {
            try LibraryBackup.write(backupSnapshot, to: rollback)
            try LibraryBackup.write(snapshot, to: url)
            let incoming = try LibraryBackup(url)
            precondition(incoming.snapshot.missingCount(in: []) == 3 && incoming.images.count == 2)
            let fixture = Track(path: one, title: "测试", artist: "留声湾", album: "测试", format: "WAV",
                                rate: 44100, bits: 16, duration: 11)
            precondition(incoming.snapshot.missingCount(in: [fixture]) == 2)
            let (staged, urls) = try incoming.stage()
            precondition(urls.count == 2 && staged.organization.covers["album"] != custom)
            precondition(urls.allSatisfy { LocalCover.read($0) != nil })
            precondition(staged.artistRules?.photos["artist:远岸"] == staged.organization.covers["album"])
            let stagedPhoto = staged.artistRules!.photos[artistID]!
            precondition(stagedPhoto != portrait && stagedPhoto != staged.organization.covers["album"])
            let restoredData = try Data(contentsOf: LocalCover.file(stagedPhoto)!)
            precondition(restoredData == incoming.images[portrait])
            try commitBackup(staged)
            precondition(library.hiddenIDs == [two] && library.roots.isEmpty && !playing)
            precondition(prefs.shelf.ratings[one] == 5 && prefs.shelf.favorites.contains("album"))
            precondition(prefs.shelf.events[one] == [123] && prefs.shelf.edits[one]?["year"] == "1985")
            var booklet = snapshot
            let picture = Booklet.store(Bundle.main.url(forResource: "Amber", withExtension: "jpg")!)!
            booklet.collection?.booklets["album"] = [picture]
            // Export uses the current suffix. A pre-rename v3 backup has the legacy suffix.
            let bookletURL = homeDir.appendingPathComponent("booklet.\(LibraryBackup.suffix)")
            try LibraryBackup.write(booklet, to: bookletURL)
            try FileManager.default.copyItem(at: bookletURL, to: oldURL)
            for source in [bookletURL, oldURL] {
                let (withBook, stagedFiles) = try LibraryBackup(source).stage()
                let page = withBook.collection!.booklets["album"]![0]
                precondition(page != picture && stagedFiles.count == 3 && FileManager.default.fileExists(atPath: Booklet.url(page)!.path))
            }
            booklet.collection?.booklets["album"] = ["../bad.pdf"]
            precondition((try? booklet.validate()) == nil)
            precondition(prefs.gain == original.gain && prefs.uid == original.uid && prefs.dop == original.dop)
            precondition(prefs.lists.first?.ids == [two, one] && prefs.liked == [one] && prefs.history == [two])
            precondition(prefs.lists.last?.rule == smart)
            precondition(prefs.browsing.saved == from.browsing.saved)
            precondition(albumRules.labels == org.labels && albumRules.joined == org.joined)
            precondition(prefs.artistRules?.overrides == artists.overrides && prefs.artistRules?.names == artists.names)
            precondition(prefs.playCounts == from.playCounts && prefs.artistRules?.photos[artistID] == stagedPhoto)
            try LibraryBackup.write(backupSnapshot, to: rich)

            // Reproduce the v1 framing independently of the production writer.
            // Even a correctly checksummed v2 record must contain the new fields.
            func archive(_ state: LibrarySnapshot, version: Int, pictures: [Data]) throws {
                var buffer = Data("TingyuLibrary/\(version)\n".utf8)
                for payload in [try JSONEncoder().encode(state)] + pictures {
                    var length = UInt32(payload.count).bigEndian
                    withUnsafeBytes(of: &length) { buffer.append(contentsOf: $0) }
                    buffer.append(payload)
                }
                let hash = SHA256.hash(data: buffer)
                buffer.append(contentsOf: hash)
                try buffer.write(to: oldURL, options: .atomic)
            }
            var second = snapshot
            second.collection = nil
            second.categories = nil
            try archive(second, version: 2, pictures: second.artworkKeys.sorted().map { incoming.images[$0]! })
            let readSecond = try LibraryBackup(oldURL)
            precondition(readSecond.snapshot.collection == nil && readSecond.snapshot.playCounts == from.playCounts)
            var legacy = second
            legacy.artistRules = nil
            legacy.playCounts = nil
            let albumJPEG = incoming.images[custom]!
            try archive(legacy, version: 2, pictures: [albumJPEG])
            precondition((try? LibraryBackup(oldURL)) == nil)
            try archive(second, version: 2, pictures: [albumJPEG, Data([0xff, 0xd8, 0xff, 0xd9])])
            precondition((try? LibraryBackup(oldURL)) == nil)
            try archive(legacy, version: 1, pictures: [albumJPEG])
            let old = try LibraryBackup(oldURL)
            let (oldState, oldFiles) = try old.stage()
            precondition(oldFiles.count == 1 && oldState.artistRules == nil && oldState.playCounts == nil)
            try commitBackup(oldState)
            precondition(prefs.browsing.saved == from.browsing.saved)
            precondition(prefs.artistRules?.photos[artistID] == stagedPhoto && prefs.playCounts == from.playCounts)
            try commitBackup(LibraryBackup(rollback).snapshot)
            precondition(library.hiddenIDs.isEmpty && prefs.lists.isEmpty && prefs.browsing.saved.isEmpty)
            precondition(prefs.artistRules?.photos.isEmpty == true && prefs.playCounts?.isEmpty == true)
            let (recovered, _) = try LibraryBackup(rich).stage()
            try commitBackup(recovered)
            precondition(prefs.playCounts == from.playCounts && prefs.artistRules?.overrides == artists.overrides)
            let restoredPhoto = prefs.artistRules!.photos[artistID]!
            precondition(restoredPhoto != stagedPhoto && LocalCover.read(LocalCover.file(restoredPhoto)!) != nil)
            try commitBackup(LibraryBackup(rollback).snapshot)
            var bytes = try Data(contentsOf: url)
            precondition(bytes.range(of: Data("SECRET".utf8)) == nil)
            bytes[27] ^= 1
            try bytes.write(to: url, options: .atomic)
            precondition((try? LibraryBackup(url)) == nil)
            try bytes.prefix(13).write(to: url)
            precondition((try? LibraryBackup(url)) == nil)
            let huge = try FileHandle(forWritingTo: url)
            try huge.truncate(atOffset: 129 << 20)
            try huge.close()
            precondition((try? LibraryBackup(url)) == nil)
            try FileManager.default.removeItem(at: url)
            var broken = snapshot
            broken.organization.covers["album"] = "../outside"
            precondition((try? broken.validate()) == nil)
            broken.organization.covers.removeAll()
            broken.organization.joined["b"] = ["b", "c"]
            precondition((try? broken.validate()) == nil)
            broken = snapshot
            broken.artistRules?.photos[artistID] = "../outside"
            precondition((try? broken.validate()) == nil)
            broken = snapshot
            broken.omitUnavailable([custom])
            precondition(broken.organization.covers.isEmpty && broken.artistRules?.photos == [artistID: portrait])
            try broken.validate()
            for counts in [[one: -1], [two: Int(Int32.max) + 1], ["": 1]] {
                broken.playCounts = counts
                precondition((try? broken.validate()) == nil)
            }
            print("Backup tests passed: v1/v2 migration, v3 ratings, booklets, edits, artist groups, shared photos, play counts, rollback, missing IDs, privacy, corruption and limits")
        } catch { fatalError(error.localizedDescription) }
    }
}
#endif
