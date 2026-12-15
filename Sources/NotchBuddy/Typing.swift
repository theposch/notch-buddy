import AppKit
import os

/// Sending a message to a session from the notch. Claude Code has no door for that, so Notch Buddy
/// types it where the session lives, the way each place allows: a terminal's own command for
/// sending text to a pane, a script for Terminal and iTerm2, or pasting into the Claude app.
extension Place {
    /// One way of getting a message into a session and sent.
    enum Delivery: Equatable {
        /// Run a terminal's command-line tool, one command after another (the text, then Return).
        case commands([Command])
        /// Ask Terminal or iTerm2 to type it into the tab with this tty.
        case script(Scriptable, tty: String)
        /// Open the Claude app's conversation, paste, and press Return.
        case paste(URL)
    }

    struct Command: Equatable {
        var tool: String
        var arguments: [String]
    }

    /// A message is one line: Return in the middle would send it early.
    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// How to send `text` to this session, or nil where there's no dependable way
    /// (editor terminals, and terminals that don't take commands).
    func delivery(of text: String) -> Delivery? {
        let text = Self.oneLine(text)
        guard !text.isEmpty else { return nil }
        if let conversation, let url = URL(string: "claude://claude.ai/epitaxy/\(conversation)") { return .paste(url) }
        // The text first, as typed characters, then Return on its own: sent together, Claude Code
        // takes them for a paste and keeps the Return as a line break.
        if let tmuxPane {
            let server = tmuxSocket.map { ["-S", $0] } ?? []
            return .commands([Command(tool: "tmux", arguments: server + ["send-keys", "-t", tmuxPane, "-l", "--", text]),
                              Command(tool: "tmux", arguments: server + ["send-keys", "-t", tmuxPane, "Enter"])])
        }
        if terminal == "Apple_Terminal", let tty { return .script(.terminal, tty: tty) }
        if terminal == "iTerm.app", let tty { return .script(.iTerm, tty: tty) }
        if terminal == "WezTerm", let wezPane {
            let pane = ["cli", "send-text", "--pane-id", wezPane, "--no-paste", "--"]
            return .commands([Command(tool: "wezterm", arguments: pane + [text]),
                              Command(tool: "wezterm", arguments: pane + ["\r"])])
        }
        if let kittyWindow, let kittySocket {
            // kitty reads backslashes as escapes ("\r" is Return), so the message's own are doubled.
            let window = ["@", "--to", kittySocket, "send-text", "--match", "id:\(kittyWindow)", "--"]
            return .commands([Command(tool: "kitten", arguments: window + [text.replacingOccurrences(of: "\\", with: "\\\\")]),
                              Command(tool: "kitten", arguments: window + ["\\r"])])
        }
        return nil
    }

    /// True where a message can be sent from the notch.
    var canSend: Bool { delivery(of: "x") != nil }

    /// The script that types a message (its second argument) into the tab with a tty (its first) and sends it.
    /// Says "sent" when it found the tab.
    static func typeScript(for terminal: Scriptable) -> String {
        switch terminal {
        case .terminal:
            return """
            on run argv
              tell application "Terminal"
                repeat with w in windows
                  repeat with t in tabs of w
                    if tty of t is (item 1 of argv) then
                      do script (item 2 of argv) in t
                      return "sent"
                    end if
                  end repeat
                end repeat
              end tell
              return "no tab"
            end run
            """
        case .iTerm:
            return """
            on run argv
              tell application "iTerm2"
                repeat with w in windows
                  repeat with t in tabs of w
                    repeat with s in sessions of t
                      if tty of s is (item 1 of argv) then
                        tell s to write text (item 2 of argv) newline NO
                        delay 0.15
                        tell s to write text ""
                        return "sent"
                      end if
                    end repeat
                  end repeat
                end repeat
              end tell
              return "no tab"
            end run
            """
        }
    }

    /// Why a message couldn't be sent, in words for the reply box.
    enum SendProblem: Error, Equatable {
        case noWay, toolMissing(String), failed, needsAccessibility, notInFront

        var text: String {
            switch self {
            case .noWay: "Notch Buddy can\u{2019}t type into this kind of window."
            case .toolMissing(let tool): "Couldn\u{2019}t find \(tool) to send it with."
            case .failed: "It didn\u{2019}t go through. The session\u{2019}s tab may have closed."
            case .notInFront: "Copied. The Claude app didn\u{2019}t come forward: press \u{2318}V there."
            case .needsAccessibility: "Copied. Press \u{2318}V in Claude, or allow Accessibility to send directly."
            }
        }
    }

    /// Sends a message to this session. Answers on the main actor: nil when it went, or what went wrong.
    @MainActor
    /// `pictures` are pasted into the chat ahead of the message, where the session lives somewhere that
    /// takes pasted pictures (see `pastesPictures`); elsewhere they're ignored.
    func send(_ text: String, pictures: [URL] = [], done: @escaping @MainActor (SendProblem?) -> Void) {
        let text = Self.oneLine(text)
        guard let delivery = delivery(of: text) else { done(.noWay); return }
        let how = switch delivery { case .commands: "commands"; case .script: "script"; case .paste: "paste" }
        let log = Logger(subsystem: "local.notchbuddy", category: "reply")
        log.notice("sending by \(how, privacy: .public), accessibility \(AXIsProcessTrusted(), privacy: .public)")
        let done: @MainActor (SendProblem?) -> Void = { problem in
            log.notice("sent: \(problem.map { "\($0)" } ?? "ok", privacy: .public)")
            done(problem)
        }
        switch delivery {
        case .commands(let commands):
            Task.detached {
                var problem: SendProblem?
                for (i, command) in commands.enumerated() {
                    guard let path = Self.find(command.tool) else { problem = .toolMissing(command.tool); break }
                    // A breath before Return, so it isn't swallowed into the text.
                    if i > 0 { try? await Task.sleep(for: .milliseconds(150)) }
                    guard Self.runAndWait(path, command.arguments) == 0 else { problem = .failed; break }
                }
                let result = problem
                await MainActor.run { done(result) }
            }
        case .script(let terminal, let tty):
            Task.detached {
                let said = Self.runAndWait("/usr/bin/osascript", ["-e", Self.typeScript(for: terminal), tty, text], capture: true)
                await MainActor.run { done(said == 0 ? nil : .failed) }
            }
        case .paste(let url):
            // Pressing keys in another app needs Accessibility. Without it, leave the message on the
            // clipboard and bring the conversation forward, so ⌘V and Return finish the job.
            let board = NSPasteboard.general
            guard AXIsProcessTrusted() else {
                board.clearContents()
                board.setString(text, forType: .string)
                NSWorkspace.shared.open(url)
                // macOS's own "allow in Accessibility" prompt, so next time it sends by itself.
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                done(.needsAccessibility)
                return
            }
            let before = board.string(forType: .string)
            board.clearContents()
            board.setString(text, forType: .string)
            Task { @MainActor in
                // Bring the Claude app forward on that conversation, and be sure it really is in front
                // before pressing anything: keys go to whatever is frontmost.
                let settings = NSWorkspace.OpenConfiguration()
                settings.activates = true
                let claude = try? await NSWorkspace.shared.open(url, configuration: settings)
                var front = false
                for _ in 0..<20 where !front {
                    try? await Task.sleep(for: .milliseconds(100))
                    front = claude != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == claude?.processIdentifier
                }
                guard front else { done(.notInFront); return }
                // Time for the conversation's message box to be ready.
                try? await Task.sleep(for: .milliseconds(600))
                // Pictures first, so they sit in the message as attachments you can see.
                for picture in pictures {
                    guard let data = try? Data(contentsOf: picture) else { continue }
                    board.clearContents()
                    board.setData(data, forType: picture.pathExtension.lowercased() == "png" ? .png : .tiff)
                    if board.data(forType: .tiff) == nil, let tiff = NSImage(data: data)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
                    Self.press(9, command: true)
                    try? await Task.sleep(for: .milliseconds(900))   // time to take the picture in
                }
                board.clearContents()
                board.setString(text, forType: .string)
                Self.press(9, command: true)    // ⌘V
                try? await Task.sleep(for: .milliseconds(pictures.isEmpty ? 400 : 900))
                Self.press(36)                  // Return
                try? await Task.sleep(for: .milliseconds(600))
                // Your clipboard goes back to what it held.
                if let before, board.string(forType: .string) == text {
                    board.clearContents()
                    board.setString(before, forType: .string)
                }
                done(nil)
            }
        }
    }

    /// True where sending means pressing keys in another app, so the notch must let go of the keyboard first.
    var sendsByPasting: Bool { conversation != nil }
    /// True where pictures can go into the message itself, to show in the chat.
    var pastesPictures: Bool { conversation != nil && AXIsProcessTrusted() }

    private static func press(_ key: CGKeyCode, command: Bool = false) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            if command { event?.flags = .maskCommand }
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Runs a tool and waits for it. With `capture`, also fails unless it printed "sent".
    private nonisolated static func runAndWait(_ path: String, _ arguments: [String], capture: Bool = false) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = capture ? out : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        let said = capture ? String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
        process.waitUntilExit()
        if capture, !said.contains("sent") { return -1 }
        return process.terminationStatus
    }
}
