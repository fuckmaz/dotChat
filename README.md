<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/icons/dotChat-dark.png">
    <img src="assets/icons/dotChat-default.png" width="160" height="160" alt="dotChat app icon with the white cloud-and-eyes Dot avatar">
  </picture>
</p>

<h1 align="center">dotChat</h1>

<p align="center">
  <strong>Your Dot. A dedicated Mac app.</strong>
  <br>
  A focused native home for your existing ChatGPT Dot, built with SwiftUI and AppKit.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-27%2B-111111" alt="Requires macOS 27 or later">
  <img src="https://img.shields.io/badge/Apple_Silicon-arm64-007AFF" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/status-public_preview-777777" alt="Public preview">
</p>

<p align="center">
  <a href="#highlights">Highlights</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#development">Development</a> ·
  <a href="#privacy-and-local-data">Privacy</a> ·
  <a href="#license-and-attribution">License</a>
</p>

[**Download dotChat for Apple Silicon**](https://github.com/fuckmaz/dotChat/releases/latest) · [Install and connect](#get-started) · [Build from source](#build-from-source)

Read and reply to your Dot, search earlier messages and send code or screenshots
from the Mac apps you already use. dotChat uses your installed Codex CLI to
sign in to ChatGPT. You don’t need an OpenAI API key or a GitHub account.

> **Public preview.** dotChat is an independent project with no OpenAI affiliation.
> It uses an internal ChatGPT service that can change. Check the
> [testing checklist](docs/TESTING.md) for remaining compatibility checks.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/dark.png">
    <img src="assets/screenshots/light.png" width="590" alt="The native dotChat window with a synthetic conversation, profile avatars, and message composer">
  </picture>
</p>

<p align="center">
  <sub>Merlin tries to explain a joke in the native Mac demo. View the
  <a href="assets/screenshots/light.png">light</a> or
  <a href="assets/screenshots/dark.png">dark</a> appearance.</sub>
</p>

## Highlights

- **Your existing Dot** — chat with your primary personal Dot using its saved name
  and avatar, alongside your own account identity.
- **A native conversation view** — selectable Markdown, code blocks, tables,
  automatic history loading near the top, and highlighted Find matches in context.
- **Comfortable reading** — adjustable message and editor text from 13–20 points,
  with automatic scrolling for new and growing replies. Scroll up to pause it.
  Return to the bottom or press Shift–Command–J to follow new replies again.
- **A familiar composer** — multiline messages, image and file attachments, and
  draft recovery. Click a draft attachment for Quick Look. Return sends and
  Shift–Return adds a new line. The keyboard hint disappears after five seconds.
- **Folded replies** — swipe right with two fingers to reply. Click the reply
  count to open a thread or jump back from an answer to the original message.
- **Developer files** — preview source code, JSON, YAML and logs. Wrap or save
  code blocks and browse attachments in the Files gallery.
- **Capture from other apps** — add selected text or a screen region to your
  draft. Optionally crop, highlight or redact screenshots before attaching.
- **Visible activity** — typing, tool activity, and server-provided progress
  labels above the composer while your Dot works.
- **Message reactions** — iMessage-style emoji badges overlapping the bubble's top edge, with live updates and
  reactions retained in your downloaded history.
- **Liquid Glass controls** — a floating composer and search field, native glass
  action buttons, and opaque alternatives for accessibility preferences, following
  [Apple's design guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).
- **Built for macOS** — a 700-point default window that narrows to 400 points, system/light/dark
  appearance, native file previews, and an account menu with your profile avatar.
- **Browser access when needed** — open ChatGPT from the account menu.
- **Connected to ChatGPT** — work and approval links open in the official client.

The first version focuses on one conversation. Voice, animated avatars, native
task approvals, menu-bar mode, and background services are outside its scope.

## Get started

### Install the Mac app

1. On an **Apple Silicon Mac running macOS 27 or later**, download the
   `macOS-arm64.zip` app archive from the [latest release](https://github.com/fuckmaz/dotChat/releases/latest).
2. Quit any running copy, unzip the archive and move **dotChat.app** to Applications.
3. For real conversations, follow [Connect your Dot](#connect-your-dot). You
   can also [try the demo](#try-the-interface-without-an-account) without signing in.

**Signing status** — This preview is ad hoc signed and has no Apple notarization.
macOS may block the downloaded build. You can build from source instead. To
verify the archive checksum, download the matching `.sha256` file into the
same folder and run `shasum -a 256 -c dotChat-0.1.27-macOS-arm64.zip.sha256`
there for version 0.1.27.

### Build from source

Building requires Xcode 27.2 or later and XcodeGen. From a local checkout, run

```sh
brew install xcodegen
./scripts/build.sh
```

The build script generates the Xcode project and creates the Debug app at:

```text
.build/xcode/Build/Products/Debug/dotChat.app
```

### Connect your Dot

You need a ChatGPT account with access to Dot. Install and sign in to the
official Codex CLI, then launch dotChat from Applications. If Codex is already
installed and signed in, just open the app.

```sh
brew install --cask codex
codex login
open /Applications/dotChat.app
```

dotChat checks the standard Homebrew locations for Codex. If your executable is
installed elsewhere, set `DOTCHAT_CODEX_PATH` when launching the app directly
from a shell:

```sh
DOTCHAT_CODEX_PATH=/absolute/path/to/codex \
  .build/xcode/Build/Products/Debug/dotChat.app/Contents/MacOS/dotChat
```

Codex manages the shared ChatGPT login. Disconnecting dotChat does not sign you
out of Codex.

### Try the interface without an account

Launch the synthetic demo to explore the interface without connecting to
ChatGPT:

```sh
open /Applications/dotChat.app --args --demo
```

Quit an already running instance first so the new launch uses demo mode.
The screenshots above use demo content; no private conversation is included.

## Everyday shortcuts

| Shortcut | Action |
| --- | --- |
| Control–Option–D | Show or hide dotChat from any app while dotChat is running. |
| Control–Option–S | Select a screen region and add it to the current draft. Escape cancels. |
| Command–F | Find in downloaded message text and attachment names. |
| Shift–Command–S | Open Saved Messages. |
| / at the start of a draft | Browse reusable prompts. Use arrow keys and Return or Tab to insert. Escape dismisses the suggestions. |
| Command–G / Shift–Command–G | Next / previous matching message. Return also moves to the next match. |
| Escape | Close find and return to your previous reading position. |
| Command–L | Focus the message editor. |
| Shift–Command–J | Jump to the latest message. |
| Command–R | Refresh the conversation, or reconnect when offline. |
| Command–Plus / Command–Minus | Increase / decrease reading size. |
| Option–Command–0 | Restore the default 14-point reading size. |

Text size is also available in **Settings → Appearance**. Use **Settings → Chat**
to choose Return or Command–Return to send and enable quiet reply notifications
while dotChat is running. You can also enable **Launch at Login** and turn
either global shortcut off here.

Select text in another Mac app and choose **Services → Ask Dot** to append it to
the draft. Text waits up to two minutes for the same conversation to unlock and
connect. Screen capture requires an unlocked, connected chat. Enable **Edit
screenshots before attaching** to crop, highlight, or cover sensitive areas with
opaque redactions. dotChat flattens the edited pixels into the PNG. Neither
shortcut sends a message.

**Settings → Chat → Privacy** enables the optional conversation lock. Leaving
dotChat, closing the chat, or putting the display to sleep locks the window.
Use **Conversation → Lock Conversation** to lock it immediately. Unlock with
[macOS authentication](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication),
including Touch ID or your Mac password. Notification previews stay hidden
while this option is enabled. This protects the app window. Local caches,
saved prompts and exported files retain their existing storage protection.

Type **/** in an empty draft to try **/summarize**, **/polish** or **/plan**.
Choosing a prompt inserts editable text without sending it. Create, edit or
delete your own in **Conversation → Reusable Prompts**. Prompts are stored
locally for the current conversation.

Find takes keyboard focus immediately. While Find is open, Return advances to the
next match and sending is disabled. Escape or Command–L returns to the draft.

In **Settings → Storage → Load messages**, choose the past day, week, month,
three months, six months, year or **Forever** (the default). Chat, search and
the Files list use that range. Messages load in pages as you scroll. The last
page may include older messages, which stay hidden. You can widen the range
any time. Saved messages, pending sends, drafts and cached history are kept.

Use **Search Earlier** to check five more history pages at a time, with optional
date and attachment filters. Hover over a message to copy, reply to or bookmark
it. Right-click for the same actions. A small bookmark marks saved messages.

Swipe right with two fingers on a message bubble, or choose **Reply**. A
short reference appears above the composer when you lift your fingers.
Pull back before releasing to cancel. The × clears
the reference and leaves your draft intact. Click a reply count to open the
exchange or click a reply’s parent link to jump back. Dot receives a short
excerpt with the message. Thread links are local to this Mac and its cached
conversation.

Attach up to ten files of 20 MiB each. UTF-8 source code, JSON, YAML and logs
keep their names and bytes and travel as plain text. Click a three-line code
preview to open the file in Quick Look. In Markdown code blocks, toggle wrapping,
copy the original code or choose **Save as File**. Switch between List and
Gallery in **Conversation → Files**.

Search **Saved Messages** and **Files** in the **Conversation** menu and sort
by date or alphabetically. Drag an attachment card from chat or **Files** onto the
desktop or into a writable Finder folder to save a copy.

**Saved Messages** keeps local copies of bookmarked messages, including
attachment references, when you clear downloaded history. Attachment files may
need to be downloaded again. Older bookmarks from previous builds are recovered
when their messages are available locally or downloaded again.

When you return after time away, dotChat checks for missed pages of replies.
If a delivery check fails, the original message stays unconfirmed. Use **Check
and retry** to check its original request ID again before sending another copy.

## Software updates

**Settings → Updates** checks the latest stable GitHub Release at startup and
daily while running. Turn automatic checks off there or use **Check for Updates**
from the app menu. Installation requires your confirmation and restarts dotChat.

Release checks and downloads use public GitHub endpoints without credentials.
If you set up a token on an older private build, use **Forget Token** in that
build before upgrading and revoke the dedicated token in GitHub settings.
Version 0.1.27 and later never read update credentials.

On the signing Mac, `./scripts/package.sh` produces an archive, a SHA-256
checksum and a detached Ed25519 signature. A release must have a stable tag
such as `v0.1.27`, the matching `dotChat-0.1.27-macOS-arm64.zip` and its
`.zip.sig`. Keep the signing seed in the private Application Support directory
outside this repository and back it up securely. Without that seed, packaging
produces a local build only. The app verifies the signature before extraction
and checks the bundle, version, architecture and minimum OS before replacement.
These local builds use ad hoc macOS signing and have no Apple notarization.

## Development

Run these commands from the repository root:

| Command | Purpose |
| --- | --- |
| `./scripts/build.sh` | Generate the Xcode project and build the Debug app. |
| `./scripts/build.sh Release` | Build the Release configuration. |
| `./scripts/test.sh` | Run the core Swift package tests. |
| `./scripts/test-native.sh` | Run native app state and rendering tests. |
| `./scripts/check-release.sh` | Verify a release locally on the signing Mac. |
| `./scripts/package.sh` | Build, ad-hoc sign, and archive a Release app. |
| `./scripts/export-icons.sh` | Export app-icon previews using Xcode's Icon Composer. |

[`project.yml`](project.yml) is the source of truth for the generated Xcode
project. The app uses a local [`DotChatCore`](Packages/DotChatCore) Swift package
and Swift Markdown for message rendering.

Automated tests use synthetic services and require no ChatGPT login.
Build and test releases locally on the signing Mac. The release check runs the
core tests, packages the app, verifies its checksum and runs the native suite
against that exact signed archive. GitHub hosts the finished release assets.

For implementation details and verification evidence, see:

- [Implementation plan](docs/IMPLEMENTATION_PLAN.md)
- [Progress and verification records](docs/PROGRESS.md)
- [Testing and interactive acceptance checklist](docs/TESTING.md)

### Package a local build

```sh
./scripts/package.sh
```

The script writes a versioned archive and SHA-256 checksum under `artifacts/`:

```text
dotChat-<version>-macOS-arm64.zip
dotChat-<version>-macOS-arm64.zip.sha256
```

Extract the archive and move `dotChat.app` to Applications. Generated artifacts
are excluded from Git.

Packages are **ad-hoc signed development builds**. They are not signed with
Developer ID or notarized.

## Connection and compatibility

dotChat follows the internal Dot room protocol visible in the
[OpenAI Codex source](https://github.com/openai/codex/tree/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot).
This is not a public third-party Dot API. Changes to ChatGPT or Codex can require
a compatibility update.

The app connects to your existing Dot; it does not create a separate API
assistant. Access depends on your ChatGPT account and the service's availability.

If a connection fails:

1. Run `codex login status` and sign in again if needed.
2. Confirm that your Dot is available in ChatGPT.
3. Check the connection error shown in dotChat.

Resolve permission or compatibility errors before retrying a message whose
delivery is uncertain.

## Privacy and local data

- **No analytics or hosted dotChat relay.** Account authentication is handled
  through your installed Codex CLI.
- **Local conversation data.** Cache and drafts live under
  `~/Library/Application Support/dotChat/`, partitioned by account, workspace,
  and room. Downloaded images are disposable cache data.
- **Separate credential storage.** Codex manages the shared ChatGPT login.
  dotChat holds ChatGPT access credentials in memory and keeps them out of
  the conversation store. Update checks send no ChatGPT credentials or chat
  content to GitHub. You can disable automatic checks in Settings.
- **Synthetic repository assets.** Screenshots and test fixtures do not contain
  personal conversations or account avatars.

The app runs outside App Sandbox so it can launch the separately installed
Codex CLI. Local computer access for your Dot remains an official ChatGPT
setting.

## Contributing

Focused bug reports and pull requests are welcome. For a bug report, include
your macOS version, dotChat version or commit, Codex version, and steps to
reproduce the issue. Include the relevant test results when proposing a change.

Keep private conversations, credentials, personal avatars, and signed download
URLs out of issues, logs, screenshots, and test fixtures.

## License and attribution

Original dotChat code is [MIT licensed](LICENSE).

The app icon uses OpenAI's default white cloud-and-eyes Dot avatar on a near-black
background in both light and dark appearance. **The OpenAI artwork
is excluded from dotChat's MIT license.** Its attribution and licenses for
dependencies and adapted code are recorded in [Third-party notices](THIRD_PARTY_NOTICES.md).

The editable icon source is
[`dotChatMonochrome.icon`](App/Resources/dotChatMonochrome.icon).

ChatGPT and Codex are OpenAI trademarks. dotChat is an independent project and
is not affiliated with OpenAI.
