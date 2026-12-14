import Foundation
import Testing
@testable import NotchBuddy

/// Your calendar: which meeting gets a heads-up, what the notch says, and when to keep quiet.
@MainActor
@Suite(.serialized)
struct MeetingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func meeting(_ title: String, in minutes: Double, lasting: Double = 30) -> Meeting {
        let start = now.addingTimeInterval(minutes * 60)
        return Meeting(id: title, title: title, start: start, end: start.addingTimeInterval(lasting * 60))
    }

    @Test func headsUpOnlyInsideTheWindow() {
        let list = [meeting("Standup", in: 4), meeting("Review", in: 40)]
        #expect(Meetings.startingSoon(list, now: now, within: 5)?.title == "Standup")
        #expect(Meetings.startingSoon(list, now: now, within: 2) == nil)
        // One that began a few minutes ago is in progress, not news.
        #expect(Meetings.startingSoon([meeting("Standup", in: -3)], now: now, within: 5) == nil)
        // Opening the laptop a few seconds late still counts.
        #expect(Meetings.startingSoon([meeting("Standup", in: -0.5)], now: now, within: 5) != nil)
    }

    @Test func saysHowLong() {
        #expect(Meetings.headsUp(meeting("Standup", in: 5), now: now) == "Standup in 5m")
        #expect(Meetings.headsUp(meeting("Standup", in: 0.4), now: now) == "Standup in 1m")
        #expect(Meetings.headsUp(meeting("Standup", in: 0), now: now) == "Standup now")
        #expect(Meetings.headsUp(meeting("Quarterly planning with everyone", in: 2), now: now) == "Quarterly plannin\u{2026} in 2m")
    }

    @Test func knowsWhenYoureInOne() {
        let list = [meeting("Standup", in: -10), meeting("Review", in: 40)]
        #expect(Meetings.current(list, now: now)?.title == "Standup")
        #expect(Meetings.current([meeting("Done", in: -60)], now: now) == nil)
        #expect(Meetings.current([meeting("Later", in: 1)], now: now) == nil)
    }

    @Test func quietInAMeetingOnlyWhenAsked() {
        let defaults = UserDefaults.standard
        defer {
            Quiet.inMeeting = false
            defaults.removeObject(forKey: Meetings.setting)
            defaults.removeObject(forKey: Meetings.quietSetting)
        }
        Quiet.inMeeting = true
        defaults.set(false, forKey: Meetings.setting)
        #expect(!(Quiet.inMeeting && Meetings.isOn && Meetings.quietWanted))
        defaults.set(true, forKey: Meetings.setting)
        #expect(Quiet.inMeeting && Meetings.isOn && Meetings.quietWanted)
        defaults.set(false, forKey: Meetings.quietSetting)
        #expect(!(Quiet.inMeeting && Meetings.isOn && Meetings.quietWanted))
    }

    @Test func theMessageIsListedAndRingsTheBell() {
        #expect(Notice.Kind.listed.contains(.meetingSoon))
        #expect(Notice(kind: .meetingSoon, word: "Standup in 5m").animation == "bell")
        #expect(Notice.Kind.meetingSoon.limit?.standard == 5)
        #expect(Prefs.DuringFocus(rawValue: "hide") == .hide)
    }

    @Test func theNotchSaysIt() {
        let model = NotchModel()
        model.live = false
        model.post([Notice(kind: .meetingSoon, word: "Standup in 5m")], for: nil)
        #expect(model.rightText == "Standup in 5m")
        #expect(model.reaction?.kind == .meetingSoon)
    }
}

/// On a call: an app has the microphone open.
@Suite(.serialized)
struct CallTests {
    @Test func whatHappensDuringACallIsYourChoice() {
        let defaults = UserDefaults.standard, before = defaults.string(forKey: "duringCall")
        defer { defaults.set(before, forKey: "duringCall") }
        defaults.removeObject(forKey: "duringCall")
        #expect(Calls.during == .quiet)                 // unless you say otherwise
        defaults.set("hide", forKey: "duringCall")
        #expect(Calls.during == .hide)
        defaults.set("nothing", forKey: "duringCall")
        #expect(Calls.during == .nothing)
        #expect(!Calls.matter)                          // "Carry on": a call changes nothing, whether or not there is one
    }

    @Test func quietSaysWhy() {
        let defaults = UserDefaults.standard, before = defaults.string(forKey: "duringCall")
        defer { defaults.set(before, forKey: "duringCall"); Quiet.inMeeting = false }
        defaults.set("nothing", forKey: "duringCall")       // so a real call during the tests doesn't count
        guard !Focus.isOn else { return }
        Quiet.inMeeting = false
        #expect(Quiet.reason == nil || !Meetings.isOn)
        if Meetings.isOn, Meetings.quietWanted {
            Quiet.inMeeting = true
            #expect(Quiet.reason == "Quiet: in a meeting")
            #expect(Quiet.isOn)
        }
    }

    @Test func calendarsCanBeLeftOut() {
        let defaults = UserDefaults.standard, before = defaults.stringArray(forKey: Meetings.skipSetting)
        defer { defaults.set(before, forKey: Meetings.skipSetting) }
        defaults.removeObject(forKey: Meetings.skipSetting)
        #expect(Meetings.skipped.isEmpty)                  // every calendar counts until you say otherwise
        defaults.set(["team-holidays"], forKey: Meetings.skipSetting)
        #expect(Meetings.skipped == ["team-holidays"])
    }

    @Test func askingIsQuickAndSteady() {
        // Asked at every sound and every few seconds: the answer comes from memory within two seconds.
        let first = Calls.inOne
        let start = Date()
        for _ in 0..<1_000 { #expect(Calls.inOne == first) }
        #expect(Date().timeIntervalSince(start) < 0.5)
    }
}
