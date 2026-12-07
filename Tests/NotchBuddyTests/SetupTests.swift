import Foundation
import Testing
@testable import NotchBuddy

/// The setup guide: what each answer to "Where do you use Claude?" needs setting up.
@Suite struct SetupTests {
    @Test func terminalOnlyNeedsConnecting() {
        #expect(Setup.jobs(for: [.terminal]) == [.connect])
    }

    @Test func chatOnlyNeedsNoConnecting() {
        // Chat isn't Claude Code: nothing to connect, but its window and the app's login to read.
        #expect(Setup.jobs(for: [.chat]) == [.chat, .usage])
    }

    @Test func codeTabConnectsAndReadsTheAppsUsage() {
        #expect(Setup.jobs(for: [.code]) == [.connect, .usage])
    }

    @Test func everythingListsEachJobOnce() {
        #expect(Setup.jobs(for: [.terminal, .code, .chat]) == [.connect, .chat, .usage])
    }

    @Test func nothingPickedNeedsNothing() {
        #expect(Setup.jobs(for: []).isEmpty)
    }

    @Test func headingCountsTheJobs() {
        #expect(Setup.heading(jobs: 1) == "One quick OK")
        #expect(Setup.heading(jobs: 2) == "Two quick OKs")
        #expect(Setup.heading(jobs: 3) == "Three quick OKs")
    }

    @Test func stepsGoForwardAndBack() {
        #expect(Setup.Step.welcome.back == nil)
        #expect(Setup.Step.welcome.next == .uses)
        #expect(Setup.Step.jobs.back == .uses)
        #expect(Setup.Step.done.next == nil)
    }

    @Test func everyStepHasARealAnimation() throws {
        // The page ignores a name it doesn't know and Clawd would pick a hobby of his own.
        // Found from this file's own place, so it doesn't matter where the tests are run from.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let page = try String(contentsOf: root.appending(path: "Resources/clawd.html"), encoding: .utf8)
        for step in Setup.Step.allCases {
            #expect(page.contains("(\"\(step.animation)\","), "no animation called \(step.animation)")
        }
    }
}
