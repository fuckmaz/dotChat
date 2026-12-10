# Native UI verification

Verified on 2026-12-10 with Xcode 27.2 / Swift 6.4.2, macOS 27.2.1, Apple Silicon.

## Automated app tests

Run:

```sh
./scripts/test-native.sh
```

The app test host uses a synthetic mock, in-memory conversation storage, isolated
preferences for cold-launch tests, and temporary staging for demo attachments.
No live account requests are made by these tests.

All 12 tests passed at 00:09:01 CET on 2026-12-10. The local execution log was
`/tmp/dotchat-ui-tests.log`; the Xcode result bundle remains under the ignored
`.build/xcode/Logs/Test/` directory.

The 12 tests cover:

- Draft retention across reconnect.
- Clearing downloaded history without losing drafts, pending UUIDs, or uploaded file IDs.
- Immediate removal of account identity after authentication loss.
- Ignoring a history response received after disconnect.
- Preventing a queued invalidation from reconnecting a disconnected app.
- A validated account switch whose profile event precedes the connect result.
- Fetching again when an invalidation arrives during an existing refresh.
- Distinguishing explicit rejection from uncertain delivery and editing failed submissions.
- Finding an acknowledged uncertain publication on an older history page before retrying.
- Cold offline restoration only when the current local Codex identity matches the cached account.
- Native light and dark chat rendering, including title bar, toolbar, and composer.

The rendering tests instantiate the actual `ChatView` in an `NSHostingController`
and owned `NSWindow`, then cache its frame view into PNG files at:

- `artifacts/screenshots/light.png`
- `artifacts/screenshots/dark.png`

These are synthetic-content captures of the real native view hierarchy, including
system window chrome. They are not illustrations or external desktop screenshots.
The artifact directory is ignored by Git.

Visually reviewed copies of these exact synthetic renders are included at
`assets/screenshots/light.png` and `assets/screenshots/dark.png` for the README.
These are account-free assets; they are not screenshots of a real conversation.

## Still requiring manual acceptance

Keyboard shortcuts and input-method interaction, VoiceOver navigation, live
file-panel/drag-drop/paste/Quick Look interaction, increased contrast, and reduced
motion require interactive acceptance. Source implementation and passing view-model
or rendering tests do not establish those checks. Real-account interaction in
the app window, an official-client visual cross-check, and installed Dock icon
appearance also remain unverified. Computer-use automation could not start its
native Sky pipe, so it supplied no evidence for these manual checks.
