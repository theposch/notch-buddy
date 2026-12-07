import Foundation
import Testing
@testable import NotchBuddy

/// Chat in the Claude app, seen through its window's Stop button.
@MainActor
struct ChatWatchTests {
    @Test func onlyChatsStopButtonCounts() {
        #expect(ChatWatch.isWriting(buttons: ["Send message", "Stop response"]))
        #expect(ChatWatch.isWriting(buttons: ["", " stop response "]))
        #expect(!ChatWatch.isWriting(buttons: ["Stop", "Send message"]))   // Claude Code's own button
        #expect(!ChatWatch.isWriting(buttons: ["Copy: how the Stop response button works"]))   // only mentions it
        #expect(!ChatWatch.isWriting(buttons: []))
    }

    /// The button flickers when a message is sent: one reading changes nothing, two do.
    @Test func aFlickerIsIgnored() {
        var steady = ChatWatch.Steady()
        #expect(steady.take(true) == nil)
        #expect(steady.take(false) == nil)
        #expect(steady.take(true) == nil)
        #expect(steady.take(true) == true)
        #expect(steady.take(true) == nil)
        #expect(steady.take(false) == nil)
        #expect(steady.take(true) == nil)       // still writing: the gap was one reading
        #expect(steady.take(false) == nil)
        #expect(steady.take(false) == false)
    }

    @Test func theRowIsNamedAfterTheChat() {
        #expect(ChatWatch.name(pageTitle: "Crab story - Claude") == "Crab story")
        #expect(ChatWatch.name(pageTitle: "Claude") == "Chat")          // a new chat has no name yet
        #expect(ChatWatch.name(pageTitle: "New chat - Claude") == "Chat")
        #expect(ChatWatch.name(pageTitle: nil) == "Chat")
        let model = NotchModel()
        model.live = false
        model.hideIdle = false
        model.handle(ChatWatch.event(writing: true, title: "Claude"))
        #expect(model.sessions.first?.name == "Chat")
        // Claude names the chat while it writes its first reply.
        model.handle(ChatWatch.event(writing: false, title: "Crab story - Claude"))
        #expect(model.sessions.first?.name == "Crab story")
    }

    /// macOS forgets the permission on every update; the notch says so instead of going quiet.
    @Test func theNotchSaysWhenChatNeedsAllowingAgain() {
        #expect(NotchModel.chatHint(needsOK: false, hasFigures: false, short: false) == nil)
        #expect(NotchModel.chatHint(needsOK: true, hasFigures: false, short: false)
                == NotchModel.UsageHint(text: "Chat needs allowing again", button: "Allow"))
        #expect(NotchModel.chatHint(needsOK: true, hasFigures: true, short: false) == NotchModel.UsageHint(button: "Allow Chat"))
        let model = NotchModel()
        model.live = false
        #expect(model.usageHint(short: false) == nil)
        model.chatNeedsOK = true
        // Another test may have left usage figures showing, and then there's only room for the button.
        let hint = model.usageHint(short: false)
        #expect(hint == NotchModel.UsageHint(text: "Chat needs allowing again", button: "Allow")
                || hint == NotchModel.UsageHint(button: "Allow Chat"))
    }

    @Test func chatShowsAsARowThatWorksThenFinishes() {
        let model = NotchModel()
        model.live = false
        model.hideIdle = false
        model.handle(ChatWatch.event(writing: true))
        #expect(model.sessions.count == 1)
        #expect(model.sessions.first?.name == "Chat")
        #expect(model.sessions.first?.state == .working)
        #expect(model.sessions.first?.place.steps == [.activate(ChatWatch.app)])
        model.handle(ChatWatch.event(writing: false))
        #expect(model.sessions.first?.state == .done)
        // The next reply uses the same row.
        model.handle(ChatWatch.event(writing: true))
        #expect(model.sessions.count == 1)
        #expect(model.sessions.first?.state == .working)
        // The Claude app quit, or Chat was switched off: nothing is left behind.
        model.handle(ChatWatch.ended())
        #expect(model.sessions.isEmpty)
    }

    /// Settings says when Claude Code was last heard from. Our own watching of Chat isn't that.
    @Test func chatDoesNotCountAsHearingFromClaudeCode() {
        let model = NotchModel()
        model.live = false
        model.handle(ChatWatch.event(writing: true))
        #expect(model.lastHeard == nil)
    }
}
