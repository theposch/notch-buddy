# Notch Buddy

A little helper that lives in your Mac's notch and keeps an eye on Claude Code for you.

- **See every session at a glance.** Open the notch to see what each Claude Code session is doing, which ones are done, and which ones need you.
- **Answer without switching windows.** Allow or deny a step right from the notch, or click a session to jump to it: the conversation in the Claude app, the tab in Terminal or iTerm2, the pane in WezTerm, kitty or tmux, the project window in Cursor, VS Code, Zed or a JetBrains editor.
- **Show Claude what you mean.** Take a screenshot, draw on it, and hand it to the session you choose.
- **Reply from the notch.** Drop a picture on a session, or right-click it and choose Reply, type your message and press Return. The box stays until you send it or close it. It's sent to that session, picture and all.
- **Know your limits.** Usage left in your 5-hour and weekly limits, for one Claude account or several, and when you'd run out at your current pace.
- **Keep many sessions tidy.** Sessions in the same project fold under its name.
- **Hear about what matters.** Short messages on the closed notch ("Tests failed", "Plan ready", "Back at 7:00 PM"), and you choose which ones.
- **Clawd keeps you company.** Clawd works when Claude works, cheers when tests pass, and naps when your usage runs out.

Works on any Mac with macOS 14 or later. On a MacBook it sits around the camera; on other screens it shows a smaller notch at the top.

## Install

1. Download the latest `Notch-Buddy-<version>.zip` from [Releases](https://github.com/theposch/notch-buddy/releases/latest).
2. Unzip it and move **Notch Buddy** to your Applications folder.
3. Open it. A short setup guide asks where you use Claude and sets up only what that needs. **Connect** adds Notch Buddy to Claude Code's settings file (`~/.claude/settings.json`) so Claude Code tells it what's happening. A backup of your settings is kept, and **Disconnect** in Settings puts them back.

## What it reads, and where it goes

Notch Buddy runs on your Mac only. It has no account, no analytics and no server of its own.

- **Claude Code events** come from Claude Code itself, through a small helper Notch Buddy adds to Claude Code's settings. They stay on your Mac.
- **Screenshots for Claude**: press ⌥⌘4 (or the camera in the open notch, or right-click a session), drag out part of the screen, mark it up, and pick a session. The picture is saved on your Mac, in Notch Buddy's own folder, and Claude Code is told where it is with the next message you send in that session. You can also drop any picture onto a session's row (a file, or the thumbnail macOS shows after a normal screenshot); Notch Buddy keeps a copy for it. Copies are deleted after a week (or a day, or a month: Settings > Shortcuts, where you can also delete them all now). macOS asks to let Notch Buddy record the screen the first time.
- **Replying from the notch**: Claude Code has no way for another app to send it a message, so Notch Buddy types yours where the session lives. In tmux, WezTerm and kitty it uses their own command for sending text to a pane; in Terminal and iTerm2 a script (macOS asks to let Notch Buddy control them); in the Claude app it pastes your pictures and message into the conversation and presses Return, which needs Accessibility, and puts your clipboard back afterwards. Editor terminals (Cursor, VS Code, Zed, JetBrains) can't be typed into, so there's no reply box there.
- **Chat in the Claude app** is off until you switch it on, in the setup guide or in Settings > General. Chat doesn't report to Notch Buddy, so it looks at the Claude app's window for the Stop button, which is only there while Claude writes. macOS asks you to allow this under Accessibility. It only sees the chat that's open: its name for the row, not what's in it. Nothing is saved.
- **Usage** comes from Claude Code's status line while it runs in the Terminal.
- **Usage without the Terminal** is off until you switch it on in Settings > Usage and accounts. It reads a login already on your Mac (Claude Code's, or the Claude desktop app's) and asks Anthropic for your usage, the same way other usage apps do. macOS asks your permission first. The login is kept in memory only and is only ever sent to Anthropic. This isn't an official Anthropic feature, so it may stop working; the status line stays as a backup.
- **Updates**: once a day it checks this project's Releases page for a newer version and tells you. Nothing is downloaded until you click **Update**; then it downloads that version from the Releases page, checks it against the page's fingerprint, installs it and restarts.

## Build it yourself

You need Xcode's command line tools (Swift 6).

```bash
swift test
```

```bash
scripts/run.sh
```

`scripts/run.sh` builds the app, signs it for this Mac and restarts it. `scripts/release.sh <version>` makes a release zip in `dist/`; the comments at the top of the script explain the optional signing, Apple check and upload steps.

Notch Buddy is not made by or affiliated with Anthropic. Claude and Claude Code are Anthropic's.

Released under the MIT License (see LICENSE).
