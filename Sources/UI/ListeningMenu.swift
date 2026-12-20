import AppKit

extension Player {
    func listeningJournal() -> ListeningJournal {
        if let journal { return journal }
        let log = ListeningJournal(homeDir.appendingPathComponent("Listening.sqlite"))
        log.onFailure = { [weak self] in self?.message(L("listens.error"), .failure) }
        journal = log
        return log
    }

    func beginListen(_ t: Track, from: Double, continuing: Bool, source: Listen.Source) {
        guard prefs.keepListens == true, savedComparison == nil,
              t.duration.isFinite, t.duration > 0, from.isFinite, from >= 0 else { return }
        if continuing && listeningRun != nil {
            listeningRun?.reopen(at: from)
            return
        }
        listeningRun = ListeningRun(prefs.shelf.known[t.id]?.uuid, duration: t.duration,
            source: continuing ? .resumed : source, from: from)
    }

    func closeListen(_ end: Listen.End) {
        guard var entry = listeningRun?.value else { return }
        listeningRun = nil
        guard prefs.keepListens == true else { return }
        entry.end = end
        listeningJournal().add(entry)
    }

    func setListeningJournal(_ enabled: Bool) {
        prefs.keepListens = enabled
        cancelMusicJob()
        listeningRun = nil
        save()
        message(prefs.keepListens == true ? L("listens.on") : L("listens.off"))
        settingsWindow?.reload(.privacy)
    }

    func clearListeningJournal() {
        guard self.confirm(L("listens.clear"), L("listens.confirm"), L("listens.clear")) else { return }
        self.cancelMusicJob()
        self.listeningRun = nil
        self.listeningJournal().clear { ok in self.message(ok ? L("listens.cleared") : L("listens.error"), ok ? .success : .failure) }
    }

    func showListeningSummary() {
        self.listeningJournal().recent(1024) { [weak self] rows in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = L("listens.stats")
            alert.informativeText = L("listens.summary", rows.count, clock(rows.reduce(0) { $0 + $1.heard }),
                rows.filter { $0.end == .finished }.count, rows.filter { $0.end == .skipped }.count,
                rows.filter { $0.end == .failed }.count) + "\n\n" + L("listens.explain")
            if self.prefs.keepListens != true {
                alert.informativeText += "\n\n" + L("listens.disabled")
            }
            alert.addButton(withTitle: L("action.close"))
            alert.addButton(withTitle: L("settings.privacy"))
            alert.beginSheetModal(for: self.window) { response in
                if response == .alertSecondButtonReturn { self.showSettings(.privacy) }
            }
        }
    }

    func listeningMenu() -> NSMenu {
        let menu = NSMenu()
        menu.option(L("listens.enable"), prefs.keepListens == true) {
            self.setListeningJournal(self.prefs.keepListens != true)
        }
        menu.option(L("listens.stats")) { self.showListeningSummary() }
        menu.option(L("listens.clear")) { self.clearListeningJournal() }
        return menu
    }
}
