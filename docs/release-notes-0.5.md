# Notch Buddy 0.5

A setup guide for your first launch, and Clawd now works for Chat too.

## New

- **A setup guide.** The first time you open Notch Buddy, a short guide asks where you use Claude (the Terminal or an editor, the Claude app's Code tab, or Chat) and sets up only what that needs. Open it again any time from Settings > General.
- **Chat in the Claude app.** Clawd works while Claude writes a reply in a regular chat, and the row is named after the chat. It's off until you switch it on, in the setup guide or in Settings > General.
- **Clawd notices merges.** When Claude merges a pull request, the merge move plays right away.
- **Reactions take turns.** A push is no longer cut off by Claude finishing a second later, and a commit, push and pull request in one go each get their move.

## Good to know

- Chat doesn't report to Notch Buddy the way Claude Code does. Notch Buddy looks at the Claude app's window for its Stop button, which is only there while Claude writes. It sees the name of the open chat, not what's in it, and nothing is saved. macOS asks you to allow this under Accessibility.
- Chat rows show working and done. There's no Allow or Deny for Chat, and it only follows the chat that's open in the Claude window.
- Chat needs the Claude app to be in English for now.
- This copy isn't signed with a Developer ID, so after an update macOS asks again for Keychain access and for Accessibility. The notch shows an **Allow** button for each: choose "Always Allow" for usage, and switch Notch Buddy on under Accessibility for Chat.
- From 0.2 or later, click **Update** in the notch or in Settings > General. From 0.1 or 0.1.1, download this version by hand once.
