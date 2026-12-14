# Plan: Spotify in the notch

**Status:** built on the `spotify-notch` branch (steps 1–6), not released yet. Mockup: `prototypes/now-playing.html` (the "Stage" and "Blurred cover" sections).

## What we're building

When Spotify plays on the Mac, Notch Buddy shows it. **This is off until you switch it on in Settings** (decided 2026-12-14), so nobody sees a permission popup they didn't ask for.

- **Closed notch, nothing else going on:** Clawd dances in the left wing. A small cover replaces the usage number in the right wing.
- **Open notch, nothing else going on ("Stage"):** Clawd on the left at about 3× his wing size, doing his music moves. On the right are the cover, title and artist, a time bar you can click to jump, and previous / play-pause / next buttons on the same line. Behind it all is a **blurred, still** copy of the album cover that fades to black under the top strip. The notch is about 520 × 146 pt.
- **Claude is working:** the closed notch's Clawd keeps dancing while the song plays (decided 2026-12-14), and the right side says "Working…". Needing you, usage warnings and the short "done" dance still come first. Otherwise the notch behaves like today. In the open notch, the music is one extra row at the bottom of the list (cover where Clawd would be, buttons where the time would be).
- **Paused:** Clawd goes back to his hobbies, and the usage number returns. The music stays in the open notch for 5 minutes so you can press play again, then goes away. If you quit Spotify, it goes away right away.
- **Clicking the cover or title** brings Spotify to the front.

Not in this version: Apple Music, other players, volume, the queue, and real beat detection. Clawd dances to a steady 120 beats a minute.

## How we read Spotify

We talk to the **Spotify app on the Mac**, not Spotify's online service. There's no sign-in and no user limit, and it works with free Spotify accounts. Spotify's own scripting dictionary (checked on Spotify 1.3.13) gives us:

| We need | Spotify gives |
|---|---|
| Song, artist, album | `name`, `artist`, `album` of `current track` |
| A unique song id (to know when it changes) | `id` |
| Cover | `artwork url` (a link to the image on Spotify's servers) |
| Length and position | `duration` (seconds; older versions used milliseconds, so handle both), `player position` (seconds, **can be set**, so the time bar can jump) |
| Playing or paused | `player state`: playing, paused, stopped |
| Buttons | `playpause`, `next track`, `previous track` |

**Knowing when something changes:** Spotify announces each change system-wide (`com.spotify.client.PlaybackStateChanged`). We listen for that and re-read the details, so we don't need to keep asking. Spotify doesn't document this announcement, and long-time users of it say it fires on every play, pause and song change. Step 1 checks that on this Mac. Between announcements, the time bar counts up on its own from the last known position. We only re-read while the open notch shows the time.

**Important trap:** sending any command to Spotify **launches it** if it isn't running. Every read and every button first checks that Spotify is already running (`com.spotify.client`).

**The cover:** download it once per song from the `artwork url`, keep a few in memory, and fade between them. No cover (ads, some podcasts, a failed download) means a plain black notch with Clawd, like today.

## Permission

Because the feature is opt-in, Notch Buddy never talks to Spotify until you switch it on. **Switching it on** is the moment macOS asks *"Notch Buddy wants to control Spotify."* If Spotify is open, we ask right away. If not, we ask the first time Spotify is open afterwards. We already ask the same kind of question for Terminal, so:

- The explanation text in `scripts/bundle.sh` (`NSAppleEventsUsageDescription`) changes to cover both, for example: "Clicking a session brings its Terminal tab forward, and the notch can show and control Spotify."
- **Signing:** the release build uses Apple's hardened runtime (`scripts/release.sh`). An app in that mode that sends these commands from inside itself to another company's app needs the `com.apple.security.automation.apple-events` entitlement, so we add a small entitlements file to the `codesign` line. The Terminal feature avoids this today by running `osascript`. Step 1 confirms which way works in a signed build before we build on it.
- If you say no, music simply doesn't show, and Settings says how to turn it on in System Settings → Privacy & Security → Automation.

## Steps

Each step ends with something we can see working.

1. **Read Spotify** (`Sources/NotchBuddy/Spotify.swift`, new). Check Spotify is running, listen for its announcement, read the details, send the three buttons and seek, and download the cover. Add the entitlement and the new permission text. *Done when:* a signed build prints the current song, reacts to play/pause/skip, and never launches Spotify by itself.
2. **Teach the notch about music** (`NotchModel.swift`). Add a `music` value (song, state, position, cover) and the rules: show while playing, keep for 5 minutes after pausing, drop when Spotify quits, and Claude's work always comes first. Add the right-wing cover, Clawd's mode, and the open-notch size (Stage body about 112 pt; music row adds one row height). *Done when:* unit tests cover every rule and size.
3. **Give Clawd a "music" mode** (`Resources/clawd.html`). The moves: headbang, dj, equalizer, speakers, robot, moonwalk, disco, twirl (pogo was dropped). Add a `music` mode that rotates through them every 8 seconds, then rebuild the prototype and website engines. *Done when:* a test checks every music move exists in the page, like the setup-guide test does.
4. **Build the views** (`NotchView.swift`). The Stage view, the blurred-cover background with its fade to black, the music row for when sessions are running, and the cover in the closed right wing. Clicking the cover opens Spotify. *Done when:* it matches the mockup on a real notch, closed and open, playing and paused, with and without Claude running.
5. **Settings** (`SettingsView.swift`, `Prefs.swift`). A "Spotify in the notch" switch, **off by default**. Turning it on starts listening to Spotify and triggers the permission popup. A short line appears when macOS permission is missing, with a button that opens the right System Settings page. *Done when:* nothing talks to Spotify while it's off, turning it on asks for permission once, and turning it off removes music everywhere right away. Steps 1–4 are built behind this switch, so they can land before it exists.
6. **Ship it.** Release notes in `docs/release-notes-0.6.md`. The website line is left out for now (decided 2026-12-14).

## Risks

- **Spotify changes its scripting.** It's undocumented and has broken before (missing covers after some updates). Everything falls back to "no music shown" rather than breaking the notch.
- **Playing on another device** (Spotify Connect, like a speaker). Older reports say some details go missing. We show what we get, or nothing.
- **Battery.** We listen rather than ask repeatedly, and only re-read the position while the open notch is showing it.
- **The blurred cover and readability.** Bright covers need to be dimmed more. Clamp the brightness behind the text.

## Questions for you

1. ~~On by default?~~ **Decided: off, you opt in from Settings.**
2. ~~How long does a paused song stay?~~ **Decided: 5 minutes.**
3. Should **Apple Music** come next? It works the same way, so it's a small follow-up.
4. Since it's opt-in, how do people **find out about it**? A line in the release notes and the website, or a one-time hint in the notch the first time Spotify plays?
