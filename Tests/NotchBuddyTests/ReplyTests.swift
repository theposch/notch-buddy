import Foundation
import Testing
@testable import NotchBuddy

/// Replying from the notch: how a message reaches each kind of session, and when the box shows.
@MainActor
@Suite(.serialized)
struct ReplyTests {
    func place(_ info: [String: String]) -> Place {
        Place(event: ["cwd": "/x/app", Place.key: info])
    }

    @Test func tmuxGetsTheTextThenReturnOnItsOwn() {
        let delivery = place(["tmuxPane": "%3", "tmuxSocket": "/tmp/tmux-501/default", "terminal": "iTerm.app", "tty": "/dev/ttys001"])
            .delivery(of: "fix the header -- please")
        #expect(delivery == .commands([
            Place.Command(tool: "tmux", arguments: ["-S", "/tmp/tmux-501/default", "send-keys", "-t", "%3", "-l", "--", "fix the header -- please"]),
            Place.Command(tool: "tmux", arguments: ["-S", "/tmp/tmux-501/default", "send-keys", "-t", "%3", "Enter"]),
        ]))
    }

    @Test func terminalAndITermAreScriptedByTab() {
        #expect(place(["terminal": "Apple_Terminal", "tty": "/dev/ttys004"]).delivery(of: "hi") == .script(.terminal, tty: "/dev/ttys004"))
        #expect(place(["terminal": "iTerm.app", "tty": "/dev/ttys005"]).delivery(of: "hi") == .script(.iTerm, tty: "/dev/ttys005"))
        #expect(Place.typeScript(for: .terminal).contains("do script (item 2 of argv) in t"))
        #expect(Place.typeScript(for: .iTerm).contains("write text (item 2 of argv) newline NO"))
    }

    @Test func wezTermAndKittyUseTheirOwnTools() {
        #expect(place(["terminal": "WezTerm", "wezPane": "7"]).delivery(of: "hi") == .commands([
            Place.Command(tool: "wezterm", arguments: ["cli", "send-text", "--pane-id", "7", "--no-paste", "--", "hi"]),
            Place.Command(tool: "wezterm", arguments: ["cli", "send-text", "--pane-id", "7", "--no-paste", "--", "\r"]),
        ]))
        // kitty reads backslashes as escapes, so the message's own are doubled and Return is "\r" spelled out.
        #expect(place(["kittyWindow": "2", "kittySocket": "unix:/tmp/kitty"]).delivery(of: #"path C:\new"#) == .commands([
            Place.Command(tool: "kitten", arguments: ["@", "--to", "unix:/tmp/kitty", "send-text", "--match", "id:2", "--", #"path C:\\new"#]),
            Place.Command(tool: "kitten", arguments: ["@", "--to", "unix:/tmp/kitty", "send-text", "--match", "id:2", "--", #"\r"#]),
        ]))
    }

    @Test func theClaudeAppGetsAPaste() {
        let delivery = place(["conversation": "local_abc", "app": "com.anthropic.claudefordesktop"]).delivery(of: "hi")
        #expect(delivery == .paste(URL(string: "claude://claude.ai/epitaxy/local_abc")!))
    }

    @Test func editorsAndUnknownTerminalsCantBeTypedInto() {
        #expect(place(["terminal": "vscode", "app": "com.todesktop.230313mzl4w4u92", "tty": "/dev/ttys009"]).delivery(of: "hi") == nil)
        #expect(!place(["terminal": "ghostty", "tty": "/dev/ttys009"]).canSend)
        #expect(place(["terminal": "Apple_Terminal", "tty": "/dev/ttys004"]).delivery(of: "  \n ") == nil)   // nothing to send
    }

    /// The real thing, where tmux is installed: a message typed into a pane arrives, with Return.
    @Test func reallyTypesIntoATmuxPane() async throws {
        guard let tmux = Place.find("tmux") else { return }
        let folder = FileManager.default.temporaryDirectory.appending(path: "nb-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let socket = folder.appending(path: "t.sock").path, heard = folder.appending(path: "heard.txt").path
        func run(_ arguments: [String]) -> String {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tmux); p.arguments = ["-S", socket] + arguments
            let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = run(["new-session", "-d", "-x", "80", "-y", "24", "cat > '\(heard)'"])
        defer { _ = run(["kill-server"]) }
        let pane = run(["list-panes", "-F", "#{pane_id}"])
        try #require(pane.hasPrefix("%"))

        let problem: Place.SendProblem? = await withCheckedContinuation { done in
            place(["tmuxPane": pane, "tmuxSocket": socket]).send("fix the header\nplease -- it's cut off") { done.resume(returning: $0) }
        }
        #expect(problem == nil)
        for _ in 0..<40 where (try? String(contentsOfFile: heard, encoding: .utf8))?.isEmpty != false { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try String(contentsOfFile: heard, encoding: .utf8) == "fix the header please -- it's cut off\n")
    }

    @Test func aMessageIsOneLine() {
        #expect(Place.oneLine("first\nsecond  \n\n third") == "first second third")
        #expect(Place.oneLine("  hi  ") == "hi")
    }

    // MARK: The box

    let model: NotchModel = {
        let m = NotchModel()
        m.live = false
        return m
    }()

    func send(_ name: String, session: String = "s", info: [String: String] = ["terminal": "Apple_Terminal", "tty": "/dev/ttys004"], more: [String: Any] = [:]) {
        var e: [String: Any] = ["hook_event_name": name, "session_id": session, "cwd": "/x/\(session)", Place.key: info]
        more.forEach { e[$0.key] = $0.value }
        model.handle(try! JSONSerialization.data(withJSONObject: e))
    }

    @Test func droppingAPictureOpensTheBox() {
        send("SessionStart")
        var opened: [Bool] = []
        model.onCompose = { opened.append($0) }
        let before = model.height(of: model.all[0], width: 500)
        model.attach(Shot(file: URL(fileURLWithPath: "/tmp/one.png")), to: "s")
        #expect(model.composing == "s")
        #expect(opened == [true])
        #expect(model.height(of: model.all[0], width: 500) == before + NotchModel.replyHeight)   // the notch grows to fit it
        model.draft = "the button is cut off"
        model.cancelCompose()
        #expect(model.composing == nil && model.draft.isEmpty)
        #expect(opened == [true, false])
        #expect(model.all[0].shots.count == 1)   // the picture still waits for your next message
    }

    @Test func noBoxWhereItCantBeSentOrWouldAnswerARequest() {
        // An editor's terminal: the picture is held as before, and no box opens.
        send("SessionStart", session: "editor", info: ["terminal": "vscode", "tty": "/dev/ttys009"])
        model.attach(Shot(file: URL(fileURLWithPath: "/tmp/one.png")), to: "editor")
        #expect(model.composing == nil)
        #expect(model.all.first { $0.id == "editor" }?.shots.count == 1)

        // Waiting on Allow or Deny: typing there would answer the question.
        send("SessionStart")
        send("PermissionRequest", more: ["tool_name": "Bash", "tool_input": ["command": "ls"]])
        #expect(!model.canReply(to: model.all.first { $0.id == "s" }!))
        model.compose(for: "s")
        #expect(model.composing == nil)
    }

    /// Clicking a finished session's row normally jumps there and clears the row. Mid-reply it must not.
    @Test func clickingTheRowMidReplyKeepsTheBox() {
        send("SessionStart")
        send("Stop")
        model.compose(for: "s")
        model.draft = "one more thing"
        var focused = 0
        model.onCompose = { if $0 { focused += 1 } }
        model.open(model.all[0])
        #expect(model.composing == "s" && model.draft == "one more thing")
        #expect(model.rows.contains { $0.id == "s" })
        #expect(model.isComposing)
        #expect(focused == 1)   // the cursor goes back in the box
    }

    @Test func nothingToSendSendsNothing() {
        send("SessionStart")
        model.compose(for: "s")
        model.draft = "   "
        model.sendDraft()
        #expect(!model.sending && model.composing == "s")
    }
}
