import AudioToolbox
import CoreAudio
import Foundation
import os

/// The beat of the song that's playing: how fast, when a beat last landed, and how much is going on.
struct Beat: Equatable, Sendable {
    /// Beats per minute.
    var bpm: Double
    /// When a beat landed.
    var at: Date
    /// The song's energy right now, which picks Clawd's dance.
    var feel = BeatTracker.Feel.mid
    /// How loud it is right now, 0 to 1 against the loudest this music gets.
    var level = 0.5
}

/// "Dance in time with the song" (Settings > General, under Spotify in the notch). Off until you
/// switch it on, and macOS asks first. Notch Buddy then listens to what Spotify plays, only while a
/// song is playing, and only to measure how loud it is from moment to moment. Nothing is recorded.
enum Beats {
    static let setting = "spotifyBeat"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }
    /// Needs the sound taps that came with macOS 14.2.
    static var canListen: Bool { if #available(macOS 14.2, *) { true } else { false } }
    /// To watch it work: log stream --predicate 'subsystem == "local.notchbuddy" AND category == "beat"'
    static let log = Logger(subsystem: "local.notchbuddy", category: "beat")
}

/// Listens to Spotify through a Core Audio tap and reports the beat about twice a second.
final class BeatListener: @unchecked Sendable {
    private let onBeat: @Sendable (Beat?) -> Void
    private let queue = DispatchQueue(label: "beat")
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var tracker = BeatTracker(sampleRate: 48_000)
    private var outputWatch: AudioObjectPropertyListenerBlock?
    private var loudest: Float = 0
    private var said = Date.distantPast

    private static let defaultOutput = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    init(onBeat: @escaping @Sendable (Beat?) -> Void) {
        self.onBeat = onBeat
    }

    /// False when this Mac can't do it (before macOS 14.2) or the sound system says no.
    func start() -> Bool {
        guard #available(macOS 14.2, *), open() else { return false }
        // Headphones plugged in or out: listen to the new output instead.
        let watch: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.close()
            if #available(macOS 14.2, *) { _ = self.open() }
        }
        outputWatch = watch
        var address = Self.defaultOutput
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, watch)
        return true
    }

    func stop() {
        if let outputWatch {
            var address = Self.defaultOutput
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, outputWatch)
        }
        outputWatch = nil
        queue.sync { close() }
    }

    @available(macOS 14.2, *)
    private func open() -> Bool {
        // Only what Spotify plays, mixed to stereo: a call or a video in another app isn't heard at all.
        // Private: no other app sees this tap.
        let players = Self.spotifyProcesses()
        guard !players.isEmpty else { Beats.log.notice("Spotify isn't making any sound yet"); return false }
        let description = CATapDescription(stereoMixdownOfProcesses: players)
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        let made = AudioHardwareCreateProcessTap(description, &tap)
        guard made == noErr else { Beats.log.error("couldn't tap the Mac's sound: \(made, privacy: .public)"); return false }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddress = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                                       mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &size, &format) == noErr,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              let output = Self.outputUID() else { Beats.log.error("the tap's sound isn't in a form we read"); close(); return false }
        Beats.log.notice("listening at \(format.mSampleRate, privacy: .public) Hz, \(format.mChannelsPerFrame, privacy: .public) channels")
        tracker = BeatTracker(sampleRate: format.mSampleRate)

        // A tap is heard through a device made for it, which follows the real output's clock.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch Buddy beat",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        let built = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard built == noErr else { Beats.log.error("couldn't make the listening device: \(built, privacy: .public)"); close(); return false }

        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
            self?.hear(input)
        }
        guard status == noErr, AudioDeviceStart(device, proc) == noErr else { Beats.log.error("couldn't start listening: \(status, privacy: .public)"); close(); return false }
        return true
    }

    /// The next few milliseconds of sound: the first channel goes to the beat tracker.
    private func hear(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let buffer = buffers.first, let data = buffer.mData else { return }
        let channels = max(1, Int(buffer.mNumberChannels))
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)
        var peak: Float = 0
        for i in Swift.stride(from: 0, to: count, by: channels * 8) { peak = max(peak, abs(samples[i])) }
        loudest = max(loudest, peak)
        guard tracker.take(samples, stride: channels) else { return }
        let now = Date()
        // Every ten seconds, a line for the log: is any sound arriving, and what tempo was found.
        if now.timeIntervalSince(said) >= 10 {
            Beats.log.notice("loudest \(self.loudest, privacy: .public), tempo \(self.tracker.beat?.bpm ?? 0, privacy: .public), feel \(self.tracker.beat?.feel.rawValue ?? "none", privacy: .public), \(self.tracker.feelNumbers, privacy: .public)")
            said = now; loudest = 0
        }
        onBeat(tracker.beat.map { Beat(bpm: $0.bpm, at: now.addingTimeInterval(-$0.ago), feel: $0.feel, level: $0.level) })
    }

    func newSong() { queue.async { self.tracker.newSong() } }

    private func close() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    /// Spotify, as the sound system knows it (the app and its helpers each count as one).
    private static func spotifyProcesses() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else { return [] }
        return all.filter { process in
            var name = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var bundle: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(process, &name, 0, nil, &length, &bundle) == noErr, let bundle else { return false }
            return (bundle.takeRetainedValue() as String).hasPrefix(Spotify.bundleID)
        }
    }

    /// The name the sound system knows the current output (speakers, headphones) by.
    private static func outputUID() -> String? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var output = defaultOutput
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &output, 0, nil, &size, &id) == noErr else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }
}
