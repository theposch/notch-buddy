import AppKit
import Observation
import SwiftUI

struct Session: Identifiable {
    enum State { case ready, working, waiting, done }
    let id: String
    var folder: String
    var state: State
    /// When the state last changed.
    var changed = Date()
    /// When its current job started; kept while it waits for you, cleared when it's done.
    var workingSince: Date?
    /// What it's waiting on: "Run: npm test", "Has a question".
    var summary: String?
    /// The whole command, path or address, shown on hover.
    var detail: String?
    /// The rule "Always allow" would add ("Bash(npm test:*)"), when Claude suggests one.
    var always: String?
    /// When we last heard from it.
    var heard = Date()
    /// What it's doing right now ("Editing NotchView.swift"), while it works.
    var activity: String?
    /// The name you gave the conversation ("app build"), when it has one.
    var title: String?
    /// The title, or else the folder it works in.
    var name: String { title ?? folder }
    /// Its model, short: "Opus 5.5".
    var model: String?
    /// The organization it runs on, when the desktop app says (Terminal sessions are on the Terminal login's).
    var org: String?
    /// The git branch its folder is on: "main".
    var branch: String?
    /// Lines changed, tests, servers, to-dos and helpers.
    var work = Work()
    /// Its branch's pull request, when it has one.
    var pr: PullRequest?
    /// What it has cost so far, when Claude's status line says (in Terminal).
    var cost: Double?
    /// Something that just happened, shown on the row for a few seconds: "Fixed it! Tests pass again".
    var notice: Notice?
    /// Why its last turn failed, when Claude ran into an error: "Hit the rate limit".
    var problem: String?
    /// How Claude's last answer began, shown on a finished row so you know whether to go and read it.
    var lastWords: String?
    /// Waiting on you to review a plan, not to allow a single step.
    var plan = false
    /// How full its conversation is, 0–100.
    var context: Int?
    /// True once Claude's status line has said; it's exact, so it wins over our own reading.
    var contextFromStatusLine = false
    /// True while Allow / Deny from the notch would still reach Claude.
    var canAnswer = false
    /// The step it's asking to take (tool, and its input as text), to tell when that step has run.
    var asked: (tool: String, input: Data?)?
    /// Opened again (the desktop app reopens its conversations) or cleared by you, and idle since:
    /// nothing to show until it does something.
    var quiet = false
    /// Its own colour, used when the colour setting is "random".
    var color: String
    var place = Place()
    /// Screenshots that go to Claude with your next message here.
    var shots: [Shot] = []

    var clawdMode: String {
        switch state {
        case .ready: "idle"
        case .working: "working"
        case .waiting: "waiting"
        case .done: "done"
        }
    }

    /// How many lines of a request's command its card shows: the whole thing, up to 3 lines.
    /// `perLine` is how many characters fit across the card.
    func commandLines(perLine: Int = 64) -> Int {
        guard state == .waiting, let detail, !detail.isEmpty else { return 0 }
        let wrapped = detail.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / max(1, perLine)) }
        return min(wrapped, 3)
    }

    /// The details line that slides in while the mouse is over the row: every piece you set to
    /// "On hover", and the words behind the ones that sit on the row as an icon (Settings > Sessions).
    /// `shortcut`: this row is the one ⌥⌘Y and ⌥⌘N answer. `account`: its account's name and colour.
    func details(shortcut: Bool, account: (name: String, color: String)? = nil, now: Date = Date(),
                 place: (RowPiece) -> RowPlace = { RowPrefs.place($0) }) -> [Detail] {
        func wants(_ piece: RowPiece) -> Bool {
            let where_ = place(piece)
            return where_ == .hover || (where_ == .glance && piece.saysMoreOnHover)
        }
        var list: [Detail] = []
        if shortcut { list.append(.keys) }
        if wants(.branch), let branch { list.append(.branch(branch)) }
        if wants(.lines), let text = work.linesText { list.append(.lines(text)) }
        if wants(.tests), let tests = work.tests { list.append(.tests(tests)) }
        if wants(.pullRequest), let pr { list.append(.pullRequest(pr)) }
        if wants(.server), let server = work.server { list.append(.server(server)) }
        if wants(.todo), let todos = work.todos { list.append(.todo("\(todos.done) of \(todos.total)" + (todos.current.map { " · \($0)" } ?? ""))) }
        if wants(.helpers), work.helpers > 0 { list.append(.helpers(work.helpers)) }
        if wants(.model), let model { list.append(.model(model)) }
        if wants(.account), let account { list.append(.account(name: account.name, color: account.color)) }
        if wants(.context), let context { list.append(.context(context)) }
        if wants(.time) { list.append(.time(timeText(now: now, long: true))) }
        if wants(.cost), let cost { list.append(.cost(cost)) }
        return list
    }

    /// Working: how long the job has been going ("42s", "1h 05m"). Otherwise how long since it changed ("4m").
    /// `long` says which: "running 4m", "4m ago".
    func timeText(now: Date, long: Bool = false) -> String {
        if state == .working, let since = workingSince {
            return (long ? "running " : "") + Self.elapsed(since, now: now)
        }
        let ago = Self.ago(changed, now: now)
        return long && ago != "now" ? ago + " ago" : ago
    }

    /// "42s", "12m", "1h 05m"
    static func elapsed(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h " + String(format: "%02dm", seconds / 60 % 60)
    }

    /// "now", "4m", "2h", "3d"
    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        return "\(minutes / (60 * 24))d"
    }

    /// The project it works in: its folder. Sessions in the same folder can be shown as one group.
    var project: String { place.folder ?? folder }

    /// Whether it gets a row. Busy sessions always do. Idle ones don't when finished sessions
    /// are hidden, and a quiet one doesn't until it does something.
    func shows(hidingIdle: Bool) -> Bool {
        switch state {
        case .working, .waiting: true
        case .done: !hidingIdle
        case .ready: !hidingIdle && !quiet
        }
    }

    /// Needs you, then working, then done.
    var urgency: Int {
        switch state {
        case .waiting: 3
        case .working: 2
        case .done: 1
        case .ready: 0
        }
    }
}

/// Nothing running: Clawd lives his best life. His hobbies go all day; mornings start with
/// One piece of a row's details line.
enum Detail: Hashable {
    case keys, branch(String), lines(String), tests(Work.Tests), pullRequest(PullRequest), server(URL), todo(String), cost(Double)
    case helpers(Int), model(String), account(name: String, color: String), context(Int), time(String)

    var text: String {
        switch self {
        case .keys: "\(Shortcuts.allowText) allow · \(Shortcuts.denyText) deny"
        case .branch(let name): name
        case .lines(let text): text
        case .tests(let tests): tests.text
        case .pullRequest(let pr): pr.text
        case .server(let url): (url.host() ?? "localhost") + (url.port.map { ":\($0)" } ?? "")
        case .todo(let text): text
        case .cost(let dollars): String(format: "$%.2f", dollars)
        case .helpers(let count): "\(count) helper\(count == 1 ? "" : "s") at work"
        case .model(let name): name
        case .account(let name, _): name
        case .context(let used): "\(used)% full"
        case .time(let text): text
        }
    }

    /// Most pieces start with a small symbol (an account starts with its colour dot).
    var hasSymbol: Bool {
        switch self {
        case .keys, .lines, .cost, .helpers, .model, .context, .time: false
        default: true
        }
    }
}

/// coffee and late nights with a nightcap, which keep coming back now and then.
enum DayPart {
    case morning, day, night

    init(hour: Int) {
        self = (5..<10).contains(hour) ? .morning : (hour >= 23 || hour < 5) ? .night : .day
    }

    static var now: DayPart { DayPart(hour: Calendar.current.component(.hour, from: Date())) }

    /// Clawd's page modes for these.
    static let restingModes: Set<String> = ["life", "morning", "night"]

    /// Clawd's mode on his page.
    var clawdMode: String {
        switch self {
        case .morning: "morning"
        case .day: "life"
        case .night: "night"
        }
    }

    /// Said when we don't know his hobby yet.
    var line: String {
        switch self {
        case .morning: "Good morning. Coffee first."
        case .day: "Nothing running. Clawd\u{2019}s enjoying his day off."
        case .night: "It\u{2019}s late. Clawd\u{2019}s off to bed."
        }
    }

    /// Like a status in a chat app, one for each thing he does. No emoji: Clawd's picture says it.
    static let status: [String: String] = [
        "coffee": "Coffee first. Then code. Maybe.",
        "nightcap": "Off to bed. Wake me if it compiles.",
        "fish": "Gone fishing. Bugs only bite on Mondays.",
        "read": "Reading the docs. For fun. Yes, really.",
        "guitar": "Jamming. Back in five (songs).",
        "bubbles": "Blowing bubbles. Very important work.",
        "telescope": "Looking for bugs in space.",
        "tea": "Tea break. Steeping, not sleeping.",
        "surf": "Catching waves, not errors.",
        "sax": "Smooth jazz hour. No meetings, please.",
        "paint": "Painting. It\u{2019}s abstract, like the specs.",
        "water": "Watering plants. They grow faster than tests.",
        "balloons": "Party of one. Everything shipped.",
        "lollipop": "Lollygagging, professionally.",
        "gaming": "Gaming. Strictly research.",
        "headphones": "Lo-fi beats to do nothing to.",
        "icecream": "Ice cream break. Earned it.",
        "kite": "Flying a kite. Head in the cloud.",
        "sunbathe": "Out of office. Very out.",
        "skate": "Kickflipping over merge conflicts.",
        "cat": "Petting the cat. The cat says hi.",
        "yawn": "Long day of doing nothing.",
    ]

    /// What the open notch says under "All caught up".
    func line(for hobby: String?) -> String { hobby.flatMap { Self.status[$0] } ?? line }
}

/// Everything the notch shows. Claude Code events change it; the view follows.
@MainActor @Observable
final class NotchModel {
    var geometry = NotchGeometry()
    var isOpen = false
    /// Every session we've heard from, shown or not.
    private(set) var all: [Session] = []
    /// The ones with a row. Idle ones are left out when finished sessions are hidden (Settings).
    var sessions: [Session] {
        let hide = hidesIdle
        return all.filter { $0.shows(hidingIdle: hide) }
    }
    /// "Finished sessions: Hide right away" in Settings. Tests choose for themselves.
    var hideIdle: Bool?
    private var hidesIdle: Bool { _ = prefs; return hideIdle ?? Prefs.hideFinished }
    /// The status word Clawd's page last told us ("Pondering…", "Needs you", …).
    var clawdWord = ""
    /// Each Claude account's 5-hour and weekly usage, from the status line or the logins.
    private(set) var accounts = Account.load()
    /// The account Claude Code in the Terminal is logged in to; Terminal sessions are on it.
    var terminalOrg: String? { didSet { if terminalOrg != oldValue { nameAccounts() } } }
    /// Email addresses we've been told, by account. They're saved with the accounts.
    @ObservationIgnored private var emails: [String: String] = [:]
    /// Accounts are kept between launches. Tests that only look at one model can switch that off,
    /// so they don't leave accounts behind for the tests running beside them.
    @ObservationIgnored var keepsAccounts = true
    private func saveAccounts() { if keepsAccounts { Account.save(accounts) } }
    /// For those tests: start from no accounts, whatever was saved.
    func forgetAccounts() { accounts = [] }
    /// The window each account was last warned in that it's running out at this pace.
    @ObservationIgnored private var warnedPace: [String: Date] = [:]
    /// The account the desktop app's sessions run on, as the last one told us. Kept between launches.
    var desktopOrg: String? { didSet { if desktopOrg != oldValue { nameAccounts() } } }
    /// What got done today, for the empty notch.
    private(set) var today = Today.load()
    /// When we last heard from Claude Code at all.
    private(set) var lastHeard: Date?
    /// Usage from the logins on this Mac (set by the app; tests leave them out).
    var loginChecks: [LoginUsage] = []
    /// A turn just ended: a good moment to look at usage again.
    @ObservationIgnored var onDone: (() -> Void)?
    /// The row the mouse is over; a "needs you" row then shows the whole command.
    var hovered: String?
    /// A newer version on the downloads page, if there is one.
    var update: Updater.Release?
    /// What clicking Update is doing.
    enum Updating: Equatable { case idle, working, failed(String) }
    private(set) var updating = Updating.idle
    /// Goes up whenever a setting changes, so everything that reads one redraws.
    private(set) var prefs = 0
    /// Auto mode fades between the status word and usage left.
    private var autoShowsUsage = false
    private var celebrating = false
    @ObservationIgnored private var celebration: Task<Void, Never>?
    @ObservationIgnored private var exampleRun: Task<Void, Never>?
    @ObservationIgnored private var timers: [Any] = []
    /// Helpers waiting for Allow or Deny, by session.
    @ObservationIgnored private var replies: [String: Reply] = [:]
    /// Off in tests: no sounds, nothing saved for the daily recap, no pull request lookups.
    @ObservationIgnored var live = true

    init() {
        timers.append(NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // macOS can say this in the middle of drawing a view (Settings), when changing
            // what views read isn't allowed. So redraw a moment later instead.
            Task { @MainActor in self?.prefs += 1 }
        })
        timers.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.tidy()
            }
        })
        timers.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                self.lookUpPullRequests()
            }
        })
        timers.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard let self else { return }
                withAnimation(.easeInOut(duration: 0.4)) { self.autoShowsUsage.toggle() }
                if self.sessions.contains(where: { $0.state == .waiting }) { self.tick = Date() }
            }
        })
    }

    /// Rows: "needs you" first, then newest.
    var rows: [Session] {
        sessions.sorted {
            ($0.state == .waiting) != ($1.state == .waiting) ? $0.state == .waiting : $0.changed > $1.changed
        }
    }

    /// The session that matters most right now.
    var lead: Session? {
        sessions.max { ($0.urgency, $0.changed) < ($1.urgency, $1.changed) }
    }

    func color(of session: Session) -> String {
        _ = prefs
        return Prefs.clawdColor == Prefs.random ? session.color : Prefs.clawdColor
    }

    var busyCount: Int { sessions.filter { $0.state == .working || $0.state == .waiting }.count }

    // MARK: Usage

    /// Accounts we know usage for, minus the ones you switched off.
    var shownAccounts: [Account] { _ = prefs; return accounts.filter { $0.shown && ($0.left != nil || $0.week?.left() != nil) } }
    var severalAccounts: Bool { shownAccounts.count > 1 }

    func org(of session: Session) -> String { session.org ?? terminalOrg ?? "" }
    func account(of session: Session) -> Account? { accounts.first { $0.id == org(of: session) } }

    /// The account whose usage the closed notch shows (and Clawd sweats about).
    var followed: Account? {
        let list = shownAccounts
        guard list.count > 1 else { return list.first }
        switch Follow.saved {
        case .lowest: return list.min { ($0.left ?? 100) < ($1.left ?? 100) }
        case .account(let id): return list.first { $0.id == id } ?? list.first
        case .lead: return lead.flatMap { account(of: $0) }.flatMap { a in list.first { $0.id == a.id } } ?? list.first
        }
    }

    var usage: Usage? { followed?.usage }
    var week: Usage? { followed?.week }
    var usageLeft: Int? { usage?.left() }
    var weekLeft: Int? { week?.left() }

    /// The request ⌥⌘Y and ⌥⌘N answer: the top one that can be answered from here (not a plan).
    var shortcutTarget: Session? {
        _ = prefs
        return Prefs.shortcuts ? rows.first { $0.state == .waiting && $0.canAnswer && !$0.plan } : nil
    }

    /// Under this much usage left (you choose, standard 10%), Clawd sweats and the notch says so.
    var lowUsage: Int { _ = prefs; return Prefs.limit(.usageLow) }
    var usageIsLow: Bool { usageLeft.map { $0 < lowUsage } ?? false }
    /// All used up: Clawd naps until it resets.
    var usageOut: Bool { usageLeft == 0 }
    var resetTime: String? { usage.map { $0.resets.formatted(date: .omitted, time: .shortened) } }

    /// Called when a session starts needing you, or there's big news, so the notch can peek.
    var onPeek: (() -> Void)?
    /// The message on the closed notch right now, for a few seconds.
    private(set) var shown: Notice?
    /// What the closed notch's Clawd last reacted to (even when its message is switched off).
    private(set) var reaction: Notice?
    /// Messages waiting their turn on the closed notch, and when they came in.
    @ObservationIgnored private var queue: [(notice: Notice, at: Date)] = []
    /// Moves on every few seconds, so "Still waiting · 5m" appears on time.
    private(set) var tick = Date()

    /// While Claude waits on you, the closed notch says what for: "Run npm test?", "Plan ready".
    /// It stays until you answer. Nil when nothing waits, or you've switched that message off.
    var needsLine: String? {
        _ = prefs
        guard let session = rows.first(where: { $0.state == .waiting }) else { return nil }
        let named = sessions.count > 1
        let minutes = Int(tick.timeIntervalSince(session.changed) / 60)
        if Prefs.shows(.stillWaiting), minutes >= Prefs.limit(.stillWaiting) {
            return named ? "\(Notice.short(session.name)) · \(minutes)m" : "Still waiting · \(minutes)m"
        }
        let kind: Notice.Kind = session.plan ? .plan : session.summary == "Has a question" ? .question : .askToRun
        guard Prefs.shows(kind) else { return nil }
        let what: String
        switch kind {
        case .plan: what = "Plan ready"
        case .question: what = named ? "asks" : "Has a question"
        default:
            // "Run: npm test" asks "Run npm test?"; anything else is said as it is.
            let summary = session.summary ?? "Needs you"
            what = Notice.short(summary.contains(": ") ? summary.replacingOccurrences(of: ": ", with: " ") + "?" : summary, to: 22)
        }
        return named ? "\(Notice.short(session.name)): \(what)".replacingOccurrences(of: ": asks", with: " asks") : what
    }

    /// "Back at 7:00 PM" stays on the closed notch while usage is used up, if you want it there.
    var outLine: String? {
        _ = prefs
        guard usageOut, Prefs.shows(.usageOut), let time = resetTime else { return nil }
        return "Back at \(time)"
    }

    // MARK: What Clawd and the wings show

    var clawdMode: String {
        if sessions.contains(where: { $0.state == .waiting }) { return "waiting" }
        if usageOut { return "out" }
        if usageIsLow { return "low" }
        // Music playing: he keeps dancing through Claude's work, but a finish still gets its moment.
        // Without music, work carries on over another session's finish, as always.
        let working = sessions.contains { $0.state == .working }
        if celebrating, dancing || !working { return "done" }
        if dancing { return "music" }
        return working ? "working" : DayPart.now.clawdMode
    }

    /// A song is playing, so the closed notch's Clawd dances (unless something above matters more).
    private var dancing: Bool { music?.state == .playing }

    /// Clawd's colour while nothing is running. With the random setting, picked once per launch.
    private let restColor = Prefs.pickColor(avoiding: [])
    var restingColor: String { _ = prefs; return Prefs.clawdColor == Prefs.random ? restColor : Prefs.clawdColor }
    /// The hobby the notch's Clawd is doing while nothing runs; the open notch's Clawd copies it.
    var hobby: String?

    var clawdColor: String {
        _ = prefs
        return lead.map(color(of:)) ?? restingColor
    }

    var rightSide: Prefs.RightSide { _ = prefs; return Prefs.rightSide }

    /// The right wing, following the "right side" setting.
    var rightText: String? {
        if let line = needsLine ?? outLine ?? shown?.word { return line }
        if rightShowsCover { return nil }
        // Dancing through Claude's work: his word would be "Grooving", so say what Claude is doing.
        let word = clawdMode == "music" && busyCount > 0 ? "Working…" : clawdWord.isEmpty ? nil : clawdWord
        let usageText = usageLeft.map { "\($0)%" }
        switch rightSide {
        case .word: return word
        case .sessions: return busyCount > 0 ? "\(busyCount)" : nil
        // Usage isn't known until Claude Code in the Terminal sends it; say Clawd's word meanwhile.
        case .usage: return usageText ?? word
        case .auto:
            if clawdMode == "waiting" { return "Needs you" }
            if usageOut, let time = resetTime { return "Back at \(time)" }
            guard let word else { return usageText }
            let counted = busyCount > 1 ? "\(word) · \(busyCount)" : word
            return autoShowsUsage ? usageText ?? counted : counted
        }
    }

    /// The song's cover sits in the right wing while it plays and nothing else is going on:
    /// nothing running or waiting, no message, and usage not low (that warning matters more).
    var rightShowsCover: Bool {
        music?.state == .playing && busyCount == 0 && needsLine == nil && outLine == nil && shown == nil && !usageIsLow
    }

    /// True when the right wing is showing usage left (it's coloured by how much is left).
    var rightIsUsage: Bool { rightText != nil && rightText == usageLeft.map { "\($0)%" } }

    /// The "Sessions" option spins while any session is working.
    var showsSpinner: Bool { needsLine == nil && outLine == nil && shown == nil && rightSide == .sessions && sessions.contains { $0.state == .working } }

    static let wingFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

    /// Both wings get the same width, so the notch stays centred on the camera.
    var wingWidth: CGFloat {
        guard let text = rightText else { return NotchGeometry.wing }
        let width = (text as NSString).size(withAttributes: [.font: Self.wingFont]).width
        return max(NotchGeometry.wing, ceil(width) + 20 + (showsSpinner ? 18 : 0) + (needsLine != nil ? 18 : 0))
    }

    var closedSize: CGSize {
        CGSize(width: geometry.cameraWidth + wingWidth * 2, height: geometry.barHeight)
    }

    static let rowHeight: CGFloat = 56
    static let maxRows = 8
    /// A project's heading, when its sessions are grouped.
    static let projectHeight: CGFloat = 28
    /// "When there are many": this many rows or more.
    static let manyRows = 5
    /// The details line under a row: this tall per line, plus a little air below.
    static let detailLineHeight: CGFloat = 16
    static let detailBottom: CGFloat = 8
    /// Rows sit this far in from the notch's sides, and the list has a little air above and below.
    static let listSide: CGFloat = 8
    static let listTop: CGFloat = 2
    static let listBottom: CGFloat = 8
    /// Where a row's words start, past Clawd.
    static let textInset: CGFloat = 72
    /// The open notch while music plays and no session has a row ("Stage"): big Clawd beside the song.
    static let stageHeight: CGFloat = 112

    /// The card a session becomes while it needs you: Clawd and its name, the whole command, the answers.
    @MainActor enum Card {
        static let pad: CGFloat = 10
        static let header: CGFloat = 44
        static let commandLine: CGFloat = 16
        static let commandPad: CGFloat = 8
        static let button: CGFloat = 30
        static let gap: CGFloat = 8
        /// Space around the card inside the list.
        static let margin: CGFloat = 2
        static let below: CGFloat = 6
        static let commandFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)

        /// How many characters of the command fit across a card in a notch this wide.
        static func charactersPerLine(width: CGFloat) -> Int {
            let inner = width - 2 * (NotchModel.listSide + margin + pad + 10) - 14   // the "$ " in front
            let advance = ("0" as NSString).size(withAttributes: [.font: commandFont]).width
            return max(20, Int(inner / max(1, advance)))
        }

        static func commandHeight(lines: Int) -> CGFloat {
            lines == 0 ? 0 : CGFloat(lines) * commandLine + 2 * commandPad
        }

        /// The card without a details line.
        static func height(commandLines: Int) -> CGFloat {
            pad + header + (commandLines == 0 ? 0 : gap + commandHeight(lines: commandLines)) + gap + button + pad
        }
    }

    /// Whether a row's details line is showing: the mouse is over it, or you chose "Always show details".
    func showsDetails(_ session: Session) -> Bool {
        _ = prefs
        return hovered == session.id || RowPrefs.always()
    }

    /// A row's details, with its account and whether the shortcuts answer it.
    func details(for session: Session, now: Date = Date()) -> [Detail] {
        _ = prefs
        let account = severalAccounts ? account(of: session).map { (name: $0.name, color: $0.color(among: accounts)) } : nil
        return session.details(shortcut: session.id == shortcutTarget?.id, account: account, now: now)
    }

    /// How tall a row's details line is right now (0 while it's tucked away).
    func detailHeight(of session: Session, width: CGFloat) -> CGFloat {
        guard showsDetails(session) else { return 0 }
        let inset = session.state == .waiting ? 2 * (Self.listSide + Card.margin + Card.pad) + 4
                                              : 2 * Self.listSide + Self.textInset + 12
        let lines = Self.detailLines(details(for: session), width: width - inset)
        return lines == 0 ? 0 : CGFloat(lines) * Self.detailLineHeight + Self.detailBottom
    }

    /// How tall one session is in the open notch: a row, or a card while it needs you.
    func height(of session: Session, width: CGFloat) -> CGFloat {
        let details = detailHeight(of: session, width: width)
        guard session.state == .waiting else {
            return Self.rowHeight + details + (composing == session.id ? Self.replyHeight + (sendProblem == nil ? 0 : Self.replyNote) : 0)
        }
        let lines = session.commandLines(perLine: Card.charactersPerLine(width: width))
        return Card.margin + Card.height(commandLines: lines) + details + Card.below
    }

    var openSize: CGSize {
        let width = openWidth
        let shown = items
        let empty: CGFloat = today.line == nil || usageOut ? 124 : 140
        let list = shown.reduce(Self.listTop + Self.listBottom) { total, item in
            switch item {
            case .project: total + Self.projectHeight
            case .session(let session, _): total + height(of: session, width: width)
            }
        }
        let body = shown.isEmpty ? (music != nil ? Self.stageHeight : empty) : list + (music != nil ? Self.rowHeight : 0)
        return CGSize(width: width, height: geometry.barHeight + body)
    }

    // MARK: Grouping by project

    /// One line of the open notch: a session, or the heading of a project whose sessions are grouped.
    enum Item: Identifiable {
        case project(key: String, name: String, sessions: [Session], folded: Bool)
        /// `first`: the first row under a heading, which needs no hairline above it.
        case session(Session, first: Bool)

        var id: String {
            switch self {
            case .project(let key, _, _, _): "project:" + key
            case .session(let session, _): session.id
            }
        }
    }

    /// Projects whose sessions are folded away under their heading.
    private(set) var folded: Set<String> = []

    func toggle(project key: String) {
        if folded.contains(key) { folded.remove(key) } else { folded.insert(key) }
    }

    /// What the open notch lists, top to bottom. Sessions that need you always come first, on their own.
    /// The rest are grouped under their project when you asked for that (Settings > Sessions) and at
    /// least two share one; a project with a single session stays a plain row.
    var items: [Item] {
        _ = prefs
        let shown = Array(rows.prefix(Self.maxRows))
        let calm = shown.filter { $0.state != .waiting }
        let shared = Dictionary(grouping: calm, by: \.project).filter { $0.value.count > 1 }
        let grouping = groupingOverride ?? Prefs.grouping
        let groups = !shared.isEmpty && (grouping == .always || (grouping == .many && shown.count >= Self.manyRows))
        guard groups else { return shown.map { .session($0, first: false) } }

        var list: [Item] = shown.filter { $0.state == .waiting }.map { .session($0, first: false) }
        var done: Set<String> = []
        for session in calm where !done.contains(session.project) {   // projects in the order of their newest session
            done.insert(session.project)
            guard let sessions = shared[session.project] else { list.append(.session(session, first: false)); continue }
            let isFolded = folded.contains(session.project)
            list.append(.project(key: session.project, name: session.folder, sessions: sessions, folded: isFolded))
            if !isFolded { list += sessions.enumerated().map { .session($1, first: $0 == 0) } }
        }
        return list
    }

    /// Tests choose; otherwise it's the "Group by project" setting.
    var groupingOverride: Prefs.Grouping?

    // MARK: Music

    /// The song the notch shows, from the Spotify app (only while "Spotify in the notch" is on).
    /// Nil when nothing plays, Spotify is closed, or a paused song has sat there too long.
    private(set) var music: NowPlaying?
    /// Its cover, once downloaded.
    var musicCover: NSImage?
    /// "Spotify in the notch" is on, but you told macOS no: Settings says how to allow it.
    var spotifyRefused = false
    /// When the song was paused. Nil while it plays, or if we never saw it play.
    @ObservationIgnored private var pausedAt: Date?
    /// A paused song stays this long, so you can press play again, then goes.
    static let pausedKeep: TimeInterval = 5 * 60

    /// What Spotify says now. A song that was already paused when we started listening isn't shown:
    /// only one you paused in the last few minutes is.
    func takeSong(_ song: NowPlaying?, now: Date = Date()) {
        guard let song else {
            (music, pausedAt) = (nil, nil)
            return
        }
        switch song.state {
        case .playing:
            (music, pausedAt) = (song, nil)
        case .paused:
            if music?.state == .playing { pausedAt = now }
            guard let pausedAt, now.timeIntervalSince(pausedAt) < Self.pausedKeep else { music = nil; return }
            music = song
        }
    }

    /// The open notch is the Stage: music, and no session has a row.
    var showsStage: Bool { music != nil && sessions.isEmpty }

    /// A paused song's time is up.
    func expireMusic(now: Date = Date()) {
        guard music?.state == .paused, let pausedAt, now.timeIntervalSince(pausedAt) >= Self.pausedKeep else { return }
        music = nil
        musicCover = nil
    }

    // MARK: Updating

    /// Update, clicked: download the new version, check it, swap it in and restart.
    /// A release with nothing to install, or a second click after it failed, opens the downloads page.
    func installUpdate() {
        guard let update, updating != .working else { return }
        if case .failed = updating { NSWorkspace.shared.open(update.page); return }
        guard update.download != nil else { NSWorkspace.shared.open(update.page); return }
        updating = .working
        Task { [weak self] in
            do { try await Updater.install(update) } catch {
                Updater.log.notice("update to \(update.version, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                withAnimation { self?.updating = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Usage that needs your OK

    /// What the top strip says when macOS won't let us read a login until you say so.
    struct UsageHint: Equatable {
        /// "Usage needs your OK", when there's room and nothing else to show.
        var text: String?
        /// "Allow", "Allow usage", "Allow Terminal".
        var button: String
    }

    /// Logins switched on in Settings that are waiting for your OK in macOS.
    var loginsNeedingOK: [LoginUsage] { loginChecks.filter { $0.state == .needsOK } }

    static func usageHint(needing: [LoginUsage.Source], hasFigures: Bool, short: Bool) -> UsageHint? {
        guard let first = needing.first else { return nil }
        // Another account's usage is showing: just a button that says which login is missing.
        if hasFigures {
            return UsageHint(button: needing.count == 1 ? "Allow \(first.title.components(separatedBy: " ")[0])" : "Allow usage")
        }
        return short ? UsageHint(button: "Allow usage") : UsageHint(text: "Usage needs your OK", button: "Allow")
    }

    func usageHint(short: Bool) -> UsageHint? {
        let hasFigures = figuresWidth(short: true) > 0
        return Self.usageHint(needing: loginsNeedingOK.map(\.source), hasFigures: hasFigures, short: short)
            ?? Self.chatHint(needsOK: chatNeedsOK, hasFigures: hasFigures, short: short)
    }

    /// Chat is switched on in Settings, but macOS doesn't let us look at the Claude window
    /// (never allowed, or allowed for an earlier version: macOS forgets on every update).
    var chatNeedsOK = false

    static func chatHint(needsOK: Bool, hasFigures: Bool, short: Bool) -> UsageHint? {
        guard needsOK else { return nil }
        return hasFigures || short ? UsageHint(button: "Allow Chat") : UsageHint(text: "Chat needs allowing again", button: "Allow")
    }

    /// Allow, clicked: macOS shows its prompt (choose "Always Allow" there).
    func allowUsage() {
        let waiting = loginsNeedingOK
        if waiting.isEmpty, chatNeedsOK { ChatWatch.allow(); return }
        Task { for check in waiting { await check.check(asking: true) } }
    }

    static let smallButtonFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    /// How wide a small button in the top strip is.
    static func smallButtonWidth(_ title: String) -> CGFloat {
        ceil((title as NSString).size(withAttributes: [.font: smallButtonFont]).width) + 18
    }

    // MARK: The open notch's top strip

    static let topFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    static func topWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: topFont]).width)
    }

    /// How wide the usage at the top of the open notch is. `short` leaves out account names
    /// (or, with one account, the reset time); hovering still shows them.
    func usageStripWidth(short: Bool) -> CGFloat {
        let figures = figuresWidth(short: short)
        guard let hint = usageHint(short: short) else { return figures }
        let words = hint.text.map { Self.topWidth($0) + 8 } ?? 0
        return figures + (figures > 0 ? 6 : 0) + words + Self.smallButtonWidth(hint.button)
    }

    /// The figures alone, without a hint that usage needs your OK: a ring and a number per account.
    /// (`short` no longer changes them; whose they are and when they reset is on hover.)
    private func figuresWidth(short: Bool) -> CGFloat {
        let pieces = shownAccounts.compactMap { account in
            account.left.map { Self.usageRing + 6 + Self.topWidth("\($0)%") + (paceLabel(account).map { 5 + Self.topWidth($0) } ?? 0) }
        }
        return pieces.reduce(0, +) + CGFloat(max(0, pieces.count - 1)) * Self.usageGap
    }
    /// "out 3:40 PM" beside an account's usage, when at this pace it runs out before it resets.
    func paceLabel(_ account: Account, now: Date = Date()) -> String? {
        account.runsOut(now: now).map { "out " + $0.formatted(date: .omitted, time: .shortened) }
    }
    static let usageRing: CGFloat = 14
    static let usageGap: CGFloat = 14

    /// Room for the usage left of the camera on a MacBook (padding and a little air taken off).
    private var roomBesideCamera: CGFloat {
        (max(NotchGeometry.openSize.width, geometry.cameraWidth + 2 * 175) - geometry.cameraWidth) / 2 - 26
    }

    /// On a MacBook the camera sits in the middle of the strip, so when the usage doesn't fit
    /// beside it, it goes short. Other screens have room.
    var shortUsageStrip: Bool { geometry.hasNotch && usageStripWidth(short: false) > roomBesideCamera }

    var openWidth: CGFloat {
        let strip = usageStripWidth(short: shortUsageStrip)
        guard geometry.hasNotch else {
            // Usage, a gap, then Update (when there is one), Settings and Quit, all in one line.
            return max(NotchGeometry.openWidthWithoutCamera, strip + 36 + 24 + 84 + (update == nil ? 0 : Self.smallButtonWidth("Update") + 6))
        }
        // Wide enough that usage left and the buttons fit either side of the camera.
        return max(NotchGeometry.openSize.width, geometry.cameraWidth + 2 * 175, geometry.cameraWidth + 2 * (strip + 26))
    }

    static let detailFont = NSFont.systemFont(ofSize: 11, weight: .medium)

    /// How many lines a details line takes when it wraps at this width.
    static func detailLines(_ details: [Detail], width: CGFloat) -> Int {
        var lines = 0, x: CGFloat = 0
        for detail in details {
            let w = ceil((detail.text as NSString).size(withAttributes: [.font: detailFont]).width) + (detail.hasSymbol ? 15 : 0)
            if lines == 0 || x + w > width { lines += 1; x = 0 }
            x += w + 10
        }
        return lines
    }

    // MARK: Claude Code events

    /// The 5-hour and weekly usage of one account, from the status line or a login.
    /// The account is the one the event names, else its session's, else the Terminal login's.
    func takeUsage(_ event: [String: Any], now: Date = Date()) {
        let session = (event["session_id"] as? String).flatMap { id in all.first { $0.id == id } }
        let id = event[Account.key] as? String ?? session.map(org(of:)) ?? terminalOrg ?? ""
        if id != "" { accounts.removeAll { $0.id == "" } }   // heard before we knew whose it was
        var account = accounts.first { $0.id == id } ?? Account(id: id)
        // Whoever reported it last says where it's logged in (you may have switched accounts since).
        let from = event["from"] as? String
        if let from { account.from = from }
        var droppedTo: Int?
        if let used = event["used_percentage"] as? Double, let resets = event["resets_at"] as? Double {
            let before = account.left ?? 100
            account.take(Usage(used: used, resets: Date(timeIntervalSince1970: resets)), now: now)
            if before >= lowUsage, let left = account.left, left < lowUsage, account.shown { droppedTo = left }
        }
        if let used = event["week_used"] as? Double, let resets = event["week_resets"] as? Double {
            account.week = Usage(used: used, resets: Date(timeIntervalSince1970: resets))
        }
        if let i = accounts.firstIndex(where: { $0.id == id }) { accounts[i] = account } else { accounts.append(account) }
        saveAccounts()
        if from == LoginUsage.Source.desktop.title { noteDesktop(id) }
        nameAccounts()
        warnAboutPace(id, now: now)
        // Just dropped under your limit: one soft sound and a message (Clawd starts sweating by himself).
        if let left = droppedTo {
            if live { Prefs.play(.usageLow) }
            let name = accounts.first { $0.id == id }?.name ?? account.name
            post([Notice(kind: .usageLow, word: severalAccounts ? "\(name) \(left)% left" : "\(left)% left")], for: nil)
        }
    }

    /// The Terminal's settings or a desktop app session said which email an account is logged in with.
    func noteEmail(_ email: String?, for org: String?) {
        guard let email, let org, !email.isEmpty, !org.isEmpty, emails[org] != email else { return }
        emails[org] = email
        nameAccounts()
    }

    /// At the pace of the last while the account runs out within half an hour, before its window resets:
    /// say so, once a window. Only on a pace we've watched (not a guess from the window's average), and
    /// not once usage is already low, which has its own message.
    func warnAboutPace(_ id: String, now: Date = Date()) {
        guard let account = accounts.first(where: { $0.id == id }), account.shown, let usage = account.usage,
              let left = account.left, left >= lowUsage,
              let out = account.runsOut(now: now, measuredOnly: true), out.timeIntervalSince(now) <= 30 * 60,
              warnedPace[id] != usage.resets else { return }
        warnedPace[id] = usage.resets
        let time = out.formatted(date: .omitted, time: .shortened)
        post([Notice(kind: .usagePace, word: severalAccounts ? "\(account.name) out by \(time)" : "Out by \(time)")], for: nil)
    }

    /// A desktop app session said which account it runs on.
    private func noteDesktop(_ org: String) {
        guard org != desktopOrg, !org.isEmpty else { return }
        desktopOrg = org
        if live { UserDefaults.standard.set(org, forKey: "desktopOrg") }
    }

    /// Says where each account is logged in right now ("Terminal login", "Desktop app"), so its
    /// name stays true when you switch accounts. An account that's logged in nowhere any more
    /// doesn't keep a label that now belongs to another one.
    private func nameAccounts() {
        var named = accounts
        func current(_ account: Account) -> Bool { account.id != "" && (account.id == terminalOrg || account.id == desktopOrg) }
        for i in named.indices where current(named[i]) {
            let (terminal, desktop) = (named[i].id == terminalOrg, named[i].id == desktopOrg)
            named[i].from = terminal && desktop ? Account.both
                : terminal ? LoginUsage.Source.terminal.title : LoginUsage.Source.desktop.title
        }
        for i in named.indices { if let email = emails[named[i].id] { named[i].email = email } }
        let taken = Set(named.filter(current).compactMap(\.from))
        for i in named.indices where !current(named[i]) {
            if let from = named[i].from, taken.contains(from) { named[i].from = nil }
        }
        guard named != accounts else { return }
        accounts = named
        saveAccounts()
    }

    /// What one of Claude's notifications means for its row.
    enum Nudge { case needsYou, idle, nothing }

    /// Claude sends notifications for many things. Only a few mean it's stuck until you answer;
    /// "waiting for your input" means its turn is over; the rest (signed in, a helper finished) aren't news for a row.
    static func nudge(_ event: [String: Any]) -> Nudge {
        let message = (event["message"] as? String ?? "").lowercased()
        switch event["notification_type"] as? String {
        case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input": return .needsYou
        case "idle_prompt": return .idle
        case .some: return .nothing
        // Older versions of Claude don't say which kind; go by the words.
        case nil: return message.contains("waiting for your input") ? .idle : .needsYou
        }
    }

    /// One event from the helper. `reply` is set when the helper waits for Allow or Deny.
    func handle(_ data: Data, reply: Reply? = nil) {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = event["hook_event_name"] as? String else { reply?.cancel(); return }
        // Chat is our own watching, not Claude Code talking: it doesn't prove the connection works.
        if event["session_id"] as? String != ChatWatch.sessionID { lastHeard = Date() }
        if name == Usage.event {
            if let used = event["used_percentage"] {
                LoginUsage.log.notice("usage from the status line: \(String(describing: used), privacy: .public)% used")
            }
            takeUsage(event)
            if let id = event["session_id"] as? String, let i = all.firstIndex(where: { $0.id == id }) {
                let before = all[i]
                defer { post(Notice.spot(before, all[i], event: name, named: sessions.count > 1), for: id) }
                if let used = event["context_used"] as? Double {
                    all[i].context = min(100, max(0, Int(used.rounded())))
                    all[i].contextFromStatusLine = true
                }
                if let cost = event["cost"] as? Double { all[i].cost = cost }
            }
            return
        }
        guard let id = event["session_id"] as? String, id != Self.exampleID else { reply?.cancel(); return }
        // You sent a message: its helper is asking whether screenshots go with it. Answer and hang up.
        var reply = reply
        if name == "UserPromptSubmit" {
            if let context = takeShots(for: id) { reply?.send(context) } else { reply?.cancel() }
            reply = nil
        }
        let folder = (event["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude"
        let tool = event["tool_name"] as? String

        // Helpers starting and stopping only change the "+2" on Clawd.
        if name == "SubagentStart" || name == "SubagentStop" {
            if let i = all.firstIndex(where: { $0.id == id }) {
                let before = all[i]
                all[i].work.note(name, tool: "", event: event)
                all[i].heard = Date()
                post(Notice.spot(before, all[i], event: name, named: sessions.count > 1), for: id)
            }
            reply?.cancel()
            return
        }

        // Claude runs several tools at once, and its helpers run their own. While a request is
        // still open (its helper holds the line), those coming and going don't answer it:
        // only the asked step itself running does.
        if ["PreToolUse", "PostToolUse", "PostToolUseFailure"].contains(name), replies[id] != nil,
           let i = all.firstIndex(where: { $0.id == id }), all[i].state == .waiting,
           name == "PreToolUse" || !Self.isAsked(all[i].asked, tool: tool, input: event["tool_input"]) {
            let before = all[i]
            all[i].work.note(name, tool: tool ?? "", event: event)
            all[i].heard = Date()
            count(all[i], before: before)
            post(Notice.spot(before, all[i], event: name, named: sessions.count > 1), for: id)
            reply?.cancel()
            return
        }

        // Anything else that happens next means an open request was answered elsewhere.
        // (A Notification is just Claude reminding you, so it doesn't count.)
        if name != "Notification" { dropReply(for: id) }

        if name == "SessionEnd" {
            // Ended while Claude was still on it: you stopped it.
            if let gone = all.first(where: { $0.id == id }), gone.state == .working || gone.state == .waiting {
                let named = sessions.count > 1
                post([Notice(kind: .stopped, word: named ? "\(Notice.short(gone.name)) stopped" : "Stopped")], for: nil)
            }
            all.removeAll { $0.id == id }
            showNext()
            return
        }
        let current = all.first { $0.id == id }
        var next: Session.State
        var summary: String?
        var detail: String?
        var always: String?
        // Kept between tools (Claude is still on it), cleared by a new message or the end of a turn.
        var activity = ["PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification", "PreCompact"].contains(name) ? current?.activity : nil
        var plan = name == "Notification" ? current?.plan ?? false : false
        switch name {
        case "SessionStart":
            next = current?.state ?? .ready
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure":
            next = .working
        case "PreToolUse":
            next = tool == Permission.questionTool ? .waiting : .working
            summary = tool == Permission.questionTool ? "Has a question" : nil
            plan = tool == "ExitPlanMode"
            if next == .working { activity = Activity.line(tool: tool ?? "", input: event["tool_input"] as? [String: Any] ?? [:]) }
        case "PermissionRequest":
            next = .waiting
            let input = event["tool_input"] as? [String: Any] ?? [:]
            summary = Permission.summary(tool: tool ?? "", input: input)
            detail = Permission.detail(tool: tool ?? "", input: input)
            always = Permission.alwaysText(event)
            plan = tool == "ExitPlanMode"
        case "Notification":
            switch Self.nudge(event) {
            case .needsYou:
                next = .waiting
            case .idle:
                // "Waiting for your input": its turn is over. Done already says that; one we thought
                // was still working was stopped without telling us. One we don't know has nothing to show.
                guard let current else { reply?.cancel(); return }
                next = current.state == .working ? .ready : current.state
            case .nothing:
                guard let current else { reply?.cancel(); return }
                next = current.state
            }
            (summary, detail, always) = (current?.summary, current?.detail, current?.always)
        case "Stop", "StopFailure":
            next = .done
        case "PreCompact":
            // Claude is making room in the conversation; nothing else changes.
            guard let current else { reply?.cancel(); return }
            next = current.state
            (summary, detail, always) = (current.summary, current.detail, current.always)
        default:
            reply?.cancel()
            return
        }

        var session = current ?? Session(id: id, folder: folder, state: .ready,
                                          color: Prefs.pickColor(avoiding: sessions.map(\.color)))
        let was = current?.state
        // Opened again, not started: the desktop app does this to every conversation when it
        // launches. Not worth a row until it does something.
        if current == nil, name == "SessionStart", (event["source"] as? String ?? "startup") != "startup" { session.quiet = true }
        if next == .working || next == .waiting { session.quiet = false }
        if name == "PermissionRequest" {
            let input = event["tool_input"] as? [String: Any] ?? [:]
            session.asked = (tool ?? "", try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]))
        } else if next != .waiting { session.asked = nil }
        session.folder = folder
        // A notification has no folder with it; keep the one we know.
        if event["cwd"] == nil, let known = current?.folder { session.folder = known }
        session.place = Place(event: event)
        if session.place.folder == nil { session.place.folder = current?.place.folder }
        if next != session.state { session.changed = Date() }
        if next == .working || next == .waiting { session.workingSince = session.workingSince ?? Date() }
        else { session.workingSince = nil }
        session.state = next
        session.summary = next == .waiting ? summary : nil
        session.detail = next == .waiting ? detail : nil
        session.always = next == .waiting ? always : nil
        session.activity = activity
        session.plan = next == .waiting && plan
        session.work.note(name, tool: tool ?? "", event: event)
        let branch = event[Git.branchKey] as? String
        let newBranch = branch != nil && branch != session.branch
        if let branch { session.branch = branch }
        if let id = (event[ModelName.key] ?? event["model"]) as? String, let model = ModelName.short(id) { session.model = model }
        if let title = event[ConversationSize.titleKey] as? String { session.title = title }
        if let org = event[Account.key] as? String {
            session.org = org
            if session.place.conversation != nil { noteDesktop(org) }
            noteEmail(event[Account.emailKey] as? String, for: org)
        }
        session.heard = Date()
        if name == "StopFailure" {
            session.problem = Notice.problem(event["error"] as? String ?? event["error_type"] as? String ?? event["reason"] as? String)
        } else if name == "UserPromptSubmit" { session.problem = nil; session.lastWords = nil }
        if name == "Stop" {
            session.lastWords = ConversationSize.tidy(event["last_assistant_message"] as? String) ?? (event[ConversationSize.lastKey] as? String) ?? session.lastWords
        }
        if !session.contextFromStatusLine, let used = event[ConversationSize.key] as? Int { session.context = used }
        if let reply { replies[id] = reply }
        session.canAnswer = replies[id] != nil
        count(session, before: current)
        store(session, was: was)
        var news = Notice.spot(current, session, event: name, named: sessions.count > 1)
        if name == "SessionStart", current == nil, (event["source"] as? String ?? "startup") == "startup" {
            news.append(Notice(kind: .started, word: "New: \(Notice.short(session.name))"))
        }
        post(news, for: id)
        if newBranch { lookUpPullRequests() }
    }

    /// Saves a session's new state, with the sound and celebration that go with it.
    private func store(_ session: Session, was: Session.State?) {
        // Answered: messages that waited behind "needs you" get their turn.
        defer { if was == .waiting, session.state != .waiting { showNext() } }
        if session.state == .waiting, was != .waiting {
            if live { Prefs.play(.needsYou) }
            if session.id != Self.exampleID { onPeek?() }
        }
        if session.state == .done, was != .done {
            onDone?()
            celebrate()
            if live { Prefs.play(.finished) }
        }
        if let i = all.firstIndex(where: { $0.id == session.id }) { all[i] = session }
        else { all.append(session) }
    }

    /// True when a tool that just ran is the step a session was asking to take.
    static func isAsked(_ asked: (tool: String, input: Data?)?, tool: String?, input: Any?) -> Bool {
        guard let asked else { return true }   // we don't know what it asked: anything running answers it
        guard asked.tool == tool else { return false }
        let ran = try? JSONSerialization.data(withJSONObject: input as? [String: Any] ?? [:], options: [.sortedKeys])
        return asked.input == nil || ran == asked.input
    }

    // MARK: The example

    static let exampleID = "notch-buddy-example"

    /// A pretend session that works, needs you, then finishes (about 6 seconds),
    /// so a changed setting shows in the real notch. Real sessions are never touched.
    func playExample() {
        exampleRun?.cancel()
        exampleRun = Task { [weak self] in
            let steps: [(Session.State, String?)] = [(.working, nil), (.waiting, "Run: npm test"), (.done, nil)]
            for (state, summary) in steps {
                self?.showExample(state, summary: summary)
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
            }
            withAnimation { self?.all.removeAll { $0.id == Self.exampleID } }
        }
    }

    private func showExample(_ state: Session.State, summary: String?) {
        let current = all.first { $0.id == Self.exampleID }
        var example = current ?? Session(id: Self.exampleID, folder: "Example", state: .ready,
                                         color: Prefs.pickColor(avoiding: sessions.map(\.color)))
        example.state = state
        example.summary = summary
        example.changed = Date()
        withAnimation(.spring(duration: 0.32, bounce: 0.18)) { store(example, was: current?.state) }
    }

    enum Answer: String { case allow, always, deny }

    /// Allow, Always allow or Deny, clicked in the notch.
    func answer(_ session: Session, _ answer: Answer) {
        guard let reply = replies.removeValue(forKey: session.id),
              let i = all.firstIndex(where: { $0.id == session.id }) else { return }
        reply.send(answer.rawValue)
        all[i].state = .working
        all[i].summary = nil
        all[i].detail = nil
        all[i].always = nil
        all[i].asked = nil
        all[i].canAnswer = false
        all[i].changed = Date()
        all[i].heard = Date()
        showNext()
    }

    /// The helper hung up: Claude was answered somewhere else, or it stopped waiting.
    func replyGone(_ reply: Reply) {
        guard let id = replies.first(where: { $0.value === reply })?.key else { return }
        replies[id] = nil
        if let i = all.firstIndex(where: { $0.id == id }) { all[i].canAnswer = false }
    }

    private func dropReply(for id: String) {
        replies.removeValue(forKey: id)?.cancel()
        if let i = all.firstIndex(where: { $0.id == id }) { all[i].canAnswer = false }
    }

    // MARK: Tidying up

    /// Removes sessions whose Claude has quit or crashed without saying goodbye, and stops showing
    /// "Working" for one that's been silent for half an hour (stopped with Esc, for example).
    func tidy(now: Date = Date(), isRunning: (Int32) -> Bool = NotchModel.isRunning) {
        expireMusic(now: now)
        // The usage window has reset: we don't know the new figure until Claude says (and Clawd wakes up).
        for i in accounts.indices {
            guard let usage = accounts[i].usage, now >= usage.resets else { continue }
            // A fresh window. Worth saying if it was running low or out.
            if accounts[i].shown, Int((100 - usage.used).rounded()) < lowUsage {
                post([Notice(kind: .usageReset, word: severalAccounts ? "\(accounts[i].name): fresh 5 hours" : "Fresh 5 hours")], for: nil)
            }
            accounts[i].usage = nil
            accounts[i].readings = nil
            saveAccounts()
        }
        // Last week's figure says nothing about this week.
        for i in accounts.indices {
            guard let week = accounts[i].week, now >= week.resets else { continue }
            accounts[i].week = nil
            saveAccounts()
        }
        // An account with nothing left to show that isn't logged in anywhere: you've switched away from it.
        let before = accounts.count
        accounts.removeAll { $0.usage == nil && $0.week == nil && $0.id != terminalOrg && $0.id != desktopOrg }
        if accounts.count != before { saveAccounts() }

        let hidingIdle = hidesIdle
        for session in all where session.id != Self.exampleID {
            let forgotten = !session.shows(hidingIdle: hidingIdle) && now.timeIntervalSince(session.heard) > 12 * 3600
            if forgotten || session.place.pid.map({ !isRunning($0) }) ?? false {
                dropReply(for: session.id)
                withAnimation { all.removeAll { $0.id == session.id } }
            } else if session.state == .working, now.timeIntervalSince(session.heard) > 30 * 60,
                      let i = all.firstIndex(where: { $0.id == session.id }) {
                all[i].state = .ready
                all[i].changed = now
                all[i].workingSince = nil
            }
        }
    }

    /// A session we watch ourselves (Chat) is still working: without this, a reply longer than
    /// half an hour would be taken for one that went quiet.
    func stillWorking(_ id: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].heard = Date()
    }

    nonisolated static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Clicking a row: go to its conversation. A finished row is cleared too.
    func open(_ session: Session) {
        guard session.id != Self.exampleID else { return }
        // Mid-reply, a click on the row isn't "take me there": that would jump away and, for a finished
        // session, take the row and the reply with it. It puts the cursor back in the box instead.
        if composing == session.id { onCompose?(true); return }
        session.place.go()
        if session.state == .done { hide(session) }
    }

    /// "Clear from the list" in a row's menu.
    func clear(_ session: Session) {
        dropReply(for: session.id)
        if composing == session.id { cancelCompose() }
        hide(session)
        showNext()
    }

    /// Takes a session's row away but remembers the session (its colour, what it has done),
    /// so it's the same one when it comes back to work.
    private func hide(_ session: Session) {
        guard let i = all.firstIndex(where: { $0.id == session.id }) else { return }
        all[i].state = .ready
        all[i].quiet = true
        all[i].summary = nil
        all[i].detail = nil
        all[i].always = nil
        all[i].asked = nil
        all[i].plan = false
        all[i].workingSince = nil
        all[i].changed = Date()
    }

    /// Adds a session's latest to today's figures.
    private func count(_ session: Session, before: Session?) {
        guard live, session.id != Self.exampleID else { return }
        var t = today.day == Today.dayName() ? today : Today(day: Today.dayName())
        if session.state == .working || session.state == .waiting { t.sessions.insert(session.id) }
        if let since = before?.workingSince, session.workingSince == nil { t.seconds += Date().timeIntervalSince(since) }
        t.added += max(0, session.work.added - (before?.work.added ?? 0))
        t.removed += max(0, session.work.removed - (before?.work.removed ?? 0))
        t.files.formUnion(session.work.files)
        guard t != today else { return }
        today = t
        t.save()
    }

    /// Asks GitHub about each session's branch (needs GitHub's own `gh` tool, signed in).
    func lookUpPullRequests() {
        guard live else { return }
        for folder in Set(sessions.compactMap { $0.branch != nil ? $0.place.folder : nil }) {
            Task { [weak self] in
                let pr = await PullRequest.look(in: folder)
                guard let self else { return }
                var news: (Notice, String)?
                // A merge Claude made was already noticed when it made it.
                let claudeMerged = self.all.contains { $0.place.folder == folder && $0.work.mergedPR != nil && $0.work.mergedPR == pr?.number }
                for i in self.all.indices where self.all[i].place.folder == folder && self.all[i].pr != pr {
                    if news == nil, let notice = Notice.spot(self.all[i].pr, pr),
                       !(notice.kind == .merged && claudeMerged) { news = (notice, self.all[i].id) }
                    withAnimation { self.all[i].pr = pr }
                }
                if let (notice, id) = news { self.post([notice], for: id) }
            }
        }
    }

    // MARK: Messages

    /// Something happened. The row says it for a few seconds and Clawd reacts; the closed notch
    /// says it too if you've chosen to see that kind, and big news peeks the notch open.
    /// `id` is the session it's about, if any.
    func post(_ notices: [Notice], for id: String?) {
        guard id != Self.exampleID else { return }
        var earlier: [String] = []
        for var notice in notices {
            // Only the last notice reaches Clawd, so it brings the earlier ones' animations along.
            notice.alongWith = earlier
            if let animation = notice.animation { earlier.append(animation) }
            withAnimation(.snappy) {
                if let id, let i = all.firstIndex(where: { $0.id == id }) { all[i].notice = notice }
                if Prefs.celebrations, notice.animation != nil { reaction = notice }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Notice.seconds))
                guard let self else { return }
                withAnimation(.snappy) {
                    for i in self.all.indices where self.all[i].notice?.id == notice.id { self.all[i].notice = nil }
                }
            }
            guard Prefs.shows(notice.kind) else { continue }
            // Peek only if there's a row to see (a finished session may already be hidden).
            if notice.opensNotch, id == nil || sessions.contains(where: { $0.id == id }) { onPeek?() }
            say(notice)
        }
    }

    /// Puts a message on the closed notch, or in line for it. Something more important takes over
    /// right away (the one it covers goes back in line); the rest wait their turn. "Needs you" always comes first.
    private func say(_ notice: Notice) {
        if shown?.kind == notice.kind || queue.contains(where: { $0.notice.kind == notice.kind }) { return }
        guard needsLine == nil, shown.map({ notice.rank > $0.rank }) ?? true else {
            queue.append((notice, Date()))
            return
        }
        if let covered = shown { queue.append((covered, Date())) }
        show(notice)
    }

    private func show(_ notice: Notice) {
        withAnimation(.snappy) { shown = notice }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Notice.seconds))
            guard let self, self.shown?.id == notice.id else { return }
            withAnimation(.snappy) { self.shown = nil }
            self.showNext()
        }
    }

    /// Settings: shows a message's example on the closed notch, right now.
    func tryOut(_ kind: Notice.Kind) {
        let notice = Notice(kind: kind, word: kind.example)
        if Prefs.celebrations, notice.animation != nil { reaction = notice }
        show(notice)
    }

    /// The next message in line, most important first. Old ones are dropped: they're not news any more.
    func showNext() {
        guard shown == nil, needsLine == nil else { return }
        queue.removeAll { Date().timeIntervalSince($0.at) > Notice.stale }
        guard let next = queue.indices.max(by: { (queue[$0].notice.rank, -$0) < (queue[$1].notice.rank, -$1) }) else { return }
        show(queue.remove(at: next).notice)
    }

    // MARK: Replying from the notch

    /// The reply box under a row, and the line under it when sending went wrong.
    static let replyHeight: CGFloat = 40
    static let replyNote: CGFloat = 18
    /// The session whose reply box is open, what's typed in it, and what went wrong sending it.
    private(set) var composing: String?
    var draft = ""
    private(set) var sendProblem: String?
    private(set) var sending = false
    /// The session a reply just went to, for a couple of seconds.
    private(set) var justSent: String?
    /// The reply box opened or closed: the notch has to take the keyboard, then give it back.
    @ObservationIgnored var onCompose: ((Bool) -> Void)?
    /// A reply box is on screen. (Its session's row can go while it's open; then nothing holds the notch open.)
    var isComposing: Bool { composing.map { id in rows.contains { $0.id == id && $0.state != .waiting } } ?? false }

    /// A message can be typed for a session that isn't waiting on Allow or Deny (typing there would
    /// answer the question), and lives somewhere Notch Buddy can type into.
    func canReply(to session: Session) -> Bool {
        session.state != .waiting && session.place.canSend && shotTargets.contains { $0.id == session.id }
    }

    func compose(for id: String) {
        guard let session = all.first(where: { $0.id == id }), canReply(to: session) else { return }
        if composing != id { draft = "" }
        sendProblem = nil
        withAnimation(.snappy(duration: 0.22)) { composing = id }
        onCompose?(true)
    }

    func cancelCompose() {
        guard composing != nil else { return }
        withAnimation(.snappy(duration: 0.22)) { composing = nil; sendProblem = nil }
        draft = ""
        onCompose?(false)
    }

    /// Types the draft into its session and sends it. Screenshots waiting there go with it by
    /// themselves: sending is what they were waiting for. With only a screenshot, the message says so.
    func sendDraft() {
        guard !sending, let id = composing, let session = all.first(where: { $0.id == id }) else { return }
        var text = Place.oneLine(draft)
        if text.isEmpty {
            guard !session.shots.isEmpty else { return }
            text = "Take a look at the attached screenshot."
        }
        sending = true
        // Pasting into the Claude app: the notch holds the keyboard while you type, and would catch
        // the paste itself. Let go first.
        if session.place.sendsByPasting { onCompose?(false) }
        // In the Claude app the pictures are pasted into the message, so you see them in the chat.
        // They come off the row first, or Claude would be told about them a second time.
        let pasted = session.place.pastesPictures ? session.shots : []
        if !pasted.isEmpty, let i = all.firstIndex(where: { $0.id == id }) { all[i].shots = [] }
        // A note written on a picture in the markup window goes along in words.
        let notes = pasted.compactMap(\.note).filter { !$0.isEmpty }
        if !notes.isEmpty { text += " (Note on the screenshot: " + notes.joined(separator: "; ") + ")" }
        session.place.send(text, pictures: pasted.map(\.file)) { [weak self] problem in
            guard let self else { return }
            self.sending = false
            if let problem {
                // It didn't go: the pictures wait on the row again.
                if !pasted.isEmpty, let i = self.all.firstIndex(where: { $0.id == id }) { self.all[i].shots = pasted + self.all[i].shots }
                withAnimation(.snappy(duration: 0.22)) { self.sendProblem = problem.text }
                // Left on the clipboard for you to paste: nothing more to do here.
                if problem == .needsAccessibility || problem == .notInFront { self.draft = "" }
            } else {
                self.cancelCompose()
                // A moment of "Sent" on the row, so you know it went without switching over to look.
                self.justSent = id
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2.5))
                    if self?.justSent == id { withAnimation(.easeOut(duration: 0.3)) { self?.justSent = nil } }
                }
            }
        }
    }

    /// Takes every waiting screenshot off every row (Settings > Delete Now).
    func dropAllShots() {
        for i in all.indices { all[i].shots = [] }
    }

    // MARK: Screenshots

    /// The sessions a screenshot can go to: Claude Code ones, which ask our helper about each message.
    /// (Chat in the Claude app doesn't, so it can't take one.)
    var shotTargets: [Session] { rows.filter { $0.id != ChatWatch.sessionID && $0.id != Self.exampleID } }

    /// Holds a screenshot for a session until you send your next message there.
    func attach(_ shot: Shot, to id: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) { all[i].shots.append(shot) }
        // Say something about it, and send both from here.
        if composing == nil { compose(for: id) }
    }

    /// Changed your mind: nothing goes with the next message after all.
    func dropShots(from id: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.snappy) { all[i].shots = [] }
    }

    /// What to tell Claude about a session's waiting screenshots, which are then on their way.
    func takeShots(for id: String) -> String? {
        guard let i = all.firstIndex(where: { $0.id == id }), !all[i].shots.isEmpty else { return nil }
        let context = Shots.context(for: all[i].shots)
        all[i].shots = []
        return context
    }

    /// Clawd's short "done" dance before he goes back to his day off.
    private func celebrate() {
        celebration?.cancel()
        celebrating = true
        celebration = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.celebrating = false
        }
    }
}
