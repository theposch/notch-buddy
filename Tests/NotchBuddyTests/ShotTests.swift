import AppKit
import Foundation
import Testing
@testable import NotchBuddy

/// Screenshots for Claude: held for a session, handed over with your next message, and marked up.
@MainActor
@Suite(.serialized)
struct ShotTests {
    let model: NotchModel = {
        let m = NotchModel()
        m.live = false
        return m
    }()

    func send(_ name: String, session: String = "s") {
        model.handle(try! JSONSerialization.data(withJSONObject: ["hook_event_name": name, "session_id": session, "cwd": "/x/\(session)"]))
    }

    func blank(_ width: Int = 400, _ height: Int = 300) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return c.makeImage()!
    }

    /// The colour at a point, counted from the top left like marks are.
    func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let rep = NSBitmapImageRep(cgImage: image)
        let color = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
        return [UInt8(color.redComponent * 255), UInt8(color.greenComponent * 255), UInt8(color.blueComponent * 255)]
    }

    @Test func goesWithTheNextMessageInThatSessionOnly() {
        send("SessionStart", session: "a")
        send("SessionStart", session: "b")
        model.attach(Shot(file: URL(fileURLWithPath: "/tmp/one.png"), note: "the button is cut off"), to: "a")
        #expect(model.all.first { $0.id == "a" }?.shots.count == 1)

        // A message in the other session takes nothing.
        #expect(model.takeShots(for: "b") == nil)
        send("UserPromptSubmit", session: "b")
        #expect(model.all.first { $0.id == "a" }?.shots.count == 1)

        // Sending a message in its own session hands it over, once.
        send("UserPromptSubmit", session: "a")
        #expect(model.all.first { $0.id == "a" }?.shots.isEmpty == true)
        #expect(model.takeShots(for: "a") == nil)
    }

    @Test func tellsClaudeWhereToLook() {
        let one = Shots.context(for: [Shot(file: URL(fileURLWithPath: "/tmp/one.png"), note: "the button is cut off")])
        #expect(one?.contains("/tmp/one.png") == true)
        #expect(one?.contains("Their note: the button is cut off") == true)
        #expect(one?.contains("a screenshot") == true)
        let two = Shots.context(for: [Shot(file: URL(fileURLWithPath: "/tmp/one.png")), Shot(file: URL(fileURLWithPath: "/tmp/two.png"))])
        #expect(two?.contains("2 screenshots") == true)
        #expect(two?.contains("/tmp/two.png") == true)
        #expect(Shots.context(for: []) == nil)
    }

    @Test func helperPrintsWhatClaudeCodeExpects() throws {
        let printed = try #require(Shots.output(for: Data("look at /tmp/one.png".utf8)))
        let json = try #require(try JSONSerialization.jsonObject(with: printed) as? [String: [String: String]])
        #expect(json["hookSpecificOutput"]?["hookEventName"] == "UserPromptSubmit")
        #expect(json["hookSpecificOutput"]?["additionalContext"] == "look at /tmp/one.png")
        #expect(Shots.output(for: Data()) == nil)   // nothing attached: nothing printed, the message goes as it is
    }

    @Test func helperOnlyAsksWhenYouSendAMessage() {
        func event(_ name: String) -> Data { try! JSONSerialization.data(withJSONObject: ["hook_event_name": name, "session_id": "s"]) }
        #expect(Shots.wantsAnswer(event("UserPromptSubmit")))
        #expect(!Shots.wantsAnswer(event("PreToolUse")))
        #expect(!Permission.wantsAnswer(event("UserPromptSubmit")))
    }

    @Test func theAppAnswersTheHelperOverTheSocket() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "nb-\(UUID().uuidString.prefix(6)).sock").path
        defer { unlink(path) }
        send("SessionStart")
        model.attach(Shot(file: URL(fileURLWithPath: "/tmp/one.png")), to: "s")
        let model = model
        let listener = EventListener(path: path, onEvent: { data, reply in
            Task { @MainActor in model.handle(data, reply: reply) }
        })
        #expect(listener != nil)
        let event = try JSONSerialization.data(withJSONObject: ["hook_event_name": "UserPromptSubmit", "session_id": "s", "cwd": "/x/s"])
        let first = await Task.detached { HookHelper.send(event, to: path, wait: Shots.wait) }.value
        #expect(first.map { String(decoding: $0, as: UTF8.self) }?.contains("/tmp/one.png") == true)
        // The next message has nothing attached, and isn't held up.
        let started = Date()
        let second = await Task.detached { HookHelper.send(event, to: path, wait: Shots.wait) }.value
        #expect(second == nil)
        #expect(Date().timeIntervalSince(started) < 0.5)
    }

    @Test func onlyClaudeCodeSessionsCanTakeOne() {
        send("SessionStart", session: "a")
        send("SessionStart", session: ChatWatch.sessionID)
        #expect(model.shotTargets.map(\.id) == ["a"])
    }

    @Test func marksAreDrawnOnThePicture() throws {
        let image = blank()
        let marked = try #require(Mark.draw([Mark(shape: .box(CGRect(x: 100, y: 50, width: 200, height: 100)), color: "#FF453A"),
                                             Mark(shape: .arrow(from: CGPoint(x: 20, y: 280), to: CGPoint(x: 90, y: 200)), color: "#0A84FF"),
                                             Mark(shape: .label("Here", at: CGPoint(x: 150, y: 250)), color: "#FF453A")], on: image))
        #expect(marked.width == 400 && marked.height == 300)
        // The box's top edge, near the top of the picture, is red; its middle is still white.
        let edge = pixel(marked, 200, 50)
        #expect(edge[0] > 200 && edge[1] < 120 && edge[2] < 120)
        #expect(pixel(marked, 200, 100).allSatisfy { $0 > 250 })
        // The arrow's tail is blue.
        let tail = pixel(marked, 30, 268)
        #expect(tail[2] > 180 && tail[0] < 120)
        // Nothing drawn: the picture comes back as it was.
        #expect(pixel(try #require(Mark.draw([], on: image)), 200, 50).allSatisfy { $0 > 250 })
    }

    @Test func aClickWithoutADragIsntAMark() {
        #expect(!Mark(shape: .arrow(from: .zero, to: CGPoint(x: 2, y: 2)), color: "").isWorthKeeping)
        #expect(Mark(shape: .arrow(from: .zero, to: CGPoint(x: 40, y: 0)), color: "").isWorthKeeping)
        #expect(!Mark(shape: .box(CGRect(x: 0, y: 0, width: 1, height: 30)), color: "").isWorthKeeping)
        #expect(!Mark(shape: .label("  ", at: .zero), color: "").isWorthKeeping)
        #expect(Mark(shape: .label("Here", at: .zero), color: "").isWorthKeeping)
    }

    @Test func aDroppedPictureIsCopiedAndKeptAWeekFromNow() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nb-drop-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try #require(Shots.save(blank(40, 30), in: folder.appending(path: "desktop")))
        // An old screenshot from the Desktop.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 24 * 3600)], ofItemAtPath: original.path)
        let kept = try #require(Shots.keep(original, in: folder.appending(path: "kept")))
        #expect(kept != original && kept.pathExtension == "png")
        Shots.tidy(in: folder.appending(path: "kept"))
        #expect(FileManager.default.fileExists(atPath: kept.path))      // not thrown out for the original's age
        #expect(FileManager.default.fileExists(atPath: original.path))   // and the original is left alone

        // Things that aren't pictures are turned away.
        let notes = folder.appending(path: "notes.txt")
        try Data("hello".utf8).write(to: notes)
        #expect(Shots.keep(notes, in: folder.appending(path: "kept")) == nil)
    }

    @Test func droppingAPictureFileAttachesIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nb-drop-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try #require(Shots.save(blank(40, 30), in: folder))
        send("SessionStart")
        let model = model
        let provider = try #require(NSItemProvider(contentsOf: original))
        #expect(Shots.take([provider]) { shot in model.attach(shot, to: "s") })
        for _ in 0..<40 where model.all.first(where: { $0.id == "s" })?.shots.isEmpty != false { try await Task.sleep(for: .milliseconds(50)) }
        let shot = try #require(model.all.first { $0.id == "s" }?.shots.first)
        defer { try? FileManager.default.removeItem(at: shot.file) }
        #expect(shot.file != original && FileManager.default.fileExists(atPath: shot.file.path))
        // Text dragged onto a row isn't taken.
        #expect(!Shots.take([NSItemProvider(object: "hello" as NSString)]) { _ in })
    }

    @Test func savedThenTidiedAfterAWeek() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nb-shots-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try #require(Shots.save(blank(40, 30), in: folder))
        #expect(NSImage(contentsOf: file)?.representations.first?.pixelsWide == 40)
        Shots.tidy(in: folder)
        #expect(FileManager.default.fileExists(atPath: file.path))
        Shots.tidy(now: Date().addingTimeInterval(Shots.keptFor + 60), in: folder)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

/// How long screenshots are kept is yours to choose, and they can all go at once.
@Suite(.serialized)
struct ShotKeepingTests {
    @Test func keptForAWeekUnlessYouChoose() {
        let defaults = UserDefaults.standard, before = defaults.object(forKey: Shots.keepSetting)
        defer { defaults.set(before, forKey: Shots.keepSetting) }
        defaults.removeObject(forKey: Shots.keepSetting)
        #expect(Shots.keptDays == 7)
        defaults.set(1, forKey: Shots.keepSetting)
        #expect(Shots.keptFor == 24 * 3600)
        defaults.set(999, forKey: Shots.keepSetting)        // not one of the choices
        #expect(Shots.keptDays == 7)
    }

    @Test func deleteNowEmptiesTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nb-shots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([1]).write(to: folder.appending(path: "a.png"))
        try Data([2]).write(to: folder.appending(path: "b.png"))
        #expect(Shots.count(in: folder) == 2)
        Shots.clear(in: folder)
        #expect(Shots.count(in: folder) == 0)
    }
}

