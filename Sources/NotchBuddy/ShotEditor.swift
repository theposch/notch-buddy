import AppKit
import SwiftUI

/// Something drawn on a screenshot. Positions are in the picture's own pixels, from its top left.
struct Mark: Equatable {
    enum Shape: Equatable {
        case arrow(from: CGPoint, to: CGPoint)
        case box(CGRect)
        case pen([CGPoint])
        case label(String, at: CGPoint)
    }

    var shape: Shape
    var color: String

    static let colors = ["#FF453A", "#FFD60A", "#0A84FF"]

    /// A click without a drag isn't a mark.
    var isWorthKeeping: Bool {
        switch shape {
        case .arrow(let from, let to): hypot(to.x - from.x, to.y - from.y) > 6
        case .box(let rect): rect.width > 4 && rect.height > 4
        case .pen(let points): points.count > 1
        case .label(let text, _): !text.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Draws a screenshot with its marks on top.
    static func draw(_ marks: [Mark], on image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // From here on, y runs down from the top, like the marks.
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        // Thick enough to see on a big screenshot, not clumsy on a small one.
        let line = max(3, CGFloat(max(width, height)) / 320)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        for mark in marks {
            let color = NSColor(Color(hex: mark.color)).cgColor
            c.setStrokeColor(color)
            c.setFillColor(color)
            c.setLineWidth(line)
            // A soft dark edge keeps a mark readable on any background.
            c.setShadow(offset: .zero, blur: line, color: CGColor(gray: 0, alpha: 0.55))
            switch mark.shape {
            case .arrow(let from, let to):
                let angle = atan2(to.y - from.y, to.x - from.x), head = line * 4.5
                let neck = CGPoint(x: to.x - cos(angle) * head * 0.8, y: to.y - sin(angle) * head * 0.8)
                c.move(to: from); c.addLine(to: neck); c.strokePath()
                c.move(to: to)
                c.addLine(to: CGPoint(x: to.x - cos(angle - 0.45) * head, y: to.y - sin(angle - 0.45) * head))
                c.addLine(to: CGPoint(x: to.x - cos(angle + 0.45) * head, y: to.y - sin(angle + 0.45) * head))
                c.closePath(); c.fillPath()
            case .box(let rect):
                c.stroke(rect.standardized)
            case .pen(let points):
                guard let first = points.first else { continue }
                c.move(to: first)
                points.dropFirst().forEach { c.addLine(to: $0) }
                c.strokePath()
            case .label(let text, let at):
                let font = NSFont.systemFont(ofSize: line * 6, weight: .bold)
                let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
                let size = words.size(), pad = line * 1.5
                let back = CGRect(x: at.x, y: at.y - size.height / 2 - pad, width: size.width + pad * 2, height: size.height + pad * 2)
                c.addPath(CGPath(roundedRect: back, cornerWidth: pad * 1.5, cornerHeight: pad * 1.5, transform: nil))
                c.fillPath()
                c.setShadow(offset: .zero, blur: 0, color: nil)
                let before = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
                words.draw(at: CGPoint(x: back.minX + pad, y: back.minY + pad))
                NSGraphicsContext.current = before
            }
        }
        return c.makeImage()
    }
}

/// The window where you mark up a screenshot and choose which session gets it.
struct ShotEditor: View {
    enum Tool: String, CaseIterable {
        case arrow, box, pen, label

        var symbol: String {
            switch self {
            case .arrow: "arrow.up.right"
            case .box: "rectangle"
            case .pen: "scribble"
            case .label: "textformat"
            }
        }
        var help: String {
            switch self {
            case .arrow: "Arrow: drag from the tail to the point"
            case .box: "Box: drag around something"
            case .pen: "Pen: draw freely"
            case .label: "Label: type it below, then click where it goes"
            }
        }
    }

    let image: CGImage
    /// The sessions that can take it, and the one it was started from.
    let sessions: [(id: String, name: String)]
    let attach: (CGImage, String, String?) -> Void
    let close: () -> Void

    @State private var tool = Tool.arrow
    @State private var color = Mark.colors[0]
    @State private var marks: [Mark] = []
    @State private var draft: Mark?
    @State private var label = ""
    @State private var note = ""
    @State private var session: String
    @State private var copied = false

    init(image: CGImage, sessions: [(id: String, name: String)], chosen: String?,
         attach: @escaping (CGImage, String, String?) -> Void, close: @escaping () -> Void) {
        self.image = image
        self.sessions = sessions
        self.attach = attach
        self.close = close
        _session = State(initialValue: chosen ?? sessions.first?.id ?? "")
    }

    private var drawn: CGImage { Mark.draw(marks + (draft.map { [$0] } ?? []), on: image) ?? image }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Tool", selection: $tool) {
                    ForEach(Tool.allCases, id: \.self) { Image(systemName: $0.symbol).help($0.help).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                HStack(spacing: 7) {
                    ForEach(Mark.colors, id: \.self) { hex in Swatch(hex: hex, chosen: color == hex) { color = hex } }
                }
                if tool == .label {
                    TextField("Label, then click the picture", text: $label).textFieldStyle(.roundedBorder).frame(width: 220)
                }
                Spacer()
                Button("Undo") { _ = marks.popLast() }.disabled(marks.isEmpty).keyboardShortcut("z")
            }
            .padding(12)

            GeometryReader { space in
                let size = fitted(in: space.size)
                let scale = CGFloat(image.width) / max(1, size.width)
                Image(decorative: drawn, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            draft = mark(from: drag.startLocation, to: drag.location, scale: scale, adding: drag.location)
                        }
                        .onEnded { _ in
                            if let draft, draft.isWorthKeeping { marks.append(draft) }
                            draft = nil
                        })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16)

            HStack(spacing: 10) {
                if sessions.isEmpty {
                    Text("No Claude Code sessions to give it to.").foregroundStyle(.secondary)
                } else {
                    Text("For")
                    Picker("Session", selection: $session) {
                        ForEach(sessions, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                TextField("A note for Claude (optional)", text: $note).textFieldStyle(.roundedBorder)
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([NSImage(cgImage: drawn, size: .zero)])
                    copied = true
                }
                .help("Copies the picture, to paste anywhere")
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Attach") {
                    let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    attach(drawn, session, words.isEmpty ? nil : words)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(sessions.isEmpty)
                .help("Goes to Claude with the next message you send in that session")
            }
            .padding(12)
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    /// The picture as big as fits, never bigger than it is.
    private func fitted(in space: CGSize) -> CGSize {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1, min(space.width / width, space.height / height))
        return CGSize(width: max(1, width * scale), height: max(1, height * scale))
    }

    private func mark(from start: CGPoint, to end: CGPoint, scale: CGFloat, adding point: CGPoint) -> Mark {
        let a = CGPoint(x: start.x * scale, y: start.y * scale), b = CGPoint(x: end.x * scale, y: end.y * scale)
        switch tool {
        case .arrow: return Mark(shape: .arrow(from: a, to: b), color: color)
        case .box: return Mark(shape: .box(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))), color: color)
        case .pen:
            var points: [CGPoint] = []
            if case .pen(let soFar)? = draft?.shape { points = soFar }
            return Mark(shape: .pen(points + [b]), color: color)
        case .label: return Mark(shape: .label(label, at: b), color: color)
        }
    }
}

/// Opens the editor for a fresh screenshot. One at a time.
@MainActor
final class ShotWindow {
    private var window: NSWindow?

    func show(_ image: CGImage, model: NotchModel, for chosen: String?) {
        window?.close()
        let sessions = model.shotTargets.map { (id: $0.id, name: $0.name) }
        let editor = ShotEditor(image: image, sessions: sessions, chosen: sessions.contains { $0.id == chosen } ? chosen : nil,
                                attach: { [weak self, weak model] picture, session, note in
            if let file = Shots.save(picture) { model?.attach(Shot(file: file, note: note), to: session) }
            self?.close()
        }, close: { [weak self] in self?.close() })
        let window = NSWindow(contentViewController: NSHostingController(rootView: editor))
        window.styleMask = [.titled, .closable, .resizable]
        window.title = "Screenshot for Claude"
        window.isReleasedWhenClosed = false
        // Room for the picture, within the screen.
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        window.setContentSize(CGSize(width: min(screen.width * 0.85, max(720, CGFloat(image.width) / scale + 32)),
                                     height: min(screen.height * 0.85, max(480, CGFloat(image.height) / scale + 120))))
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        window?.close()
        window = nil
    }
}
