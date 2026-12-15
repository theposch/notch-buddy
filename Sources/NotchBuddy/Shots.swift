import AppKit
import UniformTypeIdentifiers

/// A screenshot waiting to go to Claude with your next message in a session.
struct Shot: Equatable, Sendable {
    var file: URL
    /// What you wrote about it ("the button is cut off").
    var note: String?
}

/// Screenshots for Claude: take one, mark it up, and it goes along with the next message you send
/// in the session you picked. Claude Code asks Notch Buddy's helper about every message you send;
/// the helper answers with where the picture is, and Claude looks at it.
enum Shots {
    /// Kept beside the app's other files, and tidied after a week unless you choose otherwise in Settings.
    static var folder: URL { EventSocket.folder.appending(path: "Screenshots") }
    static let keepSetting = "shotDays", keepChoices = [1, 7, 30]
    static var keptDays: Int { let days = UserDefaults.standard.integer(forKey: keepSetting); return keepChoices.contains(days) ? days : 7 }
    static var keptFor: Double { Double(keptDays) * 24 * 3600 }

    /// Deletes every kept screenshot now. Ones still waiting on a session go too, so the caller takes them off first.
    static func clear(in folder: URL = folder) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
    }
    static func count(in folder: URL = folder) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).count
    }
    /// How long the helper waits for the app to say what's attached. Your message waits with it.
    static let wait: Double = 1

    /// True for the event Claude Code sends when you send a message.
    static func wantsAnswer(_ event: Data) -> Bool {
        guard let e = try? JSONSerialization.jsonObject(with: event) as? [String: Any] else { return false }
        return e["hook_event_name"] as? String == "UserPromptSubmit"
    }

    /// What Claude is told along with your message.
    static func context(for shots: [Shot]) -> String? {
        guard !shots.isEmpty else { return nil }
        let many = shots.count > 1
        var lines = ["The user attached \(many ? "\(shots.count) screenshots" : "a screenshot") to this message with Notch Buddy. "
                     + "Look at \(many ? "each one" : "it") with the Read tool before you answer; \(many ? "they are" : "it is") part of what they're asking about. "
                     + "Marks drawn on \(many ? "them" : "it") (arrows, boxes, labels) are the user pointing things out."]
        for shot in shots {
            lines.append("- \(shot.file.path)" + (shot.note.map { "\n  Their note: \($0)" } ?? ""))
        }
        return lines.joined(separator: "\n")
    }

    /// What the helper prints for Claude Code, from what the app answered. Nothing attached: nothing printed.
    static func output(for reply: Data) -> Data? {
        let context = String(decoding: reply, as: UTF8.self)
        guard !context.isEmpty else { return nil }
        return try? JSONSerialization.data(withJSONObject: [
            "hookSpecificOutput": ["hookEventName": "UserPromptSubmit", "additionalContext": context],
        ])
    }

    /// Saves a marked-up screenshot and says where.
    static func save(_ image: CGImage, now: Date = Date(), in folder: URL = folder) -> URL? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.space))
        let file = folder.appending(path: "Screenshot \(stamp) \(UUID().uuidString.prefix(4)).png")
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: file)) != nil else { return nil }
        return file
    }

    /// Keeps a copy of a picture you dropped on a session, so it's still there when Claude looks,
    /// wherever the original goes. Nil when it isn't a picture.
    static func keep(_ picture: URL, now: Date = Date(), in folder: URL = folder) -> URL? {
        let kind = picture.pathExtension.isEmpty ? "png" : picture.pathExtension.lowercased()
        guard UTType(filenameExtension: kind)?.conforms(to: .image) == true else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = picture.deletingPathExtension().lastPathComponent
        let file = folder.appending(path: "\(name) \(UUID().uuidString.prefix(4)).\(kind)")
        guard (try? FileManager.default.copyItem(at: picture, to: file)) != nil else { return nil }
        // Kept for a week from now, however old the original is.
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        return file
    }

    /// Pictures dropped on a session's row: a file from Finder, the thumbnail macOS shows after a
    /// screenshot, a picture dragged out of a browser. Each is copied, then handed to `attach`.
    /// False when nothing dropped is a picture.
    static func take(_ dropped: [NSItemProvider], attach: @escaping @MainActor (Shot) -> Void) -> Bool {
        let pictures = dropped.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        for picture in pictures {
            // macOS lends us the file only until this returns, so the copy is made right here.
            _ = picture.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { file, _ in
                guard let file, let kept = keep(file) else { return }
                Task { @MainActor in attach(Shot(file: kept)) }
            }
        }
        return !pictures.isEmpty
    }

    /// Old screenshots go after a week, or however long you chose.
    static func tidy(now: Date = Date(), in folder: URL = folder) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(changed) > keptFor { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// macOS has to allow Notch Buddy to see the screen. It asks the first time.
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Lets you drag out a part of the screen, the same way ⇧⌘4 does. Nil when you press Escape.
    @MainActor
    static func capture(then done: @escaping @MainActor (CGImage?) -> Void) {
        if !isAllowed { CGRequestScreenCaptureAccess() }
        let file = FileManager.default.temporaryDirectory.appending(path: "notch-buddy-\(UUID().uuidString).png")
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-i", "-x", "-t", "png", file.path]
        tool.terminationHandler = { _ in
            let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            try? FileManager.default.removeItem(at: file)
            Task { @MainActor in done(image) }
        }
        do { try tool.run() } catch { done(nil) }
    }
}
