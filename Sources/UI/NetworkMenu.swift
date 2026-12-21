import AppKit

extension Player {
    func updateNASStatus() {
        settingsWindow?.reload(.library)
        if connecting { nasNotice = .connecting }
        else if library.reconnecting { nasNotice = .reconnecting }
        else if library.network.protected.isEmpty { nasNotice = nil }
        else { nasNotice = library.network.notice(roots: library.roots, offline: library.offline, in: NAS.mounts) }
    }

    func retryNAS(_ volume: String) {
        library.retryNAS(volume) { [weak self] result in
            self?.message(result, seconds: 6)
            self?.updateNASStatus()
        }
    }

    func drawNASNotice(_ c: Surface, _ rect: R, listening: Bool = false) {
        guard let notice = nasNotice else { return }
        let title: String
        let trailing: CGFloat
        let connecting: Bool
        switch notice {
        case .connecting, .reconnecting:
            title = notice == .connecting ? L("menu.connectingToNAS") : L("library.reconnectingToNAS")
            trailing = 6
            connecting = true
        case .disconnected(let volume):
            title = L("network.disconnected")
            let retry = L("network.retry")
            trailing = width(retry, 12, .semibold) + 16
            label(retry, R(x: rect.maxX - trailing, y: rect.minY, width: trailing - 9, height: rect.height),
                  12, listening ? .white : linkBlue, .semibold, .right)
            c.tap(rect, L("network.retryConnectionNow")) {
                guard self.nasNotice == notice else { return }
                self.retryNAS(volume)
            }
            connecting = false
        case .unavailable(let count):
            title = count == 1 ? L("network.oneUnavailable") : L("network.foldersUnavailable", count)
            trailing = 23
            icon("chevron.right", R(x: rect.maxX - trailing, y: rect.minY, width: 16, height: rect.height),
                 10, listening ? .white : pale)
            c.tap(rect, L("browse.manageNASShares")) { self.showSettings(.library) }
            connecting = false
        }
        let tint: Color = connecting ? (listening ? .white : linkBlue) : .systemOrange
        icon(connecting ? "arrow.triangle.2.circlepath" : "wifi.slash",
             R(x: rect.minX + 6, y: rect.minY, width: 22, height: rect.height), 13, tint)
        label(title, R(x: rect.minX + 32, y: rect.minY, width: rect.width - 32 - trailing, height: rect.height),
              12, listening ? .white : sidebarLabel, .medium)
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
            updateNASStatus()
            NAS.connect(target.share, interactive: true) { [weak self] path in
                guard let self else { return }
                self.connecting = false
                self.updateNASStatus()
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
