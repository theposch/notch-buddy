import Foundation
import Testing
@testable import NotchBuddy

/// Finding a song's beat from how loud it is from moment to moment.
@MainActor
struct BeatTrackerTests {
    /// A drum machine: a short low thump on every beat, with a quiet hiss throughout.
    func thumps(bpm: Double, seconds: Double, rate: Double = 44_100, startingAt first: Double = 0.1) -> [Float] {
        var samples = [Float](repeating: 0, count: Int(seconds * rate))
        var seed: UInt32 = 7
        for i in samples.indices {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            samples[i] = (Float(seed >> 8) / Float(1 << 24) - 0.5) * 0.004
        }
        var at = first
        while at < seconds {
            let start = Int(at * rate)
            for i in 0..<Int(0.08 * rate) where start + i < samples.count {
                let t = Double(i) / rate
                samples[start + i] += Float(sin(2 * .pi * 70 * t) * exp(-t * 45)) * 0.8
            }
            at += 60 / bpm
        }
        return samples
    }

    func track(_ samples: [Float], rate: Double = 44_100) -> BeatTracker.Beat? {
        var tracker = BeatTracker(sampleRate: rate)
        // In pieces, the way sound arrives.
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + 512)
            _ = tracker.take(Array(samples[i..<end]))
            i = end
        }
        return tracker.beat
    }

    @Test(arguments: [84.0, 96, 120, 128, 140])
    func findsTheTempo(bpm: Double) {
        let beat = track(thumps(bpm: bpm, seconds: 12))
        #expect(beat != nil)
        #expect(abs((beat?.bpm ?? 0) - bpm) < 2)
    }

    /// Very fast music may be danced at half speed, which is still in time.
    @Test func fastMusicIsInTimeEitherWay() {
        let bpm = track(thumps(bpm: 174, seconds: 12))?.bpm ?? 0
        #expect(abs(bpm - 174) < 2 || abs(bpm - 87) < 1)
    }

    @Test func findsWhereTheBeatFalls() {
        // Thumps at 0.1s, 0.6s, … 11.6s; the sound ends at 12s, so the last one was 0.4s ago.
        let beat = track(thumps(bpm: 120, seconds: 12))
        let period = 0.5
        let off = abs(((beat?.ago ?? 9) - 0.4).truncatingRemainder(dividingBy: period))
        #expect(min(off, period - off) < 0.04)
    }

    @Test func silenceAndNoiseHaveNoBeat() {
        #expect(track([Float](repeating: 0, count: 44_100 * 8)) == nil)
        #expect(track(thumps(bpm: 120, seconds: 8, startingAt: 100)) == nil)   // only the hiss
    }

    @Test func worksAtAnotherSampleRate() {
        let beat = track(thumps(bpm: 100, seconds: 12, rate: 48_000), rate: 48_000)
        #expect(abs((beat?.bpm ?? 0) - 100) < 2)
    }



    @Test func clawdsPageTakesTheBeat() throws {
        let page = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Resources/clawd.html"), encoding: .utf8)
        #expect(page.contains("window.setBeat = "))
        #expect(page.contains("window.setFeel = "))
        // Every move a feel asks for is one the page has.
        for move in ["headbang", "dj", "equalizer", "speakers", "robot", "disco", "twirl"] {
            #expect(page.contains("defNew(\"\(move)\""))
        }
    }
}

/// The song's energy picks his dance; its tempo is only his clock.
struct FeelTests {
    typealias T = BeatTracker
    func heard(under: Double = 0, bass: Double = 0.4, punch: Double, level: Double = 0.8, usual: Double = 0.8) -> T.Heard {
        T.Heard(level: level, usual: usual, under: under, bass: bass, punch: punch)
    }

    /// How hard the music hits sets where he starts; tempo has no say in it.
    @Test func energyComesFromHowHardItHits() {
        #expect(T.feel(heard(bass: 0.3, punch: T.softPunch)) == .low)                        // soft music, however fast
        #expect(T.feel(heard(punch: (T.softPunch + T.hardPunch) / 2)) == .mid)
        #expect(T.feel(heard(bass: 0.5, punch: T.softPunch + (T.hardPunch - T.softPunch) * 0.7)) == .high)
        #expect(T.feel(heard(bass: 0.6, punch: T.hardPunch)) == .peak)
    }

    /// The same song, further under its own loudest: he comes down with it.
    @Test func aVerseSitsUnderItsChorus() {
        let chorus = heard(bass: 0.6, punch: T.hardPunch), verse = heard(under: 0.2, bass: 0.6, punch: T.hardPunch)
        #expect(T.feel(chorus) == .peak)
        #expect(T.feel(verse) < T.feel(chorus))
        #expect(T.energy(heard(under: 0.35, punch: T.hardPunch)) < T.energy(heard(under: 0.1, punch: T.hardPunch)))
    }

    @Test func aBreakdownIsAHushAndTheLineHolds() {
        #expect(T.feel(heard(punch: T.hardPunch, level: 0.3, usual: 0.7)) == .hush)           // the song dropped away
        #expect(T.feel(heard(punch: T.softPunch, level: 0.1, usual: 0.2)) != .hush)           // quiet all along isn't a drop
        // On the line between two: he stays with what he's doing.
        let e = heard(bass: 0.6, punch: T.softPunch + (T.hardPunch - T.softPunch) * 0.36)      // energy just over 0.55
        #expect(abs(T.energy(e) - 0.55) < 0.04)
        #expect(T.feel(e, was: .mid) == .mid)
        #expect(T.feel(e, was: .high) == .high)
    }

    /// A click track, loud then nearly silent: the level follows, and the quiet part reads as a hush.
    @Test func hearsHowLoudItIs() {
        var tracker = BeatTracker(sampleRate: 44_100)
        func clicks(seconds: Double, gain: Float) -> [Float] {
            let period = Int(44_100 * 60.0 / 120)
            return (0..<Int(44_100 * seconds)).map { i in
                let p = i % period
                return gain * (0.3 * sin(Float(i) * 0.05) + (p < 2_000 ? 0.7 * sin(Float(p) * 0.4) * (1 - Float(p) / 2_000) : 0))
            }
        }
        _ = clicks(seconds: 14, gain: 0.9).withUnsafeBufferPointer { tracker.take($0, stride: 1) }
        let loud = tracker.beat
        #expect(loud != nil && loud!.level > 0.3)
        _ = clicks(seconds: 4, gain: 0.02).withUnsafeBufferPointer { tracker.take($0, stride: 1) }
        if let quiet = tracker.beat {
            #expect(quiet.level < loud!.level)
            #expect(quiet.feel == .hush)
        }
    }
}
