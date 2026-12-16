import AppKit
import EventKit
import Foundation

/// Something on your calendar with a start and an end.
struct Meeting: Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
}

/// Your calendar, when you've switched it on (Settings > General). Clawd rings a bell a few
/// minutes before a meeting, and Notch Buddy can stay quiet while you're in one.
/// Only titles and times are read, they stay in memory, and nothing leaves your Mac.
enum Meetings {
    /// "Use my calendar" in Settings. Off until you switch it on.
    static let setting = "calendar"
    /// "Quiet during meetings" in Settings.
    static let quietSetting = "calendarQuiet"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }
    static var quietWanted: Bool { UserDefaults.standard.object(forKey: quietSetting) as? Bool ?? true }
    /// Calendars you've switched off in Settings (a shared team calendar, say), by their identifier.
    static let skipSetting = "calendarSkip"
    static var skipped: Set<String> { Set(UserDefaults.standard.stringArray(forKey: skipSetting) ?? []) }

    static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static var needsAsking: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }

    /// macOS asks once; after a no, only System Settings can change it.
    static func ask(then done: @escaping @Sendable (Bool) -> Void) {
        guard needsAsking else { done(isAllowed); return }
        EKEventStore().requestFullAccessToEvents { allowed, _ in done(allowed) }
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }

    /// The calendars on this Mac, for choosing which ones count.
    static func calendars(in store: EKEventStore) -> [(id: String, name: String)] {
        guard isAllowed else { return [] }
        return store.calendars(for: .event).map { ($0.calendarIdentifier, $0.title) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// What's on from now until `hours` from now: no all-day events, nothing cancelled, nothing you declined.
    static func upcoming(in store: EKEventStore, now: Date = Date(), hours: Double = 12) -> [Meeting] {
        guard isAllowed else { return [] }
        let range = store.predicateForEvents(withStart: now.addingTimeInterval(-8 * 3600),
                                             end: now.addingTimeInterval(hours * 3600), calendars: nil)
        let skip = skipped
        return store.events(matching: range)
            .filter { !skip.contains($0.calendar?.calendarIdentifier ?? "") }
            .filter { !$0.isAllDay && $0.status != .canceled && !declined($0) && $0.endDate > now }
            .map { Meeting(id: "\($0.calendarItemIdentifier)@\($0.startDate.timeIntervalSince1970)",
                           title: $0.title ?? "Meeting", start: $0.startDate, end: $0.endDate) }
            .sorted { $0.start < $1.start }
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }

    // MARK: Working it out (no calendar needed, so tests can try these)

    /// The meeting to give a heads-up for: it starts within `minutes`, and hasn't been going for a minute yet.
    static func startingSoon(_ meetings: [Meeting], now: Date, within minutes: Int) -> Meeting? {
        meetings.first {
            let wait = $0.start.timeIntervalSince(now)
            return wait <= Double(minutes * 60) && wait > -60
        }
    }

    /// The meeting you're in right now, if any.
    static func current(_ meetings: [Meeting], now: Date) -> Meeting? {
        meetings.first { $0.start <= now && now < $0.end }
    }

    /// What the closed notch says: "Standup in 5m", "Standup now".
    static func headsUp(_ meeting: Meeting, now: Date) -> String {
        let minutes = Int((meeting.start.timeIntervalSince(now) / 60).rounded(.up))
        let name = Notice.short(meeting.title.trimmingCharacters(in: .whitespacesAndNewlines), to: 18)
        return minutes <= 0 ? "\(name) now" : "\(name) in \(minutes)m"
    }
}

/// When Notch Buddy keeps to itself: a Focus is on, or you're in a meeting and asked for quiet.
/// Then there are no sounds and the notch doesn't open by itself.
enum Quiet {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var meeting = false

    /// Set by the calendar watcher; read from wherever a sound is about to play.
    static var inMeeting: Bool {
        get { lock.withLock { meeting } }
        set { lock.withLock { meeting = newValue } }
    }

    static var isOn: Bool { reason != nil }

    /// Why it's keeping quiet, in a few words for the open notch, so a silent Clawd doesn't look broken.
    static var reason: String? {
        if Focus.isOn { return "Quiet: Focus is on" }
        if Calls.during != .nothing, Calls.inOne { return "Quiet: on a call" }
        if Calls.during != .nothing, Calls.presenting { return "Quiet: screen is mirrored" }
        if inMeeting, Meetings.isOn, Meetings.quietWanted { return "Quiet: in a meeting" }
        return nil
    }
}

/// Looks at the calendar every half minute, and whenever it changes.
@MainActor
final class MeetingWatch {
    private var store = EKEventStore()
    /// Whether `store` was opened with calendar access. One opened before you allowed it stays
    /// empty, so it's opened again once you do.
    private var storeAllowed = false
    private weak var model: NotchModel?
    private var timer: Task<Void, Never>?
    private var watcher: Any?
    /// Meetings Clawd has already rung the bell for.
    private var told: Set<String> = []
    private var meetings: [Meeting] = []

    func start(_ model: NotchModel) {
        self.model = model
        connect()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                self?.look()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Opens the calendar afresh and listens for its changes.
    private func connect() {
        if let watcher { NotificationCenter.default.removeObserver(watcher) }
        store = EKEventStore()
        storeAllowed = Meetings.isAllowed
        watcher = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func look(now: Date = Date()) {
        guard Meetings.isOn, Meetings.isAllowed else {
            if !Meetings.isAllowed { storeAllowed = false }
            Quiet.inMeeting = false
            model?.meeting = nil
            return
        }
        // You allowed the calendar while Notch Buddy was running: the store opened before that sees nothing.
        if !storeAllowed { connect() }
        meetings = Meetings.upcoming(in: store, now: now)
        let current = Meetings.current(meetings, now: now)
        Quiet.inMeeting = current != nil
        model?.meeting = current
        guard let next = Meetings.startingSoon(meetings, now: now, within: Prefs.limit(.meetingSoon)),
              !told.contains(next.id) else { return }
        told.insert(next.id)
        model?.post([Notice(kind: .meetingSoon, word: Meetings.headsUp(next, now: now),
                            detail: next.start.formatted(date: .omitted, time: .shortened))], for: nil)
    }
}
