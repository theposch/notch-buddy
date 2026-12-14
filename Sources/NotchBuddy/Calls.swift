import CoreAudio
import CoreGraphics
import Foundation

/// Knowing you're on a call, planned or not, or showing your screen to a room: some app has the microphone open. macOS tells any app
/// that much without asking permission, and nothing is listened to. Zoom, Meet, Teams, FaceTime and
/// huddles all show up this way; so do dictation and voice memos, which are as good a reason to keep still.
enum Calls {
    /// What Notch Buddy does while you're on a call (Settings > General).
    enum During: String, CaseIterable {
        case nothing, quiet, hide

        var title: String {
            switch self {
            case .nothing: "Carry on"
            case .quiet: "Stay quiet"
            case .hide: "Hide the notch"
            }
        }
    }

    static var during: During {
        During(rawValue: UserDefaults.standard.string(forKey: "duringCall") ?? "") ?? .quiet
    }

    /// On a call or presenting, and you want something done about it.
    static var matter: Bool { during != .nothing && (inOne || presenting) }

    /// Your screen is mirrored to another display: a projector, a TV, AirPlay. Whatever shows in the
    /// notch, the room sees too.
    static var presenting: Bool {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 8)
        guard CGGetOnlineDisplayList(8, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsInMirrorSet($0) != 0 }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var last = (at: Date.distantPast, answer: false)

    /// True while another app has the microphone open. Asked often, so the answer is kept for two seconds.
    static var inOne: Bool {
        lock.withLock {
            if Date().timeIntervalSince(last.at) > 2 { last = (Date(), micInUse()) }
            return last.answer
        }
    }

    private static func micInUse() -> Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        // Every app that's doing anything with sound; is one of them, other than us, taking sound in?
        if #available(macOS 14.2, *) {
            let me = getpid()
            for process in list(system, kAudioHardwarePropertyProcessObjectList) {
                guard number(process, kAudioProcessPropertyIsRunningInput) != 0,
                      pid_t(number(process, kAudioProcessPropertyPID)) != me else { continue }
                return true
            }
            return false
        }
        // Before that: is a microphone running? (A device that only takes sound in; one that also plays,
        // like a headset, would say yes to music.)
        for device in list(system, kAudioHardwarePropertyDevices) {
            guard streams(device, kAudioObjectPropertyScopeInput) > 0, streams(device, kAudioObjectPropertyScopeOutput) == 0,
                  number(device, kAudioDevicePropertyTransportType) != kAudioDeviceTransportTypeAggregate else { continue }
            if number(device, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0 { return true }
        }
        return false
    }

    private static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func streams(_ device: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }
}
