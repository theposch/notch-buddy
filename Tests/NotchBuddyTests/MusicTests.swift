import Foundation
import Testing
@testable import NotchBuddy

/// The notch and Spotify: when a song shows, how long a paused one stays, and that Claude's work
/// always comes first, in Clawd, the closed notch's right wing and the open notch's size.
@MainActor
struct MusicTests {
    let model: NotchModel = {
        let m = NotchModel()
        m.live = false
        m.keepsAccounts = false
        m.forgetAccounts()
        m.hideIdle = false
        // Plenty of usage left.
        m.takeUsage(["used_percentage": 10.0, "resets_at": Date().timeIntervalSince1970 + 3600])
        return m
    }()
    let start = Date(timeIntervalSince1970: 1_000_000)

    func song(_ state: NowPlaying.State, id: String = "spotify:track:1") -> NowPlaying {
        NowPlaying(id: id, title: "Works On My Machine", artist: "Null Pointer Sisters", album: "Localhost",
                   artworkURL: nil, duration: 208, position: 60, state: state, readAt: start)
    }

    func send(_ name: String, session: String = "s1") {
        let e: [String: Any] = ["session_id": session, "hook_event_name": name, "cwd": "/Users/me/app",
                                "tool_name": "Bash", "tool_input": ["command": "npm test"]]
        model.handle(try! JSONSerialization.data(withJSONObject: e))
    }

    // MARK: When a song shows

    @Test func aPlayingSongShowsAndClawdDances() {
        model.takeSong(song(.playing), now: start)
        #expect(model.music?.title == "Works On My Machine")
        #expect(model.clawdMode == "music")
        #expect(model.rightShowsCover)
        #expect(model.rightText == nil)
        #expect(model.wingWidth == NotchGeometry.wing)
    }

    @Test func aPausedSongStaysFiveMinutesThenGoes() {
        model.takeSong(song(.playing), now: start)
        let paused = start.addingTimeInterval(10)
        model.takeSong(song(.paused), now: paused)
        #expect(model.music?.state == .paused)
        // Paused: Clawd back to his hobbies, and the usage number back in the wing.
        #expect(model.clawdMode != "music")
        #expect(!model.rightShowsCover)
        #expect(model.rightText != nil)

        // Spotify says "still paused" now and then; that doesn't restart the clock.
        model.takeSong(song(.paused), now: paused.addingTimeInterval(240))
        model.expireMusic(now: paused.addingTimeInterval(299))
        #expect(model.music != nil)
        model.expireMusic(now: paused.addingTimeInterval(300))
        #expect(model.music == nil)
        model.takeSong(song(.paused), now: paused.addingTimeInterval(320))
        #expect(model.music == nil)
    }

    @Test func pressingPlayAgainStartsTheClockOver() {
        model.takeSong(song(.playing), now: start)
        model.takeSong(song(.paused), now: start.addingTimeInterval(10))
        model.takeSong(song(.playing), now: start.addingTimeInterval(200))
        let pausedAgain = start.addingTimeInterval(400)
        model.takeSong(song(.paused), now: pausedAgain)
        model.expireMusic(now: pausedAgain.addingTimeInterval(200))
        #expect(model.music != nil)
    }

    @Test func skippingWhilePausedKeepsTheSameClock() {
        model.takeSong(song(.playing), now: start)
        model.takeSong(song(.paused), now: start.addingTimeInterval(10))
        model.takeSong(song(.paused, id: "spotify:track:2"), now: start.addingTimeInterval(60))
        #expect(model.music?.id == "spotify:track:2")
        model.expireMusic(now: start.addingTimeInterval(310))
        #expect(model.music == nil)
    }

    /// Spotify paused before Notch Buddy started (or before you switched this on) isn't news.
    @Test func aSongAlreadyPausedIsNotShown() {
        model.takeSong(song(.paused), now: start)
        #expect(model.music == nil)
    }

    @Test func quittingSpotifyClearsItAtOnce() {
        model.takeSong(song(.playing), now: start)
        model.takeSong(song(.paused), now: start.addingTimeInterval(10))
        model.takeSong(nil, now: start.addingTimeInterval(11))
        #expect(model.music == nil)
        // And a later "paused" from a reopened Spotify doesn't bring it back.
        model.takeSong(song(.paused), now: start.addingTimeInterval(20))
        #expect(model.music == nil)
    }

    // MARK: Claude's work comes first

    /// While a song plays, the closed notch's Clawd keeps dancing through Claude's work.
    /// The right side still says Claude is working, and the cover waits until it's done.
    @Test func dancingCarriesOnThroughWork() {
        model.takeSong(song(.playing), now: start)
        send("UserPromptSubmit")
        #expect(model.clawdMode == "music")
        #expect(!model.rightShowsCover)
        #expect(model.rightText?.contains("Working") == true || model.rightText?.hasSuffix("%") == true)
    }

    /// Paused: Clawd works again.
    @Test func pausedMeansWorkingAgain() {
        model.takeSong(song(.playing), now: start)
        send("UserPromptSubmit")
        model.takeSong(song(.paused), now: start.addingTimeInterval(5))
        #expect(model.clawdMode == "working")
    }

    /// Without music nothing changes: another session finishing doesn't interrupt work.
    @Test func withoutMusicWorkStaysOnTop() {
        send("UserPromptSubmit", session: "a")
        send("UserPromptSubmit", session: "b")
        send("Stop", session: "b")
        #expect(model.clawdMode == "working")
    }

    @Test func needsYouBeatsDancing() {
        model.takeSong(song(.playing), now: start)
        send("PermissionRequest")
        #expect(model.clawdMode == "waiting")
        #expect(!model.rightShowsCover)
    }

    @Test func lowUsageBeatsTheCover() {
        model.takeUsage(["used_percentage": 97.0, "resets_at": Date().timeIntervalSince1970 + 3600])
        model.takeSong(song(.playing), now: start)
        #expect(model.clawdMode == "low")
        #expect(!model.rightShowsCover)
    }

    /// Claude finishing gets its moment: the short "done" dance and message come before the music.
    @Test func finishingBeatsDancingForAMoment() {
        model.takeSong(song(.playing), now: start)
        send("UserPromptSubmit")
        send("Stop")
        #expect(model.busyCount == 0)
        #expect(model.clawdMode == "done")
        #expect(!model.rightShowsCover)
    }

    // MARK: Clawd's page

    /// The notch sends "music"; the page must know it, with moves that really exist
    /// (an unknown mode makes him sleep, an unknown move would stop him drawing).
    @Test func clawdKnowsTheMusicMode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: root.appending(path: "Resources/clawd.html"), encoding: .utf8)
        let line = try #require(page.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("music:") && $0.contains("[") })
        let moves = line.matches(of: /"([a-z]+)"/).map { String($0.1) }
        #expect(moves.count >= 2, "music mode needs moves to rotate through")
        for move in moves {
            // Exactly one: a second one with the same name would quietly replace the first.
            #expect(page.components(separatedBy: "defNew(\"\(move)\",").count == 2, "music move \(move) is missing or defined twice")
        }
        #expect(page.contains("music: \"Grooving\""), "music mode needs a word")
    }

    // MARK: Sizes

    @Test func noSessionsMeansStage() {
        model.takeSong(song(.playing), now: start)
        #expect(model.openSize.height == model.geometry.barHeight + NotchModel.stageHeight)
        #expect(model.openSize.width == model.openWidth)
        // A paused song still gets the Stage, so you can press play.
        model.takeSong(song(.paused), now: start.addingTimeInterval(5))
        #expect(model.openSize.height == model.geometry.barHeight + NotchModel.stageHeight)
    }

    @Test func noMusicMeansTheUsualEmptyNotch() {
        let before = model.openSize
        model.takeSong(song(.playing), now: start)
        model.takeSong(nil, now: start)
        #expect(model.openSize == before)
    }

    @Test func theStageOnlyWithoutSessions() {
        #expect(!model.showsStage)
        model.takeSong(song(.playing), now: start)
        #expect(model.showsStage)
        send("UserPromptSubmit")
        #expect(!model.showsStage)
    }

    @Test func timeReadsLikeAClock() {
        #expect(MusicRow.clock(0) == "0:00")
        #expect(MusicRow.clock(64.9) == "1:04")
        #expect(MusicRow.clock(-3) == "0:00")
        #expect(MusicRow.clock(3725) == "62:05")
        #expect(song(.playing).fraction(at: start) == 60.0 / 208)
    }

    @Test func withSessionsMusicIsOneMoreRow() {
        send("UserPromptSubmit", session: "a")
        send("UserPromptSubmit", session: "b")
        let list = model.openSize.height
        model.takeSong(song(.playing), now: start)
        #expect(model.openSize.height == list + NotchModel.rowHeight)
    }
}
