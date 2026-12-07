import AppKit
import ApplicationServices
import SwiftUI

/// Chat in the Claude desktop app is written on Anthropic's servers, so nothing on the Mac tells us
/// about it the way Claude Code's hooks do. What we can see is the app's window: its
/// "Stop response" button is only there while Claude is writing a reply.
/// Off until switched on in Settings, because macOS has to allow reading another app's window.
enum ChatWatch {
    static let setting = "chatWatch"
    static let sessionID = "claude-chat"
    static let app = "com.anthropic.claudefordesktop"
    /// The button's name. (Claude Code's own is plain "Stop"; those sessions reach us through hooks.)
    static let button = "Stop response"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }
    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows macOS's "allow in Accessibility" prompt, when it hasn't been allowed yet.
    static func ask() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static let settingsPage = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// Asks, and opens the page where it's allowed. After an update macOS keeps the old version's
    /// entry: its switch shows on, and switching it off and on changes nothing for this version.
    /// So that entry is cleared first, and macOS adds a fresh one that works.
    @MainActor
    static func allow() {
        guard !isAllowed else { return }
        // Once is enough: clearing it again would take away the entry you're about to switch on.
        if !cleared, let id = Bundle.main.bundleIdentifier {
            cleared = true
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            if (try? reset.run()) != nil { reset.waitUntilExit() }
        }
        ask()
        NSWorkspace.shared.open(settingsPage)
    }

    @MainActor private static var cleared = false

    /// Whether one of these button names is Chat's Stop button. The whole name has to match:
    /// a button that only mentions it (in a reply, say) doesn't count.
    static func isWriting(buttons: [String]) -> Bool {
        buttons.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(button) == .orderedSame }
    }

    /// The button flickers for a moment when a message is sent, so one reading isn't enough:
    /// two the same in a row change our mind.
    struct Steady {
        private(set) var writing = false
        private var run = 0

        /// Takes one reading; returns the new answer when it has changed.
        mutating func take(_ reading: Bool) -> Bool? {
            guard reading != writing else { run = 0; return nil }
            run += 1
            guard run >= 2 else { return nil }
            (writing, run) = (reading, 0)
            return writing
        }
    }

    /// Chat told as the events Claude Code would send: a message when Claude starts writing, a stop when it's done.
    static func event(writing: Bool, title: String? = nil) -> Data {
        event(writing ? "UserPromptSubmit" : "Stop", title: title)
    }

    /// The Claude app quit, or Chat was switched off: the row goes away.
    static func ended() -> Data { event("SessionEnd", title: nil) }

    private static func event(_ name: String, title: String?) -> Data {
        let event: [String: Any] = [
            "hook_event_name": name,
            "session_id": sessionID,
            ConversationSize.titleKey: self.name(pageTitle: title),
            Place.key: ["app": app],
        ]
        return (try? JSONSerialization.data(withJSONObject: event)) ?? Data()
    }

    /// The chat's name from the page's title ("Crab story - Claude"). A chat that has no name yet is "Chat".
    static func name(pageTitle: String?) -> String {
        var name = (pageTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for ending in [" - Claude", " | Claude", " \u{2013} Claude", " \u{2014} Claude"] where name.hasSuffix(ending) {
            name = String(name.dropLast(ending.count)).trimmingCharacters(in: .whitespaces)
        }
        return ["", "Claude", "New chat", "Untitled"].contains(name) ? "Chat" : name
    }

    /// What one look at the Claude app's windows found.
    struct Look: Sendable {
        /// Whether Claude is writing a reply. Nil when the look couldn't tell (the app didn't answer in time,
        /// or its window holds more than we're willing to read): that says nothing either way.
        var writing: Bool?
        /// The title of the page the Stop button is on: the name of the chat being answered.
        var pageTitle: String?
        var pid: pid_t
    }

    /// Apps built like Claude only describe their window's contents once asked to.
    private static let describe = "AXManualAccessibility"

    /// Looks through the Claude app's windows for Chat's Stop button, stopping as soon as it's found.
    /// Nil when Claude isn't open. `waking`: the first look at this copy of the app, which has to ask it
    /// to describe its windows. That costs the app a little, so it's undone by `rest` when Chat is switched off.
    static func look(waking: (pid_t) -> Bool) -> Look? {
        guard let claude = NSRunningApplication.runningApplications(withBundleIdentifier: app).first else { return nil }
        let pid = claude.processIdentifier
        let element = AXUIElementCreateApplication(pid)
        // Never wait long for an app that's busy: for this app, and for every element inside it.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        AXUIElementSetMessagingTimeout(element, 1)
        if waking(pid) { AXUIElementSetAttributeValue(element, describe as CFString, kCFBooleanTrue) }

        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success else {
            return Look(writing: nil, pid: pid)
        }
        var seen = 0, cut = false
        var title: String?
        func text(_ element: AXUIElement, _ attribute: String) -> String {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            return value as? String ?? ""
        }
        /// True once the Stop button is found; `page` is the title of the page we're inside.
        func walk(_ element: AXUIElement, depth: Int, page: String?) -> Bool {
            guard depth < 80, seen < 20_000 else { cut = true; return false }
            seen += 1
            let role = text(element, kAXRoleAttribute)
            if role == kAXButtonRole {
                guard isWriting(buttons: [text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute)]) else { return false }
                title = page
                return true
            }
            if role == kAXStaticTextRole { return false }   // nothing to find inside text
            var page = page
            if role == "AXWebArea" {
                let name = text(element, kAXTitleAttribute)
                if !name.isEmpty { page = name }
            }
            var children: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
            for child in children as? [AXUIElement] ?? [] where walk(child, depth: depth + 1, page: page) { return true }
            return false
        }
        for window in windows as? [AXUIElement] ?? [] where walk(window, depth: 0, page: nil) {
            return Look(writing: true, pageTitle: title, pid: pid)
        }
        return Look(writing: cut ? nil : false, pid: pid)
    }

    /// Chat was switched off, or Notch Buddy is quitting: the Claude app can stop describing its windows.
    /// Left alone while VoiceOver is on, which needs that description too.
    static func rest(_ pid: pid_t) {
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), describe as CFString, kCFBooleanFalse)
    }
}

/// Looks at the Claude window about once a second while the setting is on, and tells the notch.
@MainActor
final class ChatWatcher {
    private var task: Task<Void, Never>?
    /// The copy of the Claude app we asked to describe its windows.
    private var woken: pid_t?

    func start(_ model: NotchModel) {
        task = Task { [weak self, weak model] in
            var steady = ChatWatch.Steady()
            var title: String?
            var shown = false
            while !Task.isCancelled {
                guard let self, let model else { return }
                let watching = ChatWatch.isOn && ChatWatch.isAllowed
                if model.chatNeedsOK != (ChatWatch.isOn && !watching) { model.chatNeedsOK = ChatWatch.isOn && !watching }
                if !ChatWatch.isOn { self.rest() }

                let woken = self.woken
                let look = watching ? await Task.detached { ChatWatch.look(waking: { $0 != woken }) }.value : nil
                if let look { self.woken = look.pid }
                if let look, let writing = look.writing {
                    // The name of the chat Claude is writing in. Once it's done you may have moved to another chat.
                    if writing { title = look.pageTitle ?? title }
                    if let changed = steady.take(writing) {
                        if changed { title = look.pageTitle }
                        withAnimation(.spring(duration: 0.32, bounce: 0.18)) { model.handle(ChatWatch.event(writing: changed, title: title)) }
                        shown = true
                    } else if writing, steady.writing {
                        model.stillWorking(ChatWatch.sessionID)   // a long reply is still being written
                    }
                } else if look == nil {
                    // Claude isn't open, or Chat is off or not allowed: there's no chat to show.
                    if shown { withAnimation { model.handle(ChatWatch.ended()) } }
                    (steady, title, shown) = (ChatWatch.Steady(), nil, false)
                }
                // Quickly while Claude is in front or writing; otherwise there's less to miss.
                let busy = steady.writing || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ChatWatch.app
                try? await Task.sleep(for: .seconds(!watching ? 3 : busy ? 1 : 2))
            }
        }
    }

    /// Lets the Claude app stop describing its windows, if we asked it to.
    func rest() {
        guard let pid = woken else { return }
        woken = nil
        ChatWatch.rest(pid)
    }
}
