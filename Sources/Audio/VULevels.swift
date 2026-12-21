import Foundation

/// One history per output session. The decoder can be a whole album ahead of
/// the DAC. Store only the meter envelope, indexed by absolute stereo frame.
/// Neither the history nor its lock is accessed from a Core Audio callback.
final class VULevels {
    typealias Pair = SIMD2<Double>
    private let step: Int
    private let group: Int
    private let lock = NSLock()
    private var history: [SIMD2<Float>]
    private var written = 0

    // The producer alone owns the integrator and unfinished 10 ms window.
    private var remaining: Int
    private var sum = Pair.zero, position = Pair.zero, velocity = Pair.zero
    private var density = Pair.zero, prior = Pair.zero, older = Pair.zero
    private var words = 0

    init(rate: Double, capacity: Int) {
        step = max(1, Int((rate / 100).rounded()))
        remaining = step
        group = max(1, Int((rate / 88200).rounded()))
        history = Array(repeating: .zero, count: capacity / step + 4)
    }

    // Only completed frames determine the reading. Interpolate between past
    // positions, never into a preloaded song or across a new session/seek.
    func level(played: UInt64) -> Pair {
        let n = Int(played) / step
        guard n > 0 else { return .zero }
        return lock.withLock {
            guard n <= written, written - n < history.count - 1 else { return .zero }
            let a = Pair(history[(n - 1) % history.count])
            let b = Pair(history[n % history.count])
            return a + (b - a) * (Double(Int(played) % step) / Double(step))
        }
    }

    func append(_ block: SampleBlock, count: Int) {
        var start = 0
        while start < count {
            let end = min(start + remaining, count)
            if let pcm = block.pcm {
                for i in start..<end {
                    sum += Pair(abs(Double(pcm[2*i])), abs(Double(pcm[2*i+1])))
                }
            } else if let integer = block.integers {
                // The decoder left-aligns all integer formats in signed 32-bit words.
                var total = Pair.zero
                for i in start..<end {
                    total += Pair(abs(Double(integer[2*i])), abs(Double(integer[2*i+1])))
                }
                sum += total / 2147483648.0
            } else if let dsd = block.words {
                // Read the DSD payload before the HAL adds DoP markers. Average
                // bit density at 88.2 kHz, then low-pass before rectification.
                // 50% modulation is DSD's nominal full-scale sine amplitude.
                for i in start..<end {
                    density += Pair(Double(dsd[2*i].nonzeroBitCount - 8), Double(dsd[2*i+1].nonzeroBitCount - 8))
                    words += 1
                    if words == group {
                        let sample = density + prior * 2 + older
                        sum += Pair(abs(sample.x), abs(sample.y)) / 16
                        older = prior
                        prior = density
                        density = .zero
                        words = 0
                    }
                }
            }
            remaining -= end - start
            start = end
            if remaining == 0 {
                // Mean rectified amplitude, calibrated to sine peak. A damped
                // moving coil reaches about 99% in 300 ms, independent of UI fps.
                let target = Pair(sum.x.isFinite ? sum.x : 0, sum.y.isFinite ? sum.y : 0) * (.pi / (2 * Double(step)))
                for _ in 0..<4 {
                    velocity += ((target - position) * 182.25 - velocity * 21.87) * 0.0025
                    position += velocity * 0.0025
                }
                lock.withLock {
                    written += 1
                    history[written % history.count] = SIMD2<Float>(position)
                }
                remaining = step
                sum = .zero
            }
        }
    }
}
