import Foundation

func checkVolumeTransitions() {
    var check = DoPVolumeCheck()
    precondition(check.warning(for: "USB", volume: 0.4) == .device)
    check.confirm("USB")
    precondition(check.warning(for: "USB", volume: 0.05) == nil) // consecutive DoP
    precondition(check.warning(for: "Other USB", volume: 1) == .device)
    precondition(check.warning(for: "USB", volume: 0) == .device)
    check.pcmScale = 1
    for level: Float in [0.101, 0.25, 0.4, 0.99, 1] {
        precondition(check.warning(for: "USB", volume: level) == nil)
    }
    precondition(check.warning(for: "USB", volume: 0.10) == .lowPCM(0.10))
    precondition(check.warning(for: "USB", volume: 0.01) == .lowPCM(0.01))
    check.pcmScale = 0.25
    precondition(check.warning(for: "USB", volume: 0.4) == .lowPCM(0.10))
    precondition(check.warning(for: "USB", volume: 0.5) == nil)
    check.pcmScale = .nan
    precondition(check.warning(for: "USB", volume: 0.4) == .device)
    print("DoP confirmation: same device, route change, mute, -20 dB boundary and per-track gain passed")
}
checkVolumeTransitions()

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func le<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.littleEndian) { Data($0) } }
func be<T: FixedWidthInteger>(_ x: T) -> Data { withUnsafeBytes(of: x.bigEndian) { Data($0) } }
func tag(_ name: String) -> Data { Data(name.utf8) }

// Distinct asymmetric values catch byte, bit and channel reversal.
// The first two DSF LSB-first bytes 0x48, 0x2C carry 0x12, 0x34.
func left(_ i: Int) -> UInt16 { UInt16(truncatingIfNeeded: 0x1234 + i * 37) }
func right(_ i: Int) -> UInt16 { UInt16(truncatingIfNeeded: 0xAC83 + i * 61) }
func byte(_ x: UInt8, lsb: Bool) -> UInt8 {
    if !lsb { return x }
    var result: UInt8 = 0
    for bit in 0..<8 { result |= ((x >> bit) & 1) << (7 - bit) }
    return result
}
func dsf(_ bits: Int, lsb: Bool = true, hz: UInt32 = 2_822_400) -> Data {
    let blocks = (bits + 32767) / 32768
    let end = UInt64(92 + 8192 * blocks)
    let id3 = tag("ID3") + Data(repeating: 0x77, count: 200)
    var d = tag("DSD ") + le(UInt64(28)) + le(end + UInt64(id3.count)) + le(end)
    d += tag("fmt ") + le(UInt64(52))
    for x: UInt32 in [1, 0, 2, 2, hz, lsb ? 1 : 8] { d += le(x) }
    d += le(UInt64(bits)) + le(UInt32(4096)) + le(UInt32(0))
    d += tag("data") + le(UInt64(12 + 8192 * blocks))
    for block in 0..<blocks {
        for channel in [left, right] {
            for i in 0..<2048 {
                let index = block * 2048 + i
                let value = index * 16 < bits ? channel(index) : 0
                d.append(byte(UInt8(value >> 8), lsb: lsb))
                d.append(byte(UInt8(truncatingIfNeeded: value), lsb: lsb))
            }
        }
    }
    return d + id3
}
func chunk(_ id: String, _ data: Data) -> Data {
    var s = tag(id) + be(UInt64(data.count)) + data
    if data.count % 2 != 0 { s.append(0) }
    return s
}
func dff(_ frames: Int, hz: UInt32 = 2_822_400, compression: String = "DSD ",
         pair: String = "SLFTSRGT", half: Bool = false) -> Data {
    var properties = tag("SND ") + chunk("FS  ", be(hz))
    properties += chunk("CHNL", be(UInt16(2)) + tag(pair))
    properties += chunk("CMPR", tag(compression) + Data([0]))
    var stream = Data()
    for i in 0..<frames {
        stream.append(UInt8(left(i) >> 8))
        stream.append(UInt8(right(i) >> 8))
        if half && i == frames - 1 { break }
        stream.append(UInt8(truncatingIfNeeded: left(i)))
        stream.append(UInt8(truncatingIfNeeded: right(i)))
    }
    var body = tag("DSD ") + chunk("FVER", be(UInt32(0x01050000)))
    body += chunk("PROP", properties)
    body += chunk("JUNK", Data([1, 2, 3]))
    body += chunk("DSD ", stream)
    body += chunk("ID3 ", Data(repeating: 0x81, count: 19))
    return chunk("FRM8", body)
}
func file(_ data: Data, ext: String) throws -> String {
    let url = dir.appendingPathComponent("fixture." + ext)
    try data.write(to: url, options: .atomic)
    return url.path
}
func verify(_ data: Data, ext: String, rate: Double, bits: Int) throws {
    let path = try file(data, ext: ext)
    let length = (bits + 15) / 16
    for seek in [0, 1, 2046, 2048, 32765, length - 1, length, length + 10] {
        let reader = try DoPReader(path: path, offset: Double(seek) / rate)
        precondition(reader.rate == rate && reader.totalFrames == length)
        precondition(reader.remainingFrames == max(0, length - seek))
        var samples = [UInt16](repeating: 0xCAFE, count: 80002)
        var index = seek
        for n in [0, 1, 15, 2031, 2, 4095, 39999, 40000] {
            samples[n * 2] = 0xCAFE
            let delivered = try reader.read(&samples, frames: n)
            precondition(samples[n * 2] == 0xCAFE)
            precondition(delivered == min(n, max(0, length - index)))
            for i in 0..<delivered {
                let mask = UInt16.max << max(0, 16 - (bits - index * 16))
                precondition(samples[i*2] == (left(index) & mask) | (0x6969 & ~mask))
                precondition(samples[i*2+1] == (right(index) & mask) | (0x6969 & ~mask))
                index += 1
            }
            precondition(reader.remainingFrames == max(0, length - index))
        }
        precondition(reader.remainingFrames == 0)
    }
}
func rejects(_ data: Data, ext: String = "dsf", offset: Double = 0) throws {
    let path = try file(data, ext: ext)
    do {
        _ = try DoPReader(path: path, offset: offset)
        fatalError("unexpectedly accepted malformed or unsupported file")
    } catch {
        precondition(!error.localizedDescription.isEmpty)
    }
}

let n = 41279
let a = dsf(n * 16)
precondition(a[92] == 0x48 && a[93] == 0x2C)
try verify(a, ext: "dsf", rate: 176400, bits: n * 16)
try verify(dsf(32769, lsb: false, hz: 11_289_600), ext: "DSF", rate: 705600, bits: 32769)
try verify(dsf(65536, hz: 5_644_800), ext: "dsf", rate: 352800, bits: 65536)
try verify(dff(n), ext: "dff", rate: 176400, bits: n * 16)
try verify(dff(n, hz: 5_644_800, half: true), ext: "DFF", rate: 352800, bits: n * 16 - 8)
try verify(dff(1, hz: 11_289_600), ext: "dff", rate: 705600, bits: 16)
try rejects(a, offset: -.infinity)
try rejects(a, offset: .nan)
try rejects(a, offset: -1)
try rejects(a.prefix(91))
try rejects(a.dropLast(1))
try rejects(a, ext: "dff")
try rejects(dsf(16, hz: 22_579_200))
try rejects(dff(3, hz: 3_072_000), ext: "dff")
try rejects(dff(3, compression: "DST "), ext: "dff")
try rejects(dff(3, pair: "SRGTSLFT"), ext: "dff")
try rejects(dff(3).dropLast(), ext: "dff")
var malformed = dff(4)
malformed.replaceSubrange(20..<28, with: be(UInt64.max))
try rejects(malformed, ext: "dff")
for (index, payload) in [(44, le(UInt32(1))), (52, le(UInt32(6))), (60, le(UInt32(4))),
                         (64, le(UInt64.max)), (64, le(UInt64(0))), (72, le(UInt32(0))),
                         (20, le(UInt64(100))), (84, le(UInt64.max))] {
    var broken = a
    broken.replaceSubrange(index..<(index + payload.count), with: payload)
    try rejects(broken)
}
// Simulate a network share file being truncated after its format was read.
let changing = try file(a, ext: "dsf")
let reader = try DoPReader(path: changing, offset: 0)
let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: changing))
try handle.truncate(atOffset: 130000)
try handle.close()
var samples = [UInt16](repeating: 0, count: n * 2)
do {
    _ = try reader.read(&samples, frames: n)
    fatalError("truncated file should fail")
} catch {}
print("Verified stereo DSF and DFF, DSD64/128/256, LSB/MSB, bit order, seek, block alignment, tails, metadata, malformed input and truncation.")
