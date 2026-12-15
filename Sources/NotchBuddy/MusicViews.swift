import AppKit
import SwiftUI

/// The open notch while Spotify plays and no session has a row: Clawd big on the left, the song
/// on the right, its buttons on the same line as the time bar. (Mockup: prototypes/now-playing.html.)
struct MusicStage: View {
    let model: NotchModel
    let song: NowPlaying
    let press: (MusicButton) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            HStack(spacing: 22) {
                // Dancing while it plays; back to his hobby while it's paused.
                let mode = model.clawdMode
                ClawdView(mode: mode, color: model.restingColor, follow: mode == "music" ? nil : model.hobby, beat: model.beat)
                    .frame(width: 132, height: 86)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        CoverButton(image: model.musicCover, size: 44, press: press)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(song.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(NotchView.secondary)
                        }
                        .lineLimit(1)
                        .onTapGesture { press(.open) }
                        .help("Open Spotify")
                    }
                    HStack(spacing: 12) {
                        Scrub(song: song, now: time.date, press: press)
                        MusicControls(playing: song.state == .playing, big: true, press: press)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(EdgeInsets(top: 6, leading: 18, bottom: 16, trailing: 22))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Stagger(index: 0))
        }
    }
}

/// The music at the bottom of the open notch while sessions have rows. Built like a session row:
/// the cover where Clawd sits, the buttons where the time sits, a thin bar for how far in it is.
struct MusicRow: View {
    let song: NowPlaying
    let cover: NSImage?
    let now: Date
    let press: (MusicButton) -> Void

    var body: some View {
        HStack(spacing: 8) {
            CoverButton(image: cover, size: 40, press: press)
                .frame(width: 60, height: 39)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                (Text(song.artist + " · ").foregroundStyle(NotchView.secondary)
                 + Text(song.state == .playing ? "\(Self.clock(song.position(at: now))) / \(Self.clock(song.duration))" : "Paused")
                    .foregroundStyle(NotchView.tertiary))
                    .font(.system(size: 12).monospacedDigit())
                ProgressLine(fraction: song.fraction(at: now))
                    .padding(.top, 5)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            MusicControls(playing: song.state == .playing, big: false, press: press)
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .frame(height: NotchModel.rowHeight)
        .overlay(alignment: .top) {
            Rectangle().fill(NotchView.hairline).frame(height: 0.5)
                .padding(.leading, NotchModel.textInset).padding(.trailing, 12)
        }
    }

    /// 3:07
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// The song's cover, behind the Stage: blown up, blurred, dimmed and still. It fades to pure black
/// under the top strip, so the open notch still meets the camera in one piece.
struct MusicBackdrop: View {
    let cover: NSImage
    let barHeight: CGFloat

    var body: some View {
        GeometryReader { box in
            Image(nsImage: cover)
                .resizable()
                .scaledToFill()
                .frame(width: box.size.width * 1.3, height: box.size.width * 1.3)
                .position(x: box.size.width / 2, y: box.size.height * 0.55)
                .blur(radius: 26)
                .saturation(1.5)
                // Dimmed, so white words stay easy to read on any cover.
                .overlay(Color.black.opacity(0.45))
        }
        .clipped()
        .mask {
            VStack(spacing: 0) {
                Color.clear.frame(height: max(0, barHeight - 2))
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 48)
                Color.black
            }
        }
        .allowsHitTesting(false)
    }
}

/// A cover you can click to bring Spotify forward. A plain tile with a note until it has downloaded.
struct CoverButton: View {
    let image: NSImage?
    let size: CGFloat
    let press: (MusicButton) -> Void

    var body: some View {
        Button { press(.open) } label: {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        NotchView.fill
                        Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(NotchView.secondary)
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size > 30 ? 7 : 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size > 30 ? 7 : 5, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help("Open Spotify")
    }
}

/// Previous, play or pause, next.
struct MusicControls: View {
    let playing: Bool
    let big: Bool
    let press: (MusicButton) -> Void

    var body: some View {
        HStack(spacing: big ? 4 : 2) {
            MusicKey(symbol: "backward.fill", size: big ? 15 : 12, box: big ? 36 : 30, side: true, help: "Previous") { press(.previous) }
            MusicKey(symbol: playing ? "pause.fill" : "play.fill", size: big ? 22 : 17, box: big ? 36 : 30, side: false,
                     help: playing ? "Pause" : "Play") { press(.playPause) }
            MusicKey(symbol: "forward.fill", size: big ? 15 : 12, box: big ? 36 : 30, side: true, help: "Next") { press(.next) }
        }
        .fixedSize()
    }
}

struct MusicKey: View {
    let symbol: String
    let size: CGFloat
    let box: CGFloat
    /// Skip buttons are quieter than play/pause, until the mouse is over them.
    let side: Bool
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(side && !hover ? NotchView.secondary : .white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: box, height: box)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(NotchView.faintFill.opacity(hover ? 1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// How far into the song, with the time either side. Click anywhere on the bar to jump there.
struct Scrub: View {
    let song: NowPlaying
    let now: Date
    let press: (MusicButton) -> Void

    var body: some View {
        let at = song.position(at: now)
        HStack(spacing: 8) {
            Text(MusicRow.clock(at)).frame(minWidth: 30, alignment: .leading)
            GeometryReader { box in
                ProgressLine(fraction: song.fraction(at: now), height: 4, fill: NotchView.secondary)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { spot in
                        guard song.duration > 0, box.size.width > 0 else { return }
                        press(.seek(song.duration * min(1, max(0, spot.x / box.size.width))))
                    }
            }
            .frame(height: 16)
            .help("Click to jump")
            Text("-" + MusicRow.clock(song.duration - at)).frame(minWidth: 30, alignment: .trailing)
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(NotchView.tertiary)
    }
}

/// A thin bar: how much of the song has played.
struct ProgressLine: View {
    let fraction: Double
    var height: CGFloat = 2
    var fill: Color = NotchView.secondary

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(fill).frame(width: box.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: height)
    }
}

extension NowPlaying {
    /// How much of the song has played, 0 to 1.
    func fraction(at now: Date) -> Double {
        duration > 0 ? position(at: now) / duration : 0
    }
}
