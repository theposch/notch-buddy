import AppKit
import SwiftUI

/// The setup guide: four screens in their own window. Clawd on the left, one thing to do on the right.
/// It opens the first time Notch Buddy runs, and again from Settings > General.
struct SetupView: View {
    let model: NotchModel
    let close: () -> Void

    @State private var step = Setup.Step.welcome
    @State private var uses: Set<Setup.Use> = []
    @State private var connected = Connection().isConnected
    @State private var connectProblem: String?
    @AppStorage(ChatWatch.setting) private var chat = false
    @State private var chatAllowed = ChatWatch.isAllowed
    @AppStorage(LoginUsage.Source.desktop.setting) private var usageOn = false
    @State private var openAtLogin = LoginItem.isOn

    static let size = CGSize(width: 920, height: 580)
    static let page = Color(hex: "#FAF9F5"), stage = Color(hex: "#EAE5D8")
    static let ink = Color(hex: "#141413"), copy = Color(hex: "#3D3D3A"), dim = Color(hex: "#5E5D59")
    static let tile = Color(hex: "#F6E4DC"), tileInk = Color(hex: "#B4532F"), track = Color(hex: "#D5D0C3")
    static let green = Color(hex: "#1E8E3E"), red = Color(hex: "#B3261E")

    private var jobs: [Setup.Job] { Setup.jobs(for: uses) }
    private var desktop: LoginUsage? { model.loginChecks.first { $0.source == .desktop } }

    var body: some View {
        HStack(spacing: 0) {
            ClawdView(mode: "life", color: Prefs.clay, follow: step.animation, light: true)
                .frame(width: 400, height: 260)
                .frame(width: 440)
                .frame(maxHeight: .infinity)
                .background(Self.stage)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 64)   // never under the Back button
                progress
                Group {
                    switch step {
                    case .welcome: welcome
                    case .uses: whereYouUse
                    case .jobs: setUp
                    case .done: allSet
                    }
                }
                .id(step)
                .transition(.opacity)
                Spacer(minLength: 20)
            }
            .padding(.horizontal, 52)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) { if let back = step.back { backButton(to: back) } }
            .background(Self.page)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .ignoresSafeArea()
        .tint(NotchView.clay)
        // macOS doesn't say when you allow something in System Settings, so keep looking.
        .task {
            while !Task.isCancelled {
                chatAllowed = ChatWatch.isAllowed
                connected = Connection().isConnected
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func go(_ to: Setup.Step) { withAnimation(.easeInOut(duration: 0.2)) { step = to } }

    // MARK: The four screens

    private var welcome: some View {
        screen(title: "Meet Clawd",
               text: "Notch Buddy lives in your Mac\u{2019}s notch and shows what Claude is up to, so you can stop checking on it.",
               button: "Get started") { go(.uses) } content: {
            VStack(alignment: .leading, spacing: 16) {
                SetupItem(symbol: "list.bullet", title: "See every session", text: "What each one is doing, and which need you.") { EmptyView() }
                SetupItem(symbol: "checkmark", title: "Answer from the notch", text: "Allow or deny a step without switching windows.") { EmptyView() }
                SetupItem(symbol: "clock", title: "Keep an eye on usage", text: "How much of your limit is left, at a glance.") { EmptyView() }
            }
        }
    }

    private var whereYouUse: some View {
        screen(title: "Where do you use Claude?",
               text: "Pick all that apply. Notch Buddy sets up only what you need.",
               button: "Continue", ready: !uses.isEmpty) { go(.jobs) } content: {
            VStack(spacing: 10) {
                ForEach(Setup.Use.allCases, id: \.self) { use in
                    SetupChoice(use: use, picked: uses.contains(use)) {
                        if uses.contains(use) { uses.remove(use) } else { uses.insert(use) }
                    }
                }
            }
        }
    }

    private var setUp: some View {
        screen(title: Setup.heading(jobs: jobs.count),
               text: jobs.count == 1 ? "You can change it later in Settings." : "You can change any of them later in Settings.",
               button: "Continue") { go(.done) } content: {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(jobs, id: \.self) { job in
                    SetupItem(symbol: job.symbol, title: job.title, text: note(job) ?? job.text, problem: note(job) != nil && !isWaiting(job)) {
                        if isDone(job) { SetupDone(label: job == .connect ? "Connected" : "Allowed") }
                        else {
                            Button(job == .connect ? "Connect" : "Allow\u{2026}") { run(job) }.buttonStyle(SetupPill(small: true))
                                .accessibilityLabel(job == .connect ? job.title : "Allow: \(job.title)")
                        }
                    }
                    // macOS's own prompt covers this window, so show which button to click before it appears.
                    if job == .usage, showsKeychainHint { KeychainHint().padding(.leading, 46).padding(.top, -6) }
                }
            }
        }
    }

    private var allSet: some View {
        screen(title: "You\u{2019}re all set",
               text: "Move your mouse to the notch at the top of the screen. Clawd takes it from there.",
               button: "Done", action: close) {
            SetupItem(symbol: "power", title: "Open at login", text: LoginItem.needsApproval ? "Allow it under Login Items in System Settings first." : "Notch Buddy starts when your Mac does.") {
                Toggle("Open at login", isOn: $openAtLogin).labelsHidden().toggleStyle(.switch).tint(Self.green)
                    .onChange(of: openAtLogin) { _, on in openAtLogin = LoginItem.set(on) }
            }
        }
    }

    // MARK: The OKs

    private func isDone(_ job: Setup.Job) -> Bool {
        switch job {
        case .connect: return connected
        case .chat: return chat && chatAllowed
        case .usage:
            if usageOn, case .checked = desktop?.state { return true }
            return false
        }
    }

    /// Before usage is allowed (and nothing else went wrong): a picture of the prompt macOS will show.
    private var showsKeychainHint: Bool {
        guard !isDone(.usage) else { return false }
        if usageOn, case .problem = desktop?.state { return false }
        return true
    }

    /// Waiting for you to answer macOS, rather than something having gone wrong.
    private func isWaiting(_ job: Setup.Job) -> Bool {
        switch job {
        case .connect: false
        case .chat: true
        case .usage: showsKeychainHint
        }
    }

    /// What to say under a job instead of its usual line: what macOS is waiting for, or what went wrong.
    private func note(_ job: Setup.Job) -> String? {
        switch job {
        case .connect: return connected ? nil : connectProblem
        case .chat: return chat && !chatAllowed ? "Switch Notch Buddy on under Accessibility in System Settings." : nil
        case .usage:
            if showsKeychainHint { return job.text + " macOS asks for your Mac password: type it, then click Always Allow." }
            if usageOn, case .problem(let text) = desktop?.state { return text }
            return nil
        }
    }

    private func run(_ job: Setup.Job) {
        switch job {
        case .connect:
            connectProblem = Connection().connect()
            connected = Connection().isConnected
        case .chat:
            chat = true
            ChatWatch.allow()
        case .usage:
            usageOn = true
            Task { await desktop?.check(asking: true) }
        }
    }

    // MARK: Pieces

    /// Four little bars and "Step 2 of 4".
    private var progress: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(Setup.Step.allCases, id: \.self) { each in
                    RoundedRectangle(cornerRadius: 2).fill(each.rawValue <= step.rawValue ? NotchView.clay : Self.track)
                        .frame(width: 22, height: 4)
                }
            }
            .accessibilityHidden(true)
            Text("Step \(step.rawValue + 1) of \(Setup.Step.allCases.count)")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Self.dim)
        }
    }

    private func backButton(to: Setup.Step) -> some View {
        Button { go(to) } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text("Back").font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Self.copy)
            .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 40)
        .padding(.top, 30)   // below the window's title bar, which takes clicks for itself
    }

    /// A screen's big title, a line under it, what's on it, and its one button.
    private func screen<Content: View>(title: String, text: String, button: String, ready: Bool = true,
                                       action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 40, weight: .bold)).tracking(-0.8)
                .foregroundStyle(Self.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
            Text(text)
                .font(.system(size: 16)).lineSpacing(3)
                .foregroundStyle(Self.copy)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            content().padding(.top, 28)
            Button(button, action: action)
                .buttonStyle(SetupPill())
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
                .padding(.top, 32)
        }
    }
}

/// A rounded tile with a symbol, a name and a line about it, and something at the end.
struct SetupItem<Trailing: View>: View {
    let symbol: String
    let title: String
    let text: String
    /// The line says something went wrong.
    var problem = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            SetupTile(symbol: symbol).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(SetupView.ink)
                Text(text).font(.system(size: 12.5)).foregroundStyle(problem ? SetupView.red : SetupView.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

struct SetupTile: View {
    let symbol: String

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SetupView.tile)
            .frame(width: 32, height: 32)
            .overlay(Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(SetupView.tileInk))
    }
}

/// One place you might use Claude: a card you click to pick or unpick.
struct SetupChoice: View {
    let use: Setup.Use
    let picked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                SetupTile(symbol: use.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(use.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(SetupView.ink)
                    Text(use.text).font(.system(size: 12.5)).foregroundStyle(SetupView.dim)
                }
                Spacer(minLength: 8)
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(picked ? NotchView.clay : SetupView.track)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(picked ? NotchView.clay : SetupView.track, lineWidth: picked ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// A small drawing of the prompt macOS shows before Notch Buddy may read the Claude app's login,
/// with the button to click ringed. Plain "Allow" would have macOS ask again every time.
struct KeychainHint: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 17)).foregroundStyle(Color(hex: "#C9A24B"))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text("Password:").font(.system(size: 10)).foregroundStyle(SetupView.dim)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: "#F0EEE6")).frame(width: 96, height: 14)
                        .overlay(alignment: .leading) {
                            Text("\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}").font(.system(size: 10)).foregroundStyle(SetupView.dim).padding(.leading, 5)
                        }
                }
                HStack(spacing: 6) {
                    key("Always Allow", ringed: true)
                    Spacer(minLength: 4)
                    key("Deny")
                    key("Allow")
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: 262)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SetupView.track, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A picture of the macOS prompt, with Always Allow marked.")
    }

    private func key(_ name: String, ringed: Bool = false) -> some View {
        Text(name)
            .font(.system(size: 10, weight: ringed ? .semibold : .regular))
            .foregroundStyle(ringed ? SetupView.ink : SetupView.dim)
            .padding(.horizontal, 7).frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: "#F0EEE6")))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NotchView.clay, lineWidth: ringed ? 2 : 0).padding(-3))
    }
}

/// A green tick and "Connected" or "Allowed".
struct SetupDone: View {
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
            Text(label).font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(SetupView.green)
    }
}

/// The guide's clay-coloured buttons: a big one to move on, small ones for each OK.
struct SetupPill: ButtonStyle {
    var small = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 13 : 15, weight: .semibold))
            .foregroundStyle(SetupView.ink)
            .padding(.horizontal, small ? 16 : 26).padding(.vertical, small ? 7 : 11)
            .background(Capsule().fill(NotchView.clay))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// The window around the guide. Always light, whatever the Mac is set to: it's Clawd's own room.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    /// Opens the guide at its first screen, or brings it forward if it's already open.
    func show(model: NotchModel) {
        if window == nil {
            let page = NSHostingController(rootView: SetupView(model: model, close: { [weak self] in
                // A moment later: closing takes this view apart, and its Done button is still mid-click.
                DispatchQueue.main.async { self?.window?.close() }
            }))
            page.sizingOptions = []
            let window = NSWindow(contentViewController: page)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.title = "Set up Notch Buddy"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(SetupView.size)
            window.center()
            window.delegate = self
            self.window = window
        }
        // At first launch another app is in front, and macOS would leave the guide behind its windows.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// Closed: let go of it, so Clawd's page stops running and next time starts at the first screen.
    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
    }
}
