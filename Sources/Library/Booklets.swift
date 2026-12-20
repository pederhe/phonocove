import Cocoa
import UniformTypeIdentifiers
import ImageIO

enum Booklet {
    static let limit = 32 << 20
    static var directory: URL { homeDir.appendingPathComponent("Booklets", isDirectory: true) }
    static func url(_ key: String) -> URL? {
        guard key.utf8.count == 40, UUID(uuidString: String(key.prefix(36))) != nil,
              key.hasSuffix(".pdf") || key.hasSuffix(".jpg") else { return nil }
        return directory.appendingPathComponent(key, isDirectory: false)
    }
    static func valid(_ data: Data, _ key: String) -> Bool {
        guard url(key) != nil, data.count <= limit else { return false }
        if key.hasSuffix(".pdf") {
            guard data.starts(with: Data("%PDF-".utf8)), let provider = CGDataProvider(data: data as CFData),
                  let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 else { return false }
            return true
        }
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(image) as String? == "public.jpeg",
              let props = CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(w),
              let h = props[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(h) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(image, 0, [
            kCGImageSourceThumbnailMaxPixelSize: 160, kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary) != nil
    }
    static func store(_ source: URL) -> String? {
        let pdf = source.pathExtension.lowercased() == "pdf"
        let key = UUID().uuidString + (pdf ? ".pdf" : ".jpg")
        guard let file = url(key), let props = try? source.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              props.isRegularFile == true, props.isSymbolicLink == false, let size = props.fileSize, size <= limit else { return nil }
        let data: Data
        if pdf {
            guard let bytes = try? Data(contentsOf: source) else { return nil }
            data = bytes
        } else {
            let opts: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize:4096,
                kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true]
            guard let src = CGImageSourceCreateWithURL(source as CFURL,nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary),
                  let bytes = CFDataCreateMutable(nil,0),
                  let dest = CGImageDestinationCreateWithData(bytes,"public.jpeg" as CFString,1,nil) else { return nil }
            CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.94] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            data = bytes as Data
        }
        guard valid(data,key) else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .withoutOverwriting)
            return key
        } catch { return nil }
    }
}

extension Player {
    func ratingMenu(_ id: String, album: Bool = false) -> NSMenu {
        let menu = NSMenu()
        let current = (album ? prefs.shelf.albumRatings[id] : prefs.shelf.ratings[id]) ?? 0
        for n in (0...5).reversed() {
            menu.option(n == 0 ? L("booklets.clearRating") : String(repeating: "★", count: n), current == n) {
                if album { self.prefs.shelf.albumRatings[id] = n > 0 ? n : nil }
                else { self.prefs.shelf.ratings[id] = n > 0 ? n : nil }
                self.collectionChanged()
            }
        }
        return menu
    }
    func collectionChanged() {
        save()
        if smartIndex != nil || inCustomShelf { recompute() }
        redraw()
    }
    func toggleAlbumFavorite(_ key: String) {
        let added = prefs.shelf.favorites.insert(key).inserted
        if !added { prefs.shelf.favorites.remove(key) }
        message(added ? L("notice.liked") : L("notice.unliked"), .success)
        collectionChanged()
    }
    func albumCollection(_ album: Album, _ menu: NSMenu) {
        let key = album.first.albumID
        let favorite = prefs.shelf.favorites.contains(key)
        menu.option(favorite ? L("booklets.removeAlbumFromFavorites") : L("booklets.addAlbumToFavorites")) {
            self.toggleAlbumFavorite(key)
        }
        menu.sub(L("booklets.albumRating"), ratingMenu(key, album: true))
        let pages = NSMenu()
        pages.option(L("booklets.addImagesOrPDF")) {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image,.pdf]
            panel.allowsMultipleSelection = true
            panel.message = L("booklets.upTo32MiBPerFile")
            guard panel.runModal() == .OK else { return }
            let selected = panel.urls
            DispatchQueue.global(qos: .utility).async {
                let keys = selected.compactMap { url in autoreleasepool { Booklet.store(url) } }
                DispatchQueue.main.async {
                    self.prefs.shelf.booklets[key,default: []].append(contentsOf: keys)
                    self.save()
                    self.message(L("booklets.addedSkipped2", keys.count, selected.count-keys.count))
                }
            }
        }
        let remove = NSMenu()
        for (n,item) in (prefs.shelf.booklets[key] ?? []).enumerated() {
            guard let url = Booklet.url(item) else { continue }
            let name = "\(n+1)  ·  " + (item.hasSuffix(".pdf") ? L("booklets.pdfBooklet") : L("booklets.albumArtwork"))
            pages.option(name + "…") {
                if !NSWorkspace.shared.open(url) { self.message(L("booklets.couldntOpenThisItem")) }
            }
            remove.option(name) {
                self.prefs.shelf.booklets[key]?.removeAll { $0 == item }
                self.save()
            }
        }
        if remove.items.count > 0 { pages.sub(L("booklets.removeFromThisAlbum"), remove) }
        menu.sub(L("booklets.artworkAndBooklets"), pages)
    }
    func favoriteRecords() {
        let entries = catalog.byID.entries.filter { prefs.shelf.favorites.contains($0.albumID) }
        let albums = Album.organize(entries, rules: albumRules)
        let list = ReviewTable([(L("field.album"),252),(L("booklets.albumArtist"),175),(L("booklets.released"),70),(L("analysis.edition"),75),(L("booklets.rating"),106)],count: albums.count) { i,j in
            let a = albums[i]
            return [a.title,a.first.displayAlbumArtist,a.first.field("year"),a.first.field("edition"),
                    String(repeating:"★", count: min(5,max(0,self.prefs.shelf.albumRatings[a.first.albumID] ?? 0)))][j]
        }
        let action = list.show(L("booklets.favoriteAlbums"), L("booklets.useTheAlbumMenuToFavorite"), [L("booklets.viewAlbum"),L("booklets.playSelection"),L("booklets.addToQueue")], initial: [0])
        guard let i = list.selection.first else { return }
        let songs = list.selection.flatMap { albums[$0].songs }
        if action == 0 {
            if mini { toggleMini() }
            if full { toggleFull() }
            navigate(1)
            viewAlbum(albums[i])
        }
        if action == 1 { play(songs,0) }
        if action == 2 { enqueue(songs) }
    }
}
