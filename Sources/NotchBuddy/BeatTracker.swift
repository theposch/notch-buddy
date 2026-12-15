import Foundation

/// Finds the beat in music: how fast it is, and when the last beat landed.
/// It only ever looks at how loud the sound is from moment to moment; nothing is kept or recorded.
///
/// How: the sound is boiled down to a "loudness" figure 100 times a second. A beat is where loudness
/// jumps. Jumps that keep coming back the same distance apart give the tempo, and where they line up
/// gives the moment of the beat.
struct BeatTracker {
    struct Beat: Equatable {
        /// Beats per minute.
        var bpm: Double
        /// How many seconds before the newest sound the last beat landed.
        var ago: Double
        /// How much is going on in the music right now, which picks Clawd's dance.
        var feel = Feel.mid
        /// How loud it is right now, 0 (nearly silent) to 1 (as loud as this music gets).
        var level = 0.5
        /// How much of the sound is bass, 0 to 1.
        var bass = 0.0
    }

    /// The tempo is only Clawd's clock. What he dances is decided by the song's energy, and it changes
    /// when the song does: a quiet verse, a loud chorus, a breakdown, the moment it all comes back in.
    enum Feel: String, Sendable, Comparable {
        /// The song has dropped right away for a moment (a breakdown, a pause).
        case hush
        /// A soft passage, or soft music.
        case low
        /// Moving along.
        case mid
        /// A loud, full passage.
        case high
        /// As big as this song gets, and hitting hard.
        case peak

        private var rank: Int { [.hush, .low, .mid, .high, .peak].firstIndex(of: self)! }
        static func < (a: Feel, b: Feel) -> Bool { a.rank < b.rank }
    }

    /// What was measured, all of it independent of the volume you play at.
    struct Heard: Equatable, Sendable {
        /// Loudness right now and over the last eight seconds, 0 to 1 against the loudest it has been.
        var level = 0.0, usual = 0.0
        /// How far under this song's own loudest passages it is right now, 0 (at the top) upwards.
        var under = 0.0
        /// How much of the sound is bass, 0 to 1.
        var bass = 0.0
        /// How hard the beats hit: the average jump in loudness. Soft, flowing music is low; drums are high.
        var punch = 0.0
    }

    /// How hard music hits, from soft (0) to pounding (1). Set by replaying the loudness figures of 60 real tracks.
    static let softPunch = 0.2, hardPunch = 0.5

    /// One number for the energy, 0 to 1: how hard the music hits in itself (so soft music stays soft all
    /// through), brought down by how far this passage sits under the song's loudest (a verse against its chorus).
    static func energy(_ heard: Heard) -> Double {
        let hit = min(1, max(0, (heard.punch - softPunch) / (hardPunch - softPunch)))
        let drive = min(1, 0.7 * hit + 0.3 * min(1, heard.bass / 0.6))
        return drive * (1 - 0.6 * min(1, heard.under / 0.35))
    }

    /// Picks the feel. Whatever he's doing now holds a little past its edge, so a song on the line doesn't flip him about.
    static func feel(_ heard: Heard, was: Feel = .mid) -> Feel {
        if heard.usual > 0.3, heard.level < heard.usual * 0.6 { return .hush }
        let e = energy(heard), hold = 0.04
        let edges: [(Feel, Double)] = [(.low, 0.3), (.mid, 0.55), (.high, 0.8)]
        for (feel, edge) in edges where e < edge + (was <= feel ? hold : -hold) { return feel }
        return .peak
    }

    /// Loudness figures per second.
    static let rate = 100.0
    /// The tempos it looks for.
    static let slowest = 60.0, fastest = 180.0
    /// How much music it looks back over.
    private static let memory = Int(rate * 12)
    /// How much it counts that the music also repeats one, two and three beats on.
    private static let multiples: [Float] = [1, 0.8, 0.6]

    private let sampleRate: Double
    private let hop: Int
    /// The low notes (bass and kick drum) carry the beat in most music, so they count on their own too.
    private let smoothing: Float
    private var low: Float = 0
    private var lowSum: Float = 0, fullSum: Float = 0, counted = 0
    private var lastLow: Float = 0, lastFull: Float = 0
    /// How much louder each moment was than the one before, newest last.
    private var jumps: [Float] = []
    private var sinceLook = 0
    /// The tempo we've settled on.
    private var settled: Double?
    /// How strongly this song has repeated at each distance so far, how many looks that's from, and how
    /// many looks running another tempo has beaten the one he's on.
    private var evidence: [Float] = []
    private var looks = 0, lead = 0
    /// Loudness right now and over the last while, and how much of the sound is bass.
    private var levelNow = 0.0, levelUsual = 0.0, bass = 0.0, peak = -60.0
    /// Loudness over the last second, the top it has reached in this song, and how hard the beats hit.
    private var levelSecond = 0.0, songTop = 0.0, punch = 0.0
    /// The feel we've settled on, and one that may replace it if it lasts two seconds.
    private var feel = Feel.mid
    private var nextFeel: (feel: Feel, seen: Int)?

    private(set) var beat: Beat?
    /// The measurements behind the feel, for the log.
    var feelNumbers: String { String(format: "level %.2f usual %.2f under %.2f bass %.2f punch %.3f", levelNow, levelUsual, max(0, songTop - levelSecond), bass, punch) }

    /// A new song: forget the last one's tempo and how loud it got. (The volume mark stays: that's your Mac, not the song.)
    mutating func newSong() {
        jumps = []; sinceLook = 0; settled = nil; evidence = []; looks = 0; lead = 0; beat = nil
        songTop = levelSecond; feel = .mid; nextFeel = nil
    }

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        hop = max(1, Int((sampleRate / Self.rate).rounded()))
        smoothing = Float(1 - exp(-2 * Double.pi * 180 / sampleRate))
        jumps.reserveCapacity(Self.memory + 1)
    }

    /// Takes the next stretch of sound (one channel). Returns true when it has a fresh answer in `beat`.
    mutating func take(_ samples: UnsafeBufferPointer<Float>, stride step: Int = 1) -> Bool {
        var fresh = false
        var i = 0
        while i < samples.count {
            let s = samples[i]
            low += smoothing * (s - low)
            lowSum += low * low
            fullSum += s * s
            counted += 1
            if counted == hop {
                let l = log(lowSum / Float(hop) + 1e-7), f = log(fullSum / Float(hop) + 1e-7)
                let decibels = 10 * log10(Double(fullSum) / Double(hop) + 1e-9)
                // Measured against the loudest it has been lately, so the volume you play at doesn't matter:
                // 1 is as loud as this music gets, 0 is 30 dB under that. The mark eases down 1 dB every ten seconds.
                peak = max(decibels, peak - 0.001)
                let loud = min(1, max(0, (decibels - peak + 30) / 30))
                levelNow += (loud - levelNow) / 30          // settles in about a third of a second
                levelUsual += (loud - levelUsual) / 800      // and over about eight seconds
                bass += (min(1, Double(lowSum / (fullSum + 1e-9))) - bass) / 300
                levelSecond += (loud - levelSecond) / 100
                // The song's top eases down slowly, so one loud moment doesn't set the bar for good.
                songTop = max(levelSecond, songTop - 0.00005)
                let jump = max(0, l - lastLow) + 0.5 * max(0, f - lastFull)
                lastLow = l; lastFull = f
                lowSum = 0; fullSum = 0; counted = 0
                if take(jump: jump) { fresh = true }
            }
            i += step
        }
        return fresh
    }

    /// Takes the next jump in loudness (there are 100 a second). The sound itself has already been boiled
    /// down to these, so music kept in the listening log can be run through again.
    mutating func take(jump: Float) -> Bool {
        jumps.append(jump)
        punch += (Double(min(jump, 3)) - punch) / 400
        if jumps.count > Self.memory { jumps.removeFirst(jumps.count - Self.memory) }
        sinceLook += 1
        // A fresh look twice a second, once there's three seconds to go on.
        guard sinceLook >= Int(Self.rate / 2), jumps.count >= Int(Self.rate * 3) else { return false }
        sinceLook = 0
        look()
        return true
    }

    mutating func take(_ samples: [Float]) -> Bool {
        samples.withUnsafeBufferPointer { take($0) }
    }

    private mutating func look() {
        let n = jumps.count
        let total = jumps.reduce(0, +)
        // Silence, or a steady hum: no beat.
        guard total / Float(n) > 0.01 else { beat = nil; settled = nil; lead = 0; return }

        let shortest = Int(Self.rate * 60 / Self.fastest), longest = Int(Self.rate * 60 / Self.slowest)
        // How strongly the music repeats itself at every distance, up to three beats of the slowest tempo.
        // Busy music jumps all the time, so each jump counts against the average one.
        let usual = total / Float(n)
        var spread: Float = 0
        for jump in jumps { spread += (jump - usual) * (jump - usual) }
        spread = spread / Float(n) + 1e-9
        let furthest = (longest + 1) * Self.multiples.count
        if evidence.count != furthest + 1 { evidence = [Float](repeating: 0, count: furthest + 1) }
        // A song keeps its tempo, so what each look finds is added to everything found since the song began.
        // (Not while there's only hiss: a drum hit is ten times the size of anything in that.)
        if (jumps.max() ?? 0) > 0.4 {
            looks += 1
            let share = 1 / Float(min(240, looks))
            let reach = min(furthest, n - 100)
            for lag in (shortest - 1)...furthest {
                var score: Float = 0
                if lag <= reach {
                    for i in lag..<n { score += (jumps[i] - usual) * (jumps[i - lag] - usual) }
                    score /= Float(n - lag) * spread
                }
                evidence[lag] += (score - evidence[lag]) * share
            }
        }
        // A real beat also repeats two and three beats on. A rhythm that only sounds like one (three
        // half-beats, say) doesn't, which is how the two are told apart.
        var scores = [Float](repeating: 0, count: longest + 2)
        var weights = scores
        var best = shortest
        for lag in (shortest - 1)...(longest + 1) {
            for (k, weight) in Self.multiples.enumerated() { scores[lag] += weight * evidence[lag * (k + 1)] }
            guard (shortest...longest).contains(lag) else { continue }
            // Most music sits around 120 beats a minute; between a tempo and its double or half, prefer the nearer.
            let octaves = log2(Self.rate * 60 / Double(lag) / 120)
            weights[lag] = scores[lag] * Float(exp(-0.5 * octaves * octaves / 0.6))
            if weights[lag] > weights[best] { best = lag }
        }
        // Nothing repeating clearly yet: he keeps listening. Once he has a tempo he keeps it while there's music.
        guard settled != nil || scores[best] > 0.15 else { beat = nil; return }

        // Between two whole steps, the true peak is a little to one side.
        let a = scores[best - 1], b = scores[best], c = scores[best + 1]
        let bend = a - 2 * b + c
        let found = Self.rate * 60 / (Double(best) + (bend < 0 ? Double(0.5 * (a - c) / bend) : 0))

        if let now = settled, abs(found - now) / now < 0.04 {
            settled = now * 0.8 + found * 0.2
            lead = 0
        } else if let now = settled {
            // Another tempo has to beat the one he's on clearly, four seconds running, before he moves to it.
            let held = min(longest, max(shortest, Int((Self.rate * 60 / now).rounded())))
            let here = weights[max(shortest, held - 1)...min(longest, held + 1)].max() ?? 0
            lead = weights[best] > here * 1.2 ? lead + 1 : 0
            if lead >= 8 { settled = found; lead = 0 }
        } else {
            settled = found
        }

        guard let bpm = settled else { return }
        // Where the beats fall: the offset whose every-beat steps back through the music hit the most jumps.
        let period = Self.rate * 60 / bpm
        var bestOffset = 0, bestHit: Float = -1
        for offset in 0..<Int(period.rounded(.up)) {
            var hit: Float = 0
            var position = Double(n - 1 - offset)
            while position >= 0 {
                let at = Int(position.rounded())
                hit += jumps[at] + 0.5 * (at > 0 ? jumps[at - 1] : 0) + 0.5 * (at + 1 < n ? jumps[at + 1] : 0)
                position -= period
            }
            if hit > bestHit { bestHit = hit; bestOffset = offset }
        }
        // A change has to last before he follows it, so he doesn't flicker: a second on the way up (a chorus
        // or a drop should land), two on the way down.
        let heard = Heard(level: levelNow, usual: levelUsual, under: max(0, songTop - levelSecond), bass: bass, punch: punch)
        let felt = Self.feel(heard, was: feel)
        if felt == feel { nextFeel = nil }
        else if let next = nextFeel, next.feel == felt {
            if next.seen >= (felt > feel ? 2 : 4) { feel = felt; nextFeel = nil } else { nextFeel = (felt, next.seen + 1) }
        } else { nextFeel = (felt, 1) }
        beat = Beat(bpm: bpm, ago: Double(bestOffset) / Self.rate, feel: feel, level: levelNow, bass: bass)
    }
}
