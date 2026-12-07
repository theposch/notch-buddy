import Foundation

/// The setup guide's choices: what it asks, and what each answer means has to be set up.
/// Kept apart from its window (SetupView) so it can be tested.
enum Setup {
    /// The guide's four screens, in order.
    enum Step: Int, CaseIterable {
        case welcome, uses, jobs, done

        /// What Clawd does beside this screen (an animation in clawd.html).
        var animation: String {
            switch self {
            case .welcome: "wave"
            case .uses: "telescope"
            case .jobs: "unpack"
            case .done: "party"
            }
        }

        var next: Step? { Step(rawValue: rawValue + 1) }
        var back: Step? { Step(rawValue: rawValue - 1) }
    }

    /// Where you use Claude. You can pick several.
    enum Use: String, CaseIterable {
        case terminal, code, chat

        var title: String {
            switch self {
            case .terminal: "Terminal or an editor"
            case .code: "Claude app: Code"
            case .chat: "Claude app: Chat"
            }
        }

        var text: String {
            switch self {
            case .terminal: "Claude Code in Terminal, Cursor, VS Code and others."
            case .code: "The Code tab in the Claude desktop app."
            case .chat: "Regular chats in the Claude desktop app."
            }
        }

        var symbol: String {
            switch self {
            case .terminal: "terminal"
            case .code: "macwindow"
            case .chat: "bubble.left"
            }
        }
    }

    /// One thing to OK on the "set up" screen.
    enum Job: String, CaseIterable {
        /// Add Notch Buddy to Claude Code's settings file, so sessions report to it.
        case connect
        /// Let Notch Buddy look at the Claude app's window, to see a chat being answered.
        case chat
        /// Read the Claude app's login, to ask how much of your limit is left.
        case usage

        var title: String {
            switch self {
            case .connect: "Connect Claude Code"
            case .chat: "Show Chat"
            case .usage: "Show usage"
            }
        }

        var text: String {
            switch self {
            case .connect: "Adds Notch Buddy to its settings file. Easy to undo."
            case .chat: "Sees the open chat\u{2019}s name and when Claude is writing."
            case .usage: "Reads the Claude app\u{2019}s login on this Mac to get your limit."
            }
        }

        var symbol: String {
            switch self {
            case .connect: "terminal"
            case .chat: "bubble.left"
            case .usage: "gauge.with.dots.needle.33percent"
            }
        }
    }

    /// What your picks need, in the order the screen lists them.
    /// Claude Code in the Terminal reports its own usage once connected; the Claude app doesn't,
    /// so picking either of its tabs adds reading the app's login.
    static func jobs(for uses: Set<Use>) -> [Job] {
        var jobs: [Job] = []
        if uses.contains(.terminal) || uses.contains(.code) { jobs.append(.connect) }
        if uses.contains(.chat) { jobs.append(.chat) }
        if uses.contains(.code) || uses.contains(.chat) { jobs.append(.usage) }
        return jobs
    }

    /// The "set up" screen's title: "One quick OK", "Two quick OKs", …
    static func heading(jobs count: Int) -> String {
        switch count {
        case 1: "One quick OK"
        case 2: "Two quick OKs"
        case 3: "Three quick OKs"
        default: "A few quick OKs"
        }
    }
}
