# Test the installed development build

Installed app: `/Applications/dotChat.app`, version **0.1.5 (6)**.
Quit the running app, then open it from Finder's Programs/Programme folder to
load this update. The previous running process was left untouched during installation.

All 33 core tests and 29 native tests pass. The earlier 0.1.1 executable survived a
20-second process check. Native UI automation is unavailable, so the following
interactive acceptance checks remain open and must be recorded as they are tested.

## First check: the reported crash

- [ ] Open the installed app and confirm your existing Dot's identity, avatar, and conversation appear.
- [ ] Load earlier messages, especially those containing Markdown tables. Confirm the app stays open and table content is readable.
- [ ] Compare the displayed history with the same conversation in the official ChatGPT client.
- [ ] Confirm the white cloud-and-eyes app icon appears correctly in Finder and the Dock in light/dark appearance.
- [ ] Open the top-right account menu at narrow and normal window widths; verify its direct menu, Settings, Reconnect, and Disconnect actions.
- [ ] Confirm the entire account-circle symbol is visible and has space on both sides inside the toolbar pill. Native 560 px dark and 820 px light/dark renders were reviewed for 0.1.3.
- [ ] Confirm the header shows the Dot identity and toolbar controls without the app-name window title.
- [ ] Confirm the noninteractive Dot identity has no enclosing border/pill or button-like hover treatment.
- [ ] While Dot is replying or using tools, confirm its activity indicator appears above the composer and clears after completion. Repeat while reading older messages. Server-provided progress text appears when available.
- [ ] Confirm the almost-black dark background and subtly lighter message/composer surfaces are comfortable to read.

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
