import Foundation
import Testing
@testable import NotchBuddy

/// Reading the Spotify app: what its script says, how the time counts on, and that no script
/// can open Spotify by itself.
@MainActor
struct SpotifyTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func line(_ fields: [String]) -> String { fields.joined(separator: Spotify.separator) }

    let playing = ["playing", "spotify:track:1", "Works On My Machine", "Null Pointer Sisters", "Localhost Sessions",
                   "https://i.scdn.co/image/abc", "208", "62500"]

    @Test func readsAPlayingSong() throws {
        let song = try #require(NowPlaying.parse(line(playing), at: now))
        #expect(song.title == "Works On My Machine")
        #expect(song.artist == "Null Pointer Sisters")
        #expect(song.album == "Localhost Sessions")
        #expect(song.id == "spotify:track:1")
        #expect(song.artworkURL == URL(string: "https://i.scdn.co/image/abc"))
        #expect(song.duration == 208)
        #expect(song.position == 62.5)
        #expect(song.state == .playing)
    }

    @Test func olderSpotifySaysMilliseconds() throws {
        var fields = playing; fields[6] = "208000"
        #expect(try #require(NowPlaying.parse(line(fields), at: now)).duration == 208)
    }

    @Test func closedStoppedOrNonsenseIsNothing() {
        #expect(NowPlaying.parse("closed", at: now) == nil)
        #expect(NowPlaying.parse("stopped", at: now) == nil)
        #expect(NowPlaying.parse("", at: now) == nil)
        var fields = playing; fields[0] = "buffering"
        #expect(NowPlaying.parse(line(fields), at: now) == nil)
        #expect(NowPlaying.parse(line(Array(playing.prefix(7))), at: now) == nil)
    }

    @Test func noCoverForAdsAndOnlySecureLinks() throws {
        var fields = playing; fields[5] = ""
        #expect(try #require(NowPlaying.parse(line(fields), at: now)).artworkURL == nil)
        fields[5] = "http://i.scdn.co/image/abc"
        #expect(try #require(NowPlaying.parse(line(fields), at: now)).artworkURL == nil)
    }

    @Test func timeCountsOnWhilePlayingAndStopsAtTheEnd() throws {
        let song = try #require(NowPlaying.parse(line(playing), at: now))
        #expect(song.position(at: now.addingTimeInterval(10)) == 72.5)
        #expect(song.position(at: now.addingTimeInterval(1000)) == 208)
        #expect(song.position(at: now.addingTimeInterval(-5)) == 62.5)
    }

    @Test func timeHoldsWhilePaused() throws {
        var fields = playing; fields[0] = "paused"
        let song = try #require(NowPlaying.parse(line(fields), at: now))
        #expect(song.position(at: now.addingTimeInterval(30)) == 62.5)
    }

    /// Any Apple event to Spotify opens it, so every script must check it's open first.
    @Test func noScriptCanOpenSpotify() {
        let guardLine = "if application id \"\(Spotify.bundleID)\" is running then"
        for script in [Spotify.read] + ["playpause", "next track", "previous track", "set player position to 1.00"].map(Spotify.command) {
            let firstTell = script.range(of: "tell application")!.lowerBound
            let check = script.range(of: guardLine)!.lowerBound
            #expect(check < firstTell, "\(script) talks to Spotify before checking it's open")
        }
    }

    /// What macOS's answer to "may we?" means.
    @Test func permissionAnswers() {
        #expect(Spotify.access(for: noErr, was: .unknown) == .allowed)
        #expect(Spotify.access(for: OSStatus(errAEEventNotPermitted), was: .unknown) == .denied)
        // Allowed later in System Settings.
        #expect(Spotify.access(for: noErr, was: .denied) == .allowed)
        // "Would have to ask you" and "Spotify isn't running" tell us nothing new.
        #expect(Spotify.access(for: OSStatus(errAEEventWouldRequireUserConsent), was: .unknown) == .unknown)
        #expect(Spotify.access(for: OSStatus(procNotFound), was: .denied) == .denied)
    }

    /// Off until you switch it on, so nobody gets a permission popup they didn't ask for.
    @Test func offByDefault() {
        let defaults = UserDefaults(suiteName: "spotify-default-\(UUID())")!
        Prefs.register(defaults)
        #expect(defaults.bool(forKey: Prefs.spotifyKey) == false)
        #expect(Spotify.settingsPage.absoluteString.hasSuffix("Privacy_Automation"))
    }

    @Test func everyScriptCompiles() {
        for script in [Spotify.read] + ["playpause", "next track", "previous track", "set player position to 1.00"].map(Spotify.command) {
            var error: NSDictionary?
            #expect(NSAppleScript(source: script)?.compileAndReturnError(&error) == true, "\(script): \(String(describing: error))")
        }
    }
}
