import AppKit

extension Player {
    func updateNASStatus() {
        settingsWindow?.reload(.library)
        let settings = library.network
        let mounts = NAS.mounts
        onlineShares = settings.shares.keys.filter { settings.state($0, in: mounts) == .online }.count
    }
    var nasStatus: String {
        if connecting { return L("network.connecting") }
        let settings = library.network
        let count = settings.protected.count
        if count == 0 { return L("network.addFolder") }
        if settings.shares.isEmpty { return L("network.chooseTheFolderAgain") }
        if count == 1 { return onlineShares == 0 ? L("output.disconnected") : L("network.connected") }
        return L("network.connectedCount", onlineShares, count)
    }

    func addNAS(from parent: NSWindow? = nil) {
        guard !connecting else { return }
        let alert = NSAlert()
        alert.messageText = L("browse.addNASFolder")
        alert.informativeText = L("network.alreadyConnectedInFinderChooseA")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        input.placeholderString = L("network.addressPlaceholder")
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: L("network.chooseFolder"))
        alert.addButton(withTitle: L("action.cancel"))
        while alert.runModal() == .alertFirstButtonReturn {
            let address = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if address.isEmpty { chooseNASFolder(from: parent); return }
            guard let target = NAS.destination(address) else {
                alert.informativeText = L("network.enterSmbStorageExampleShareWith")
                continue
            }
            connecting = true
            settingsWindow?.sourcesChanged()
            redraw()
            NAS.connect(target.share, interactive: true) { [weak self] path in
                guard let self else { return }
                self.connecting = false
                self.settingsWindow?.sourcesChanged()
                self.redraw()
                guard let path else {
                    self.message(L("network.couldntConnectPressKInFinder"), .warning)
                    return
                }
                let volume = URL(fileURLWithPath: path, isDirectory: true)
                self.chooseNASFolder(volume.appendingPathComponent(target.subfolder, isDirectory: true), from: parent)
            }
            return
        }
    }

    private func chooseNASFolder(_ start: URL? = nil, from parent: NSWindow? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("menu.addToLibrary")
        panel.message = L("network.chooseANetworkShareOrFolder")
        panel.directoryURL = start ?? URL(fileURLWithPath: "/Volumes", isDirectory: true)
        let host = parent.flatMap { $0.isVisible ? $0 : nil } ?? window!
        panel.beginSheetModal(for: host) { [weak self] result in
            guard let self, result == .OK else { return }
            let table = NAS.mounts
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                guard table.volume(for: path) != nil else {
                    self.message(L("network.noNetworkShareDetectedConnectIn"), .warning)
                    return
                }
                if let volume = self.library.network.volume(for: path),
                    self.library.network.state(volume, in: table) == .conflict {
                    self.message(L("network.anotherShareIsUsingThisMount"), .warning)
                    return
                }
            }
            self.add(panel.urls)
        }
    }
}
