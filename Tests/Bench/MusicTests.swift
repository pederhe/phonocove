#if DEBUG
import AppKit

extension Player {
    func measureRecommendations() {
        let begin = DispatchTime.now().uptimeNanoseconds
        let sample = try! MusicRequest.prepare(index: catalog.byID, wall: catalog.albums, state: prefs,
                                              listens: [], offline: [], request: "")
        let plan = sample.localPlan(MusicTaste(), avoiding: [])!
        let preparation = Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6
        let prompt = try! sample.brief.prompt()
        precondition((1...64).contains(sample.keys.count) && prompt.utf8.count < 50_000)
        precondition(!prompt.contains("BenchmarkMusic") && !prompt.contains("/Volumes"))
        let seed = catalog.albums.last!.first.id
        let anchored = try! MusicRequest.prepare(index: catalog.byID, wall: catalog.albums, state: prefs,
                                                 listens: [], offline: [], request: "test", anchor: seed)
        precondition(anchored.keys.first?.first == seed && anchored.keys.count <= 64)
        let stationPrompt = try! anchored.brief.prompt()
        precondition(!stationPrompt.contains("stationIdeas") && !stationPrompt.contains(seed))
        var times = [Double]()
        for n in 0..<1000 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let result = plan.resolve(n % plan.choices.count, in: catalog.byID, offline: [], later: [:], lessOften: [])
            precondition(result?.count == 10)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        times.sort()
        print("50k bounded selection ms", preparation, "input bytes", prompt.utf8.count,
              "cached resolve p95 ms", times[949], "p99 ms", times[989])
        precondition(times[949] < 16 && music.task == nil && journal == nil)
        let search = MusicQuery(index: catalog.byID, measured: [:], taste: nil)
        let result = search.respond(MusicRPC.Request(Data(#"{"name":"search_library","arguments":{"query":"no-match-123"}}"#.utf8))!)!
        let page = try! JSONSerialization.jsonObject(with: result) as! MusicRPC.Object
        precondition(page["nextOffset"] as? Int == 1024)
    }

    @MainActor func verifyBackgroundPicks(_ snap: (String, NSView?) -> Void) async {
        @MainActor func until(_ line: Int = #line, _ condition: () -> Bool) async {
            for _ in 0..<500 {
                if condition() { return }
                try! await Task.sleep(nanoseconds: 20_000_000)
            }
            fatalError("Background picks timeout at \(line)")
        }
        let previous = music.cache.daily!.created, queueBefore = prefs.queue, track = now?.id
        let demoPicks = music.cache.daily!.choices.enumerated().map {
            ["id": $0.offset + 1, "reason": $0.element.reason] as [String: Any]
        }
        let original = music.invoke
        defer {
            chooseMusicProvider(nil)
            music.invoke = original
        }
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        music.invoke = { _, provider, prompt in
            precondition(!Thread.isMainThread && provider == .codex && !prompt.contains(homeDir.path))
            started.signal()
            precondition(resume.wait(timeout: .now() + 10) == .success)
            return try JSONSerialization.data(withJSONObject: ["picks": demoPicks])
        }
        chooseMusicProvider(.codex)
        precondition(stationIdeas().count >= 3 && music.task == nil)
        feedback.dismiss()
        snap("for-you", nil)
        let generate = page.hits.first { $0.tip == L("music.generate") }!
        generate.click()
        let pending = music.task!
        generate.click()
        await until { started.wait(timeout: .now()) == .success }
        setDailyUpdates(false)
        precondition(window.attachedSheet == nil && music.task === pending)
        precondition(!activity.isHidden && activity.kind == .progress && activity.frame.maxY < bar.frame.minY)
        precondition(catalog.picks?.created == previous && music.cache.daily?.created == previous)
        snap("ai-working", nil)
        let cancel = page.hits.first { $0.tip == L("music.cancel") }!
        precondition(!page.hits.contains { $0.tip == L("music.generate") })
        precondition(page.hits.contains { $0.tip == L("artistEdit.playAll") })
        resume.signal()
        await until { music.cache.daily?.created != previous && catalog.picks?.created == music.cache.daily?.created }
        precondition(music.task == nil && !music.cache.autoDue && window.attachedSheet == nil)
        precondition(activity.isHidden && !feedback.isHidden && feedback.kind == .success)
        precondition(feedback.button.title == L("action.play") && feedback.frame.height >= 52)
        snap("notice-ready", nil)

        // A cancelled CLI might still deliver a late reply. A stale cancel must not stop a newer job.
        let saved = music.cache.daily!.created
        (musicMenu().item(withTitle: L("music.generate")) as! MenuAction).activate()
        await until { started.wait(timeout: .now()) == .success }
        cancel.click()
        precondition(music.task != nil)
        (musicMenu().item(withTitle: L("music.cancel")) as! MenuAction).activate()
        resume.signal()
        precondition(music.task == nil)
        music.invoke = { _, _, _ in Data("invalid".utf8) }
        requestMusic()
        await until { music.task == nil }
        precondition(music.cache.daily?.created == saved && catalog.picks?.created == saved && banner == L("music.failed"))
        precondition(!issue.isHidden && issue.button.title == L("sharing.retry"))
        message(L("notice.liked"), .success)
        precondition(issue.kind == .musicFailure && !feedback.isHidden && !issue.frame.intersects(feedback.frame))
        precondition(issue.frame.minY >= scroll.frame.minY + 40)
        snap("notice-error", nil)
        message(L("library.unavailableSources", 1), .warning)
        precondition(feedback.kind == .inlineWarning && issue.kind == .musicFailure)
        let oldStyle = prefs.style
        prefs.style = 1
        applyAppearance()
        window.setContentSize(NSSize(width: 940, height: 620))
        layout()
        snap("notice-light", nil)
        precondition(root.bounds.contains(issue.frame) && feedback.frame.maxY < bar.frame.minY)
        window.setContentSize(NSSize(width: 1200, height: 790))
        prefs.style = oldStyle
        applyAppearance()
        layout()
        toggleMini()
        precondition(feedback.isHidden && !issue.isHidden && issue.frame.maxY < 30)
        snap("notice-mini", nil)
        toggleMini()
        precondition(!issue.isHidden && !feedback.isHidden)

        // Switching providers cancels the active request, even if its reply is already on the way.
        music.invoke = { _, _, _ in
            started.signal()
            precondition(resume.wait(timeout: .now() + 10) == .success)
            return Data(#"{"picks":[{"id":2,"reason":"stale"}]}"#.utf8)
        }
        issue.button.performClick(nil)
        precondition(issue.isHidden && !activity.isHidden)
        await until { started.wait(timeout: .now()) == .success }
        let oldClient = music.task!.client
        chooseMusicProvider(.claude)
        precondition(music.task == nil && oldClient.isCancelled)
        precondition(activity.isHidden && issue.isHidden)
        resume.signal()

        // Station refresh and creation use the same non-modal path, even after leaving the page.
        let station = music.cache.stations!.last!
        let order = music.cache.stations!.map(\.request)
        music.invoke = { _, provider, prompt in
            precondition(!Thread.isMainThread && provider == .claude && prompt.contains(station.request))
            return Data(#"{"picks":[{"id":2,"reason":"station updated"}]}"#.utf8)
        }
        showStation(station.request)
        snap("ai-station", nil)
        page.hits.first { $0.tip == L("music.refreshStation") }!.click()
        await until { currentStation?.plan.choices.first?.reason == "station updated" }
        precondition(window.attachedSheet == nil && music.cache.stations?.count == 2)
        let updated = currentStation!
        showStation(nil)
        music.invoke = { _, _, _ in
            started.signal()
            precondition(resume.wait(timeout: .now() + 10) == .success)
            return Data("invalid".utf8)
        }
        (stationActions(updated).item(withTitle: L("music.refreshStation")) as! MenuAction).activate()
        precondition(music.stationCards.map(\.request) == order && music.stationCards.last?.station?.id == updated.id)
        await until { started.wait(timeout: .now()) == .success }
        snap("station-updating", nil)
        let oldFrame = page.hits.first { $0.tip == updated.request }!.r
        precondition(oldFrame.contains(stationSpinner.frame) && activity.isHidden)
        page.hits.first { $0.tip == L("forYou.playStation") && oldFrame.contains($0.r) }!.click()
        let playingTrack = now?.id
        precondition(playing && activeStation?.id == updated.id)
        resume.signal()
        await until { music.task == nil }
        precondition(music.failedStation?.station == updated.request && activeStation?.id == updated.id)
        issue.dismiss()
        snap("station-update-failed", nil)
        music.invoke = { _, _, _ in Data(#"{"picks":[{"id":1,"reason":"menu refresh"}]}"#.utf8) }
        page.hits.first { $0.tip == L("sharing.retry") && oldFrame.contains($0.r) }!.click()
        await until { music.task == nil }
        precondition(music.stationCards.map(\.request) == order && music.failedStation == nil)
        precondition(music.cache.stations?.last?.plan.choices.first?.reason == "menu refresh")
        precondition(playing && now?.id == playingTrack)
        restoreLucky(resume: false)
        chooseMusicProvider(.agy)
        music.invoke = { _, provider, prompt in
            precondition(provider == .agy && prompt.contains("Piano trio"))
            return Data(#"{"picks":[{"id":1,"reason":"new station"}]}"#.utf8)
        }
        requestMusic(.station("Piano trio"))
        navigate(1)
        await until { music.task == nil && catalog.albums.count == 3 }
        precondition(section == 1 && music.cache.stations?.first?.request == "Piano trio")
        precondition(feedback.text == L("music.stationReady") && feedback.button.title == L("action.play"))
        snap("notice-station", nil)
        precondition(music.cache.daily?.created == saved && !playing && now?.id == track && prefs.queue == queueBefore)
        feedback.button.performClick(nil)
        precondition(playing && activeStation?.request == "Piano trio" && feedback.isHidden)
        message(L("notice.liked"), .success)
        toggleFull()
        precondition(full && root.bounds.contains(feedback.frame))
        snap("notice-full", nil)
        toggleFull()
        restoreLucky(resume: false)
        feedback.dismiss()
        precondition(!playing && prefs.queue == queueBefore)
        // Automatic picks need both opt-in and a free daily slot. They never steal focus.
        music.cache.lastAttempt = nil
        requestMusic(.automatic)
        precondition(music.task == nil)
        navigate(recommendationsSection)
        await until { catalog.hasDailyPicks && catalog.albums.count == 3 }
        let texts = [L("music.stationExample"), L("music.ideaMorning"), L("music.ideaRediscover")]
        prefs.updateDaily = true
        music.invoke = { _, provider, prompt in
            precondition(!Thread.isMainThread && provider == .agy && prompt.contains("stationIdeas"))
            return try JSONSerialization.data(withJSONObject: [
                "picks": demoPicks,
                "stationIdeas": texts.enumerated().map { ["text": $0.element, "anchor": $0.offset + 1] }
            ] as [String: Any])
        }
        scheduleDailyUpdate()
        music.dailyTimer!.fire()
        await until { music.task == nil && music.cache.daily?.created != saved && catalog.picks?.created == music.cache.daily?.created }
        precondition(!music.cache.autoDue && music.dailyTimer!.fireDate.timeIntervalSinceNow > 86_000)
        precondition(stationIdeas().map(\.text) == texts)
        requestMusic(.automatic)
        precondition(music.task == nil)
        music.cache.lastAttempt = nil
        music.invoke = { _, _, _ in fatalError("Opening or shuffling must not use a provider") }
        newStation()
        await until { window.attachedSheet != nil }
        let sheet = window.attachedSheet!
        @MainActor func findEditor(_ view: NSView) -> StationEditor? {
            if let editor = view as? StationEditor { return editor }
            return view.subviews.compactMap(findEditor).first
        }
        let editor = findEditor(sheet.contentView!)!
        precondition(editor.input.stringValue.isEmpty)
        var seen = Set<String>(), last = ""
        for i in 0..<7 {
            if i % 3 == 0 { seen.removeAll() }
            editor.shuffle.performClick(nil)
            let value = editor.input.stringValue
            precondition(texts.contains(value) && seen.insert(value).inserted && value != last)
            precondition(editor.request.anchor != nil && music.task == nil && music.cache.stations?.count == 3)
            last = value
        }
        snap("station-ideas", sheet.contentView!)
        editor.input.stringValue = "  Edited  "
        precondition(editor.request.text == "Edited" && editor.request.anchor == nil)
        music.dailyTimer!.fire()
        precondition(music.task == nil)
        window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        await until { window.attachedSheet == nil }
        setDailyUpdates(false)
        precondition(music.dailyTimer == nil && music.cache.stations?.count == 3)
        precondition(window.attachedSheet == nil && music.task == nil && !playing && prefs.queue == queueBefore)

        // Submit the sheet, hold the worker and inspect the actual card before any result arrives.
        window.setContentSize(NSSize(width: 1200, height: 860))
        newStation()
        await until { window.attachedSheet != nil }
        let create = window.attachedSheet!
        let draft = findEditor(create.contentView!)!
        for _ in texts where draft.request.text != texts[0] { draft.shuffle.performClick(nil) }
        let idea = draft.request
        precondition(idea.text == texts[0] && idea.anchor != nil)
        music.invoke = { _, _, _ in
            started.signal()
            precondition(resume.wait(timeout: .now() + 10) == .success)
            throw MusicCLI.Failure.timeout
        }
        window.endSheet(create, returnCode: .alertFirstButtonReturn)
        await until { started.wait(timeout: .now()) == .success }
        precondition(music.stationCards.count == 4 && music.stationCards.first?.request == idea.text)
        precondition(music.stationCards[0].station == nil && music.cache.stations?.count == 3)
        precondition(stationCardVisible(idea.text) && activity.isHidden && !stationSpinner.isHidden)
        snap("station-creating", nil)
        let cancelCard = page.hits.first { $0.tip == L("music.cancel") }!
        precondition(page.hits.filter { $0.tip == L("forYou.playStation") }.count == 3)
        navigate(1)
        precondition(!activity.isHidden && activity.text.contains(String(idea.text.prefix(28))))
        navigate(recommendationsSection)
        await until { catalog.hasDailyPicks }
        precondition(stationCardVisible(idea.text) && music.task?.station == idea.text)
        resume.signal()
        await until { music.task == nil }
        precondition(music.failedStation?.anchor == idea.anchor && music.cache.stations?.count == 3)
        issue.dismiss()
        snap("station-create-failed", nil)
        music.invoke = { _, _, _ in try JSONSerialization.data(withJSONObject: ["picks": demoPicks]) }
        let retryCard = page.hits.first { $0.tip == L("sharing.retry") }!
        retryCard.click()
        let retryJob = music.task!
        cancelCard.click()
        retryCard.click()
        precondition(music.task === retryJob && retryJob.anchor == idea.anchor && music.stationCards.count == 4)
        await until { music.task == nil }
        precondition(music.cache.stations?.first?.request == idea.text && music.failedStation == nil)
        precondition(music.stationCards.count == 4 && prefs.queue == queueBefore && !playing)
        snap("station-created", nil)
        let ready = page.hits.first { $0.tip == idea.text }!.r
        precondition(ready.contains(cancelCard.r) && ready.contains(retryCard.r))
        precondition(page.hits.contains { $0.tip == L("forYou.playStation") && ready.contains($0.r) })

        window.setContentSize(NSSize(width: 940, height: 620))
        let extra = MusicStation(request: texts[1], plan: updated.plan, labels: [])
        precondition(music.cache.saveStation(extra))
        let another = L("music.ideaEvening")
        requestMusic(.station(another))
        snap("station-creating-small", nil)
        precondition(stationCardVisible(another) && music.stationCards.count == 6)
        page.scrollToVisible(R(x: 0, y: page.bounds.height - 1, width: 1, height: 1))
        precondition(!stationCardVisible(another) && !activity.isHidden)
        revealStationCard(another)
        precondition(stationCardVisible(another) && activity.isHidden)
        page.hits.first { $0.tip == L("music.cancel") }!.click()
        precondition(music.task == nil && music.failedStation == nil && music.stationCards.count == 5)
        music.cache.stations?.removeAll { $0.id == extra.id }
        window.setContentSize(NSSize(width: 1200, height: 790))
        print("Station cards: immediate draft, in-place retry, playable refresh, cancellation and navigation passed")
        message(L("notice.unliked"), .success, seconds: 0.12)
        feedback.mouseEntered(with: NSEvent())
        try! await Task.sleep(nanoseconds: 200_000_000)
        precondition(!feedback.isHidden)
        feedback.mouseExited(with: NSEvent())
        await until { feedback.isHidden }
        message(L("network.couldntConnectPressKInFinder"), .warning, seconds: 0.1)
        await until { issue.isHidden }
        print("Notices: progress, retry, independent errors, compact layout, hover and expiry passed")
        print("Daily station ideas, local fallback, dice cycles, editing and cancellation passed")
        print("One-click AI picks, background response, cancellation, failure, station refresh and navigation passed")
    }

    @MainActor func verifyMusicSharing() async {
        precondition(musicBridge == nil && MusicBridge.current(in: homeDir) == nil)
        let enabled = MCPAccess.Selection(enabled: true, permissions: .init(music: true))
        precondition(saveSharing(enabled))
        guard let session = musicBridge?.session else { fatalError("Could not register local music bridge") }
        let request = Data(#"{"name":"search_library","arguments":{}}"#.utf8)
        let reply = await Task.detached { MusicBridge.query(session, request) }.value
        guard let reply, let data = try? JSONSerialization.jsonObject(with: reply) as? MusicRPC.Object,
              let tracks = data["tracks"] as? [MusicRPC.Object], tracks.count == 3,
              let id = tracks.first?["id"] as? String else { fatalError("Music query failed") }
        precondition(!String(decoding: reply, as: UTF8.self).contains(homeDir.path))
        let locationRequest = try! JSONSerialization.data(withJSONObject: ["name": "get_track_files", "arguments": ["ids": [id]]])
        let accessDenied = await Task.detached { MusicBridge.query(session, locationRequest) }.value
        precondition(accessDenied == Data(#"{"error":"scope_denied"}"#.utf8))
        var agent = MCPAccess.Selection(enabled: true)
        agent.permissions.agent = true
        precondition(saveSharing(agent))
        let local = await Task.detached { MusicBridge.query(session, locationRequest) }.value!
        let locations = try! JSONSerialization.jsonObject(with: local) as! MusicRPC.Object
        let files = locations["items"] as! [MusicRPC.Object]
        precondition(files.count == 1 && files[0]["path"] as? String == catalog.byID.entries[0].path)
        let original = prefs.lists
        let create = try! JSONSerialization.data(withJSONObject: ["name": "save_playlist", "arguments": ["name": "Agent", "ids": [id]]])
        let saved = await Task.detached { MusicBridge.query(session, create) }.value!
        precondition((try! JSONSerialization.jsonObject(with: saved) as! MusicRPC.Object)["storedIDs"] as? Int == 1)
        precondition(prefs.lists.last?.ids == [catalog.byID.entries[0].id])
        prefs.lists = original
        save()
        await verifyAgentRecommendations(session, id: id)
        precondition(saveSharing(enabled))
        let revoked = await Task.detached { MusicBridge.query(session, create) }.value
        precondition(revoked == accessDenied && prefs.lists.count == original.count)
        print("Live MCP discovery: paths, playlist save and revocation passed")
        let query = MusicQuery(index: catalog.byID, measured: [:], taste: nil)
        let features = try! JSONSerialization.data(withJSONObject: ["name": "get_audio_features", "arguments": ["id": id]])
        precondition(query.respond(MusicRPC.Request(features)!) != nil)
        precondition(query.respond(MusicRPC.Request(Data(#"{"name":"get_audio_features","arguments":{"id":"0.-1"}}"#.utf8))!) == nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(mcp.copyConfiguration(to: board))
        let config = board.string(forType: .string)!
        let exported = try! JSONSerialization.jsonObject(with: Data(config.utf8)) as! MusicRPC.Object
        let services = exported["mcpServers"] as! [String: MusicRPC.Object]
        let entry = services["phonocove"]!
        precondition(services.count == 1 && Set(entry.keys) == ["command", "args"])
        precondition(entry["args"] as? [String] == ["--music-mcp"])
        let url = homeDir.appendingPathComponent("MCPSharing.json")
        let file = try! Data(contentsOf: url)
        let record = try! JSONSerialization.jsonObject(with: file) as! MusicRPC.Object
        precondition(Set(record.keys) == ["selection"])
        let reloaded = MCPAccess(directory: homeDir)
        reloaded.load()
        precondition(!reloaded.unavailable && reloaded.selection == enabled)
        let path = MusicBridge.sessionFile(in: homeDir).path
        let attributes = try! FileManager.default.attributesOfItem(atPath: path)
        precondition(attributes[.posixPermissions] as? Int == 0o600 && MusicBridge.current(in: homeDir) == session)

        // Keep a single stdio process open across quit, relaunch and permission changes.
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: entry["command"] as! String)
        process.arguments = entry["args"] as? [String]
        process.environment = ["PHONOCOVE_HOME": homeDir.path]
        process.standardInput = input
        process.standardOutput = output
        try! process.run()
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"search_library","arguments":{}}}"#
        func checkClient(_ available: Bool) async {
            let result = await Task.detached { () -> String in
                input.fileHandleForWriting.write(Data((body + "\n").utf8))
                var descriptor = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
                precondition(poll(&descriptor, 1, 8000) > 0)
                return String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            }.value
            precondition(result.contains("tracks") == available && !result.contains(homeDir.path))
            precondition(result.contains(#""isError":true"#) != available)
        }
        await checkClient(true)
        musicBridge?.stop()
        musicBridge = nil
        precondition(!FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        restoreSharing()
        let next = musicBridge!.session
        precondition(next != session && mcp.copyConfiguration(to: board))
        precondition(board.string(forType: .string) == config)
        await checkClient(true)
        let expired = await Task.detached { MusicBridge.query(session, request) }.value
        precondition(expired == nil)

        var disabled = enabled
        disabled.enabled = false
        precondition(saveSharing(disabled))
        restoreSharing()
        precondition(mcp.selection == disabled && musicBridge == nil && !mcp.copyConfiguration(to: board))
        precondition(!FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        precondition(saveSharing(enabled) && musicBridge!.session != next)
        await checkClient(true)
        precondition(saveSharing(.init(enabled: true, permissions: .init(metadata: true))))
        await checkClient(false)
        precondition(saveSharing(.init(enabled: true)))
        precondition(musicBridge == nil && !FileManager.default.fileExists(atPath: path))
        await checkClient(false)
        precondition(saveSharing(enabled) && mcp.copyConfiguration(to: board))
        precondition(board.string(forType: .string) == config)
        await checkClient(true)

        // Refuse an unsafe session file. A damaged selection must fail closed.
        try! FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        await checkClient(false)
        try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        try! Data("invalid".utf8).write(to: url)
        restoreSharing()
        precondition(mcp.unavailable && musicBridge == nil && !mcp.copyConfiguration(to: board))
        await checkClient(false)
        precondition(saveSharing(.init()) && !mcp.unavailable)
        precondition(MusicBridge.current(in: homeDir) == nil && mcp.selection == .init())
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        print("MCP fixed command, live reconnect, private session, pause, revocation and corrupt settings passed")
    }
}
#endif
