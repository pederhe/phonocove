import Darwin
import Foundation

private enum DSDReadError: LocalizedError {
    case malformed, channels, compressed, rate, unavailable, seek
    var errorDescription: String? {
        switch self {
        case .malformed: return L("doP.dsdPassthroughStoppedTheFileIs")
        case .channels: return L("doP.dsdPassthroughRequiresStereoAudio")
        case .compressed: return L("doP.compressedDSDTracksSuchAsDST")
        case .rate: return L("doP.passthroughSupportsDSD64DSD128AndDSD256")
        case .unavailable: return L("doP.cantReadTheDSDFileCheck")
        case .seek: return L("doP.cantSeekToThatPosition")
        }
    }
}

// Single producer queue only. A cache miss reads at most 128 KiB, including
// during header parsing. No file or metadata chunk is mapped into memory.
private final class DSDFile {
    private let fd: Int32
    let size: UInt64
    private var bytes = [UInt8](repeating: 0, count: 128 * 1024)
    private var base: UInt64 = 0
    private var end: UInt64 = 0

    init(_ path: String) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw DSDReadError.unavailable }
        let handle = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard handle >= 0 else { throw DSDReadError.unavailable }
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else {
            Darwin.close(handle)
            throw DSDReadError.unavailable
        }
        fd = handle
        size = UInt64(info.st_size)
    }
    deinit { Darwin.close(fd) }

    func withBytes<T>(at position: UInt64, count: Int, _ body: (UnsafeBufferPointer<UInt8>) -> T) throws -> T {
        guard count > 0, count <= bytes.count, position <= size, UInt64(count) <= size - position
        else { throw DSDReadError.malformed }
        if position < base || position + UInt64(count) > end {
            let length = min(bytes.count, Int(size - position))
            end = 0
            try bytes.withUnsafeMutableBytes { storage in
                var offset = 0
                while offset < length {
                    let n = pread(fd, storage.baseAddress! + offset, length - offset, off_t(position) + off_t(offset))
                    if n < 0 && errno == EINTR { continue }
                    if n < 0 { throw DSDReadError.unavailable }
                    if n == 0 { throw DSDReadError.malformed }
                    offset += n
                }
            }
            base = position
            end = position + UInt64(length)
        }
        return bytes.withUnsafeBufferPointer { storage in
            body(UnsafeBufferPointer(start: storage.baseAddress! + Int(position - base), count: count))
        }
    }

    func header(_ position: UInt64, _ count: Int) throws -> Data {
        try withBytes(at: position, count: count) { Data(buffer: $0) }
    }
}

private extension Data {
    func dsdTag(_ index: Int) -> String { String(decoding: self[index..<(index + 4)], as: UTF8.self) }
    func dsdInt<T: FixedWidthInteger>(_ index: Int, _ type: T.Type) -> T {
        withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index, as: type) }
    }
}

private struct DSDLayout {
    enum Format { case dsf(lsb: Bool), dff }
    let format: Format
    let frequency: UInt32
    let bitsPerChannel: UInt64
    let start: UInt64

    // Sony DSF 1.01: a 28-byte DSD chunk, a 52-byte fmt chunk, then
    // pairs of 4096-byte channel blocks. Ignore tag bytes and block padding.
    static func dsf(_ file: DSDFile) throws -> Self {
        let h = try file.header(0, 92)
        func u64(_ i: Int) -> UInt64 { UInt64(littleEndian: h.dsdInt(i, UInt64.self)) }
        func u32(_ i: Int) -> UInt32 { UInt32(littleEndian: h.dsdInt(i, UInt32.self)) }
        guard h.dsdTag(0) == "DSD ", u64(4) == 28, u64(12) == file.size,
            h.dsdTag(28) == "fmt ", u64(32) == 52, u32(40) == 1,
            h.dsdTag(80) == "data", u32(72) == 4096, u32(60) == 1 || u32(60) == 8
        else { throw DSDReadError.malformed }
        guard u32(44) == 0 else { throw DSDReadError.compressed }
        guard u32(48) == 2, u32(52) == 2 else { throw DSDReadError.channels }
        let samples = u64(64), metadata = u64(20)
        guard samples > 0 else { throw DSDReadError.malformed }
        let payload = ((samples - 1) / 32768 + 1) * 8192
        guard u64(84) == payload + 12, payload <= file.size - 92,
            metadata == 0 || (metadata >= 92 + payload && metadata <= file.size)
        else { throw DSDReadError.malformed }
        return Self(format: .dsf(lsb: u32(60) == 1), frequency: u32(56), bitsPerChannel: samples, start: 92)
    }

    // Philips DSDIFF 1.5 uses big-endian chunk sizes excluding headers and
    // optional even-byte padding. Never read untrusted chunk lengths into RAM.
    static func dff(_ file: DSDFile) throws -> Self {
        let h = try file.header(0, 16)
        let form = UInt64(bigEndian: h.dsdInt(4, UInt64.self))
        guard h.dsdTag(0) == "FRM8", form >= 4, form <= file.size - 12, h.dsdTag(12) == "DSD "
        else { throw DSDReadError.malformed }
        var budget = 4096
        func chunks(_ offset: UInt64, _ limit: UInt64, visit: (String, UInt64, UInt64) throws -> Void) throws {
            var p = offset
            while p < limit {
                guard limit - p >= 12, budget > 0 else { throw DSDReadError.malformed }
                budget -= 1
                let chunk = try file.header(p, 12)
                let length = UInt64(bigEndian: chunk.dsdInt(4, UInt64.self))
                p += 12
                guard length <= limit - p, length + (length & 1) <= limit - p else { throw DSDReadError.malformed }
                try visit(chunk.dsdTag(0), p, length)
                p += length + (length & 1)
            }
        }
        var rate: UInt32?
        var audio: (UInt64, UInt64)?
        var properties = false, stereo = false, raw = false
        try chunks(16, 12 + form) { id, start, length in
            switch id {
            case "PROP":
                guard !properties, length >= 4, try file.header(start, 4).dsdTag(0) == "SND "
                else { throw DSDReadError.malformed }
                properties = true
                try chunks(start + 4, start + length) { name, p, size in
                    switch name {
                    case "FS  ":
                        guard rate == nil, size == 4 else { throw DSDReadError.malformed }
                        rate = UInt32(bigEndian: try file.header(p, 4).dsdInt(0, UInt32.self))
                    case "CHNL":
                        guard !stereo, size == 10 else { throw DSDReadError.channels }
                        let c = try file.header(p, 10)
                        let pair = c.dsdTag(2) + c.dsdTag(6)
                        guard UInt16(bigEndian: c.dsdInt(0, UInt16.self)) == 2,
                            pair == "SLFTSRGT" || pair == "MLFTMRGT" else { throw DSDReadError.channels }
                        stereo = true
                    case "CMPR":
                        guard !raw, size >= 4 else { throw DSDReadError.malformed }
                        guard try file.header(p, 4).dsdTag(0) == "DSD " else { throw DSDReadError.compressed }
                        raw = true
                    default: break
                    }
                }
            case "DST ": throw DSDReadError.compressed
            case "DSD ":
                guard audio == nil, length > 0, length % 2 == 0, length <= UInt64.max / 4
                else { throw DSDReadError.malformed }
                audio = (start, length)
            default: break
            }
        }
        guard let frequency = rate, stereo, raw, let (start, length) = audio else { throw DSDReadError.malformed }
        return Self(format: .dff, frequency: frequency, bitsPerChannel: length * 4, start: start)
    }
}

// In memory only. DoP bypasses both the player volume and the gain applied
// to the preceding PCM track. Neither tells us the volume at the amplifier.
struct DoPVolumeCheck {
    enum Warning: Equatable { case device, lowPCM(Float) }
    private var confirmedUID: String?
    var pcmScale: Float?

    mutating func confirm(_ uid: String) {
        confirmedUID = uid
        pcmScale = nil
    }

    func warning(for uid: String, volume: Float) -> Warning? {
        guard !uid.isEmpty, confirmedUID == uid, volume.isFinite, volume > 0 else { return .device }
        guard let pcmScale else { return nil }
        // Evaluate the current slider at the transition, including adjustments
        // made after PCM playback started. 0.10 corresponds to -20 dB.
        let effective = volume * pcmScale
        guard effective.isFinite, effective > 0 else { return .device }
        return effective <= 0.10 ? .lowPCM(effective) : nil
    }
}

/// Source rate in Hz. Each stereo DoP frame carries 16 DSD bits per channel.
enum DoPFormat: UInt32, CaseIterable {
    case dsd64 = 2_822_400, dsd128 = 5_644_800, dsd256 = 11_289_600
    var carrierRate: Double { Double(rawValue) / 16 }
    var label: String { "DSD\(rawValue / 44_100)" }
}

/// Unmodified stereo DSD payload, in interleaved LR order. DoP 1.1, p.2:
/// oldest bit t0 is bit 15 of each numeric UInt16. Only the output callback
/// adds marker bytes so that silence and audio use the same marker sequence.
final class DoPReader {
    static func needsConversion(_ error: Error) -> Bool {
        guard let failure = error as? DSDReadError else { return false }
        switch failure {
        case .rate, .compressed: return true
        default: return false
        }
    }
    static func interrupted(_ error: Error) -> Bool {
        if case DSDReadError.unavailable = error { return true }
        return false
    }

    private let file: DSDFile
    private let layout: DSDLayout
    let format: DoPFormat
    var rate: Double { format.carrierRate }
    let totalFrames: UInt64
    private(set) var remainingFrames: UInt64

    private static let reversed: [UInt8] = (0...255).map {
        var x = UInt8($0)
        x = x >> 4 | x << 4
        x = (x & 0xcc) >> 2 | (x & 0x33) << 2
        return (x & 0xaa) >> 1 | (x & 0x55) << 1
    }

    init(path: String, offset: Double) throws {
        guard offset.isFinite, offset >= 0 else { throw DSDReadError.seek }
        file = try DSDFile(path)
        switch (path as NSString).pathExtension.lowercased() {
        case "dsf": layout = try .dsf(file)
        case "dff": layout = try .dff(file)
        default: throw DSDReadError.malformed
        }
        guard let format = DoPFormat(rawValue: layout.frequency) else { throw DSDReadError.rate }
        self.format = format
        totalFrames = (layout.bitsPerChannel - 1) / 16 + 1
        let skip = (offset * format.carrierRate).rounded()
        remainingFrames = skip >= Double(totalFrames) ? 0 : totalFrames - UInt64(skip)
    }

    func read(_ samples: UnsafeMutablePointer<UInt16>, frames: Int) throws -> Int {
        guard frames > 0, remainingFrames > 0 else { return 0 }
        let count = min(frames, Int(remainingFrames))
        var written = 0
        while written < count {
            let first = totalFrames - remainingFrames
            let out = samples + written * 2
            let n: Int
            switch layout.format {
            case .dsf(let lsb):
                let index = Int(first % 2048)
                n = min(count - written, 2048 - index)
                try file.withBytes(at: layout.start + first / 2048 * 8192, count: 8192) { src in
                    let reverse = Self.reversed
                    for i in 0..<n {
                        let p = 2 * (index + i), q = p + 4096
                        if lsb {
                            out[i*2] = UInt16(reverse[Int(src[p])]) << 8 | UInt16(reverse[Int(src[p+1])])
                            out[i*2+1] = UInt16(reverse[Int(src[q])]) << 8 | UInt16(reverse[Int(src[q+1])])
                        } else {
                            out[i*2] = UInt16(src[p]) << 8 | UInt16(src[p+1])
                            out[i*2+1] = UInt16(src[q]) << 8 | UInt16(src[q+1])
                        }
                    }
                }
            case .dff:
                n = min(count - written, 32768)
                let bytes = min(n * 4, Int(layout.bitsPerChannel / 4 - first * 4))
                try file.withBytes(at: layout.start + first * 4, count: bytes) { src in
                    for i in 0..<(bytes / 4) {
                        out[i*2] = UInt16(src[i*4]) << 8 | UInt16(src[i*4+2])
                        out[i*2+1] = UInt16(src[i*4+1]) << 8 | UInt16(src[i*4+3])
                    }
                    if bytes % 4 != 0 {
                        out[n*2-2] = UInt16(src[bytes-2]) << 8
                        out[n*2-1] = UInt16(src[bytes-1]) << 8
                    }
                }
            }
            written += n
            remainingFrames -= UInt64(n)
        }
        // A partial last word may contain DSF zero padding. Replace only
        // unused low bits with DSD silence and leave every valid bit untouched.
        let valid = Int(layout.bitsPerChannel % 16)
        if remainingFrames == 0 && valid != 0 {
            let mask = UInt16.max << (16 - valid)
            for i in (written * 2 - 2)..<(written * 2) {
                samples[i] = (samples[i] & mask) | (0x6969 & ~mask)
            }
        }
        return written
    }
}
