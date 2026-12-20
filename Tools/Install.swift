import AppKit

// build.sh supplies a verified, signed universal bundle. Use an adjacent
// staging directory so an interrupted update cannot leave a half-copied app.
let files = FileManager.default
let bundleID = "app.tingyu.privateplayer"

// This command line tool runs without the app's bundle or its preferences.
private let preferred = Locale.Language(identifier: Locale.preferredLanguages.first ?? "en")
private func message(_ english: String, _ chinese: String) -> String {
    preferred.languageCode?.identifier == "zh" && preferred.script?.identifier == "Hans" ? chinese : english
}

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func version(_ url: URL, installed: Bool = false) throws -> (release: String, build: Int) {
    let info = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
    guard let data = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          data["CFBundleIdentifier"] as? String == bundleID,
          let program = data["CFBundleExecutable"] as? String,
          program == "phonocove" || (installed && program == "Tingyu"),
          let release = data["CFBundleShortVersionString"] as? String, !release.isEmpty,
          let n = data["CFBundleVersion"] as? String, let build = Int(n),
          files.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/" + program).path)
    else { stop(message("Couldn’t verify the PhonoCove release. Installation stopped.", "无法确认留声湾正式版身份，已停止安装。")) }
    return (release, build)
}

// fileExists follows symlinks and misses dangling links. No name is safe
// to install over unless it is absent or a real application directory.
func hasBundle(_ url: URL) throws -> Bool {
    do {
        let attributes = try files.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            stop(message("Expected an app directory at \(url.path). No files were changed.",
                         "\(url.path) 不是应用目录或是符号链接，已保留原文件。"))
        }
        return true
    } catch CocoaError.fileReadNoSuchFile {
        return false
    }
}

func install(_ source: URL, in directory: URL) throws {
    let destination = directory.appendingPathComponent("PhonoCove.app", isDirectory: true)
    var previous = ["Tingyu.app", "留声湾.app"].map { directory.appendingPathComponent($0, isDirectory: true) }
    // Identify localized legacy installations by their bundle identity and executable.
    for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        where url.lastPathComponent.range(of: #"^\p{Han}{2}\.app$"#, options: .regularExpression) != nil {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleExecutable"] as? String == "Tingyu" else { continue }
        previous.append(url)
    }
    let new = try version(source)
    let existing = try ([destination] + previous).filter(hasBundle)
    guard existing.count < 2 else {
        let names = existing.map(\.lastPathComponent).joined(separator: ", ")
        stop(message("Found multiple copies (\(names)). Keep just one in the installation folder before updating.",
                     "发现多个应用副本（\(names)）。请核对版本，在安装目录中仅保留一份后再更新。"))
    }
    if let current = existing.first {
        let old = try version(current, installed: true)
        guard new.build >= old.build, new.release.compare(old.release, options: .numeric) != .orderedAscending else {
            stop(message("Kept the newer installed version of PhonoCove \(old.release) (\(old.build)).",
                         "已安装的留声湾版本更高，已保留 \(old.release)（\(old.build)）。"))
        }
        if current == destination && files.contentsEqual(atPath: source.path + "/Contents", andPath: current.path + "/Contents") {
            print(message("PhonoCove \(new.release) (\(new.build)) is already installed.",
                          "留声湾 \(new.release)（\(new.build)）已是当前构建。"))
            return
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.bundleURL?.resolvingSymlinksInPath().path == current.resolvingSymlinksInPath().path }) else {
            stop(message("Quit \(current.lastPathComponent) before updating.", "\(current.lastPathComponent) 正在运行，请退出后再更新。"))
        }
    }
    let staged = directory.appendingPathComponent(".PhonoCove-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: staged, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staged) }
    try files.copyItem(at: source.appendingPathComponent("Contents"), to: staged.appendingPathComponent("Contents"))
    guard files.contentsEqual(atPath: staged.path, andPath: source.path) else {
        throw CocoaError(.fileWriteUnknown)
    }
    if let current = existing.first {
        // Rename only after the replacement is ready. Both steps stay on the
        // same volume, so even an interruption leaves a complete app.
        if current != destination { try files.moveItem(at: current, to: destination) }
        do {
            _ = try files.replaceItemAt(destination, withItemAt: staged, options: .usingNewMetadataOnly)
        } catch {
            if current != destination { try files.moveItem(at: destination, to: current) }
            throw error
        }
    } else {
        try files.moveItem(at: staged, to: destination)
    }
    print(message("Installed PhonoCove \(new.release) (\(new.build)) in \(destination.path)",
                  "已安装留声湾 \(new.release)（\(new.build)）到 \(destination.path)"))
}

guard CommandLine.arguments.count == 3 else { stop(message("Run ./build.sh install", "请运行 ./build.sh install")) }
do {
    try install(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true),
                in: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
} catch {
    stop(message("Couldn’t install PhonoCove. ", "无法安装留声湾。") + error.localizedDescription)
}
