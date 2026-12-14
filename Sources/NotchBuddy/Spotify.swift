import AppKit

/// What the Spotify app on this Mac is playing.
struct NowPlaying: Equatable, Sendable {
    enum State: String, Sendable { case playing, paused }

    var id: String
    var title: String
    var artist: String
    var album: String
    /// The cover, on Spotify's servers. Missing for ads and some podcasts.
    var artworkURL: URL?
    /// Seconds.
    var duration: TimeInterval
    /// Seconds into the song when it was read.
    var position: TimeInterval
    var state: State
    /// When `position` was read.
    var readAt: Date

    /// How far into the song it is now: counting up while it plays, held while it's paused.
    func position(at now: Date) -> TimeInterval {
        guard state == .playing else { return position }
        return min(duration, position + max(0, now.timeIntervalSince(readAt)))
    }

    /// Turns what the read script returns into a song: nil when Spotify is closed, stopped,
    /// or said something we don't understand.
    static func parse(_ text: String, at now: Date) -> NowPlaying? {
        let parts = text.components(separatedBy: Spotify.separator)
        guard parts.count == 8, let state = State(rawValue: parts[0]), !parts[1].isEmpty else { return nil }
        // Spotify says seconds today; older versions said milliseconds. No song is ten hours long.
        var duration = Double(parts[6]) ?? 0
        if duration > 36_000 { duration /= 1000 }
        let position = (Double(parts[7]) ?? 0) / 1000
        let link = URL(string: parts[5]).flatMap { $0.scheme == "https" ? $0 : nil }
        return NowPlaying(id: parts[1], title: parts[2], artist: parts[3], album: parts[4], artworkURL: link,
                          duration: duration, position: min(max(0, position), duration > 0 ? duration : position),
                          state: state, readAt: now)
    }
}

/// Reads and controls the Spotify app on this Mac through its scripting, the way Terminal is
/// reached for sessions. No sign-in, and it works with free accounts.
///
/// Sending Spotify anything opens it if it's closed, so every script first asks macOS whether
/// it's running, and the app is checked before each one too.
@MainActor
final class Spotify {
    nonisolated static let bundleID = "com.spotify.client"
    /// Spotify announces this to the whole Mac when it plays, pauses or changes song.
    static let changedNotice = Notification.Name("com.spotify.client.PlaybackStateChanged")
    /// Between the fields the read script returns (a character no song title has).
    nonisolated static let separator = "\u{1F}"

    /// Whether macOS lets Notch Buddy control Spotify.
    enum Access: Equatable { case unknown, allowed, denied }

    /// Where you change your mind: Privacy & Security > Automation.
    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    private(set) var playing: NowPlaying?
    private(set) var cover: NSImage?
    private(set) var access: Access = .unknown
    /// Called after anything above changes.
    var onChange: (() -> Void)?

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var covers: [URL: NSImage] = [:]
    private var coverOrder: [URL] = []
    private var loadingCover: URL?
    /// Waiting for macOS to say whether we may (it may be showing you its popup).
    private var asking = false

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    var isStarted: Bool { !observers.isEmpty }

    /// Starts listening. Until this is called, Notch Buddy never talks to Spotify.
    func start() {
        guard observers.isEmpty else { return }
        let distributed = DistributedNotificationCenter.default()
        observers.append((distributed, distributed.addObserver(forName: Self.changedNotice, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }))
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Spotify.bundleID else { return }
                MainActor.assumeIsolated { self?.refresh() }
            }))
        }
        refresh()
    }

    /// Stops listening and forgets the song.
    func stop() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        asking = false
        update(nil)
    }

    /// Reads the song again. Quietly does nothing while Spotify is closed.
    func refresh() {
        guard Self.isRunning else { update(nil); return }
        // Until macOS has said yes, ask it first, off to the side: the first time, it shows you a popup
        // and waits for your answer, and a script sent from here would freeze the notch meanwhile.
        guard access == .allowed else { return checkAccess() }
        let before = access
        let song = run(Self.read).flatMap { NowPlaying.parse($0, at: Date()) }
        if !update(song), access != before { onChange?() }
    }

    /// Asks macOS whether we may control Spotify: with its popup the first time, quietly after you
    /// said no (so allowing it later in System Settings is noticed the next time Spotify changes).
    private func checkAccess() {
        guard !asking else { return }
        asking = true
        let ask = access == .unknown
        Task { [weak self] in
            let status = await Task.detached { Spotify.permission(ask: ask) }.value
            guard let self, self.asking else { return }
            self.asking = false
            let now = Self.access(for: status, was: self.access)
            if now != self.access { self.access = now; self.onChange?() }
            if now == .allowed, self.isStarted { self.refresh() }
        }
        // That question has been known to hang now and then. Don't wait forever: ask again later.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            self?.asking = false
        }
    }

    /// What macOS's answer means. -1744: it would have to ask you and we said not to; -600: Spotify
    /// isn't running. Neither changes what we know.
    nonisolated static func access(for status: OSStatus, was: Access) -> Access {
        switch status {
        case noErr: .allowed
        case OSStatus(errAEEventNotPermitted): .denied
        default: was
        }
    }

    /// macOS's answer to "may we send Spotify Apple events?", asking you if `ask` and it doesn't know yet.
    nonisolated static func permission(ask: Bool) -> OSStatus {
        var target = AEAddressDesc()
        let id = Array(bundleID.utf8)
        guard AECreateDesc(typeApplicationBundleID, id, id.count, &target) == noErr else { return OSStatus(procNotFound) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    func playPause() { send("playpause") }
    func next() { send("next track") }
    func previous() { send("previous track") }

    /// Jumps to this many seconds into the song.
    func seek(to seconds: TimeInterval) {
        send("set player position to " + String(format: "%.2f", max(0, seconds)))
    }

    /// Brings the Spotify window to the front.
    func bringForward() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.activate()
    }

    // MARK: Scripts

    /// Returns state, id, title, artist, album, cover link, duration and position (in thousandths
    /// of a second, so no decimal comma gets in the way), joined by the separator. Or "closed" / "stopped".
    static let read = """
    on txt(v)
        if v is missing value then return ""
        return v as text
    end txt
    if application id "\(bundleID)" is running then
        tell application id "\(bundleID)"
            set s to player state as text
            if s is "stopped" then return "stopped"
            set t to current track
            set f to {s, my txt(id of t), my txt(name of t), my txt(artist of t), my txt(album of t), my txt(artwork url of t), my txt(duration of t)}
            set p to player position
        end tell
        set end of f to (round (p * 1000)) as text
        set AppleScript's text item delimiters to (character id 31)
        set out to f as text
        set AppleScript's text item delimiters to ""
        return out
    end if
    return "closed"
    """

    /// The script for one command, only sent if Spotify is already open.
    static func command(_ verb: String) -> String {
        "if application id \"\(bundleID)\" is running then tell application id \"\(bundleID)\" to \(verb)"
    }

    private var compiled: [String: NSAppleScript] = [:]

    /// Runs a script and returns what it said, or nil if it failed (and notes when macOS said no).
    private func run(_ source: String) -> String? {
        guard Self.isRunning else { return nil }
        let script = compiled[source] ?? NSAppleScript(source: source)
        compiled[source] = script
        var error: NSDictionary?
        let result = script?.executeAndReturnError(&error)
        if let error {
            // -1743: the person said no in the macOS popup, or later in System Settings.
            if (error[NSAppleScript.errorNumber] as? Int) == -1743 { setAccess(.denied) }
            return nil
        }
        setAccess(.allowed)
        return result?.stringValue ?? ""
    }

    private func send(_ verb: String) {
        let before = access
        guard run(Self.command(verb)) != nil else {
            if access != before { onChange?() }
            return
        }
        refresh()
    }

    // MARK: State

    /// Callers tell `onChange` once they've read everything, so nobody sees half an update.
    private func setAccess(_ new: Access) { access = new }

    /// Returns whether anything changed (and `onChange` was called).
    @discardableResult private func update(_ new: NowPlaying?) -> Bool {
        guard new != playing else { return false }
        playing = new
        let link = new?.artworkURL
        cover = link.flatMap { covers[$0] }
        if let link, cover == nil { load(link) }
        onChange?()
        return true
    }

    /// Downloads a cover once and keeps the last few, so skipping back is instant.
    private func load(_ link: URL) {
        guard loadingCover != link else { return }
        loadingCover = link
        Task { [weak self] in
            let data = try? await URLSession.shared.data(from: link).0
            guard let self, self.loadingCover == link else { return }
            self.loadingCover = nil
            guard let data, let image = NSImage(data: data) else { return }
            self.covers[link] = image
            self.coverOrder.append(link)
            if self.coverOrder.count > 8 { self.covers[self.coverOrder.removeFirst()] = nil }
            if self.playing?.artworkURL == link {
                self.cover = image
                self.onChange?()
            }
        }
    }
}

/// `NotchBuddy spotify-check [seconds]`: prints what Spotify is playing, then keeps printing
/// changes for that many seconds. For checking a build against the real app without opening the notch.
enum SpotifyCheck {
    @MainActor static func run(seconds: Double) -> Never {
        let spotify = Spotify()
        let say = { (line: String) in FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
        let describe = {
            let open = Spotify.isRunning ? "open" : "closed"
            guard let song = spotify.playing else { return "Spotify \(open), nothing playing · access: \(spotify.access)" }
            let at = Int(song.position(at: Date())), cover = spotify.cover.map { "\(Int($0.size.width))px cover" } ?? "no cover yet"
            return "\(song.state.rawValue): \(song.title) — \(song.artist) (\(song.album)) · \(at)s of \(Int(song.duration))s · \(cover) · access: \(spotify.access)"
        }
        spotify.onChange = { say(describe()) }
        spotify.start()
        say(describe())
        if seconds > 0 { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        exit(0)
    }
}
