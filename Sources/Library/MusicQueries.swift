import AppKit

// An immutable snapshot borrowed for a single bounded read. The existing
// index, audio analysis and catalogue remain the only sources of data.
struct MusicQuery {
    let index: TrackLookup
    let measured: [String: Measurement]
    let taste: MusicTaste?

    func respond(_ request: MusicRPC.Request) -> Data? {
        typealias Object = MusicRPC.Object
        let args = request.arguments
        var result = Object()
        switch request.name {
        case "search_library":
            guard Set(args.keys).isSubset(of: ["query", "offset"]),
                  let text = (args["query"] ?? "") as? String, text.utf8.count <= 400,
                  let offset = (args["offset"] ?? 0) as? Int, (0...index.entries.count).contains(offset) else { return nil }
            var rows = [Object]()
            var cursor = offset
            let end = min(offset + 1024, index.entries.count)
            let lower = text.lowercased()
            while cursor < end && rows.count < 20 {
                defer { cursor += 1 }
                let t = index.entries[cursor]
                let label = MusicCandidate.label(t.title), artist = MusicCandidate.label(t.artist)
                let album = MusicCandidate.label(t.album), genre = MusicCandidate.label(t.field("genre"))
                if !lower.isEmpty && ![label, album, artist, genre].contains(where: { $0.lowercased().contains(lower) }) { continue }
                rows.append(["id": index.temporaryID(cursor), "album": album, "title": label, "artist": artist,
                             "year": t.year, "genre": genre, "measured": measured[t.id] != nil])
            }
            result["tracks"] = rows
            if cursor < index.entries.count { result["nextOffset"] = cursor }
        case "get_audio_features":
            guard args.count == 1, let id = args["id"] as? String else { return nil }
            guard let t = index.resolve(id) else { return nil }
            result = ["sampleRate": t.rate, "bits": t.bits, "durationSeconds": t.duration]
            if let m = measured[t.id], m.stamp == t.stamp {
                result["lufs"] = m.lufs
                result["peak"] = m.peak
                result["crest"] = m.crest
            }
        case "get_music_profile":
            guard args.isEmpty else { return nil }
            result = ["artists": taste?.artists ?? [], "genres": taste?.genres ?? []]
        default: return nil
        }
        return try? JSONSerialization.data(withJSONObject: result)
    }
}

extension MCPAccess {
    func copyConfiguration(to board: NSPasteboard = .general) -> Bool {
        guard selection.active, let path = Bundle.main.executableURL?.path else { return false }
        let entry: MusicRPC.Object = ["command": path, "args": ["--music-mcp"]]
        let config = ["mcpServers": ["phonocove": entry]]
        guard let data = try? JSONSerialization.data(withJSONObject: config,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return false }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(text, forType: .string)
    }
}

extension Player {
    func sharingChanged() {
        settingsWindow?.reload(.privacy)
        root.needsDisplay = true
        if section == recommendationsSection { page.needsDisplay = true }
    }

    func restoreSharing() {
        mcp.load()
        syncSharing()
    }

    // The player checks the current switch and permissions on every request.
    private func syncSharing() {
        if !mcp.selection.enabled || !mcp.selection.permissions.agent,
           let job = music.task, job === music.lastAgentJob {
            cancelMusicJob()
        }
        if !mcp.selection.active {
            musicBridge?.stop()
            musicBridge = nil
        } else if musicBridge == nil {
            let key = MusicBridge.Key()
            musicBridge = MusicBridge(key: key, in: homeDir) { [weak self] data in
                let request = MusicRPC.Request(data)
                let work = DispatchQueue.main.sync { () -> (() -> Data?)? in
                    guard let self, self.musicBridge?.session == key, self.mcp.selection.active else { return nil }
                    let permissions = self.mcp.selection.permissions
                    if data == MusicRPC.permissionsRequest {
                        return { try? JSONEncoder().encode(permissions) }
                    }
                    guard let request else { return nil }
                    guard permissions.allows(request.name) else {
                        return { Data(#"{"error":"scope_denied"}"#.utf8) }
                    }
                    if MusicRPC.musicNames.contains(request.name) {
                        let snapshot = MusicQuery(index: self.catalog.byID, measured: self.prefs.shelf.measurements,
                                                  taste: self.music.cache.taste)
                        return { snapshot.respond(request) }
                    }
                    if DiscoveryProtocol.names.contains(request.name) { return self.discoveryWork(request) }
                    return self.curator?.response(for: request)
                }
                return work?()
            }
        }
        musicBridge?.toolsChanged()
        curator?.update()
        sharingChanged()
    }

    @discardableResult func saveSharing(_ next: MCPAccess.Selection) -> Bool {
        do { try mcp.save(next) }
        catch {
            sharingChanged()
            message(L("sharing.saveError"), .failure)
            return false
        }
        syncSharing()
        return true
    }

    func copyMCPConfiguration() {
        if mcp.copyConfiguration() { message(L("music.shared"), .success) }
        else { message(L("sharing.copyError"), .failure) }
    }

    func resetMCPPermissions() {
        guard confirm(L("sharing.reset"), L("sharing.resetHelp"), L("sharing.reset")) else { return }
        saveSharing(.init())
    }
}
