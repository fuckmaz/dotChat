# Test the installed development build

Installed app: `/Applications/dotChat.app`, version **0.1.1 (2)**.
Open it from Finder's Programs/Programme folder. Avoid an older extracted 0.1.0 app.

All 25 core tests and 27 native tests pass. The installed executable survived a
20-second process check. Native UI automation is unavailable, so the following
interactive acceptance checks remain open and must be recorded as they are tested.

## First check: the reported crash

- [ ] Open the installed app and confirm your existing Dot's identity, avatar, and conversation appear.
- [ ] Load earlier messages, especially those containing Markdown tables. Confirm the app stays open and table content is readable.
- [ ] Compare the displayed history with the same conversation in the official ChatGPT client.
- [ ] Confirm the white cloud-and-eyes app icon appears correctly in Finder and the Dock in light/dark appearance.

## Keyboard, input, and attachments

Use the synthetic demo for disposable send tests: quit the real-account app,
then run `open /Applications/dotChat.app --args --demo`. Demo messages stay local.
Quit the demo before opening the app normally again.

- [ ] Return sends; Shift–Return adds a newline; Command–F opens search; Command–L focuses the composer.
- [ ] Confirm a Japanese/Chinese input-method candidate without sending prematurely, then send the committed text.
- [ ] Paste multiline text and images; choose files with the attachment panel; drag files into the composer; remove attachments.
- [ ] In the real conversation, open an existing downloadable attachment with Quick Look.

## Accessibility and appearance

- [ ] With VoiceOver, navigate the toolbar, message content, search, attachments, and composer; verify names and reading order.
- [ ] Verify keyboard focus and readability in light/dark appearance and with Increase Contrast enabled.
- [ ] Verify scrolling with Reduce Motion enabled.

Live send/upload/download behavior was verified in earlier runtime checks.
The component tests do not replace these interactive checks.
