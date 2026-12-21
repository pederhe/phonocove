import Cocoa

// Compare the same songs across the editions already grouped by the library.
// No files are read on the main thread. Neither format nor bit depth earns a vote.
struct EditionComparison {
    struct Row {
        let edition: Edition
        let songs: [Track]
        let measures: [Measurement]
        let name: String

        var complete: Bool { !songs.isEmpty && measures.count == songs.count }
        var crest: Double { median(measures.map(\.crest)) }
        var loudness: Double { median(measures.map(\.lufs)) }
        var riskyTracks: Int { measures.filter { ($0.plateaus ?? 0) > 0 }.count }
        var cells: [String] {
            guard complete else {
                return [name, "\(measures.count)/\(songs.count)", "—", "—", "—", "—"]
            }
            let bits = measures.map(\.usedBits).filter { $0 > 0 }
            let high = zip(songs, measures).compactMap { t, m -> Double? in
                !t.isDSD && t.rate >= 88200 && m.highBand < 0 ? m.highBand : nil
            }
            let highText = high.isEmpty ? "—" : median(high) < -65
                ? L("edition.weak") : String(format: "%.0f dB", median(high))
            var depth = "—"
            if bits.count == measures.count, let low = bits.min(), let top = bits.max() {
                depth = low == top ? "\(low)" : "\(low)–\(top)"
            }
            return [name, String(format: "%.1f dB", crest), String(format: "%.1f", loudness),
                    "\(riskyTracks)/\(songs.count)", depth, highText]
        }
    }
    let rows: [Row]
    let missing: [Track]
    let matched: Int
    let recommendation: Int?
    let summary: String

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    private static func key(_ song: Track) -> String {
        [song.title, song.artist].map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }.joined(separator: "\u{1f}")
    }

    init(_ album: Album, labels: [String: String], measurements: [String: Measurement]) {
        let editions = album.versions
        let indexes = editions.map { Dictionary(grouping: $0.songs, by: Self.key) }
        let matches = (editions.first?.songs ?? []).compactMap { song -> [Track]? in
            let key = Self.key(song)
            guard !song.title.isEmpty, !song.artist.isEmpty, song.duration > 0 else { return nil }
            var result = [Track]()
            for index in indexes {
                guard let group = index[key], group.count == 1, let candidate = group.first,
                      abs(candidate.duration - song.duration) <= min(3, song.duration * 0.02) else { return nil }
                result.append(candidate)
            }
            return result
        }
        matched = matches.count
        var needs = [Track]()
        let list = editions.enumerated().map { i, edition in
            let songs = matches.isEmpty ? edition.songs : matches.map { $0[i] }
            let stats = songs.compactMap { song -> Measurement? in
                guard let m = measurements[song.id], song.stamp == nil || song.stamp == m.stamp,
                      m.crest.isFinite, m.lufs.isFinite, m.plateaus != nil || m.clipped < 3 else {
                    needs.append(song)
                    return nil
                }
                return m
            }
            let title = labels[edition.id] ?? edition.subtitle
            return Row(edition: edition, songs: songs, measures: stats, name: "\(i + 1)  " + title)
        }
        rows = list
        missing = needs
        // Only make a recommendation with good coverage and complete, non-silent
        // measurements. Avoid ranking different source types or mixed transfers.
        let largest = editions.map { $0.songs.count }.max() ?? 0
        if matched < 2 || matched * 5 < largest * 4 {
            recommendation = nil
            summary = L("edition.notComparable")
        } else if !needs.isEmpty {
            recommendation = nil
            summary = L("edition.missing", needs.count)
        } else if list.contains(where: { row in
            row.songs.contains(where: \.isDSD) || row.measures.contains { $0.lufs <= -70 || !$0.exact }
        }) {
            recommendation = nil
            summary = L("edition.limited")
        } else if let pick = Self.preferred(list) {
            recommendation = pick.index
            summary = L("edition.recommend", pick.index + 1, pick.reason)
        } else {
            recommendation = nil
            summary = L("edition.tie")
        }
    }

    private static func preferred(_ rows: [Row]) -> (index: Int, reason: String)? {
        guard rows.count > 1 else { return nil }
        for (i, row) in rows.enumerated() where row.riskyTracks == 0 {
            var margins = [Double]()
            var fewerPeaks = true
            for (j, other) in rows.enumerated() where i != j {
                let differences = zip(row.measures, other.measures).map { $0.crest - $1.crest }
                let margin = median(differences)
                let consistent = differences.filter { $0 >= 1 }.count * 3 >= differences.count * 2
                guard margin >= 2, consistent, row.loudness <= other.loudness + 1 else {
                    margins.removeAll()
                    break
                }
                margins.append(margin)
                if other.riskyTracks == 0 { fewerPeaks = false }
            }
            if let gap = margins.min() {
                let reason = L("edition.advantage", String(format: "%.1f", gap))
                return (i, reason + (fewerPeaks ? L("edition.clean") : ""))
            }
        }
        return nil
    }

    func audition(_ selected: [Int]) -> [Track]? {
        guard matched > 0 else { return nil }
        let indices = rows.count == 2 ? [0, 1] : selected
        guard indices.count == 2 else { return nil }
        for i in 0..<matched where indices.allSatisfy({ rows[$0].complete && rows[$0].measures[i].lufs > -70 }) {
            let pair = indices.map { rows[$0].songs[i] }
            if pair.allSatisfy({ !$0.isDSD }) { return pair }
        }
        return nil
    }
}
