<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/icons/dotChat-dark.png">
    <img src="assets/icons/dotChat-default.png" width="112" height="112" alt="dotChat app icon">
  </picture>
</p>

# dotChat

A focused native macOS app for your existing ChatGPT Dot.

dotChat puts the conversation first: your Dot's saved name and avatar, a clear
transcript, and a familiar Mac composer. It uses your installed Codex CLI to sign
in to ChatGPT, so no OpenAI API key or separate backend is needed.

**macOS 27 · Apple Silicon · SwiftUI · MIT**

## Native development build

The native chat interface and Swift service integration are implemented. The
Swift runtime has verified account identity, both avatars, paginated history,
incoming live events, downloads, and a single labeled publication containing
PNG, PDF, text, Markdown, and CSV attachments. Native state and rendering tests
pass (33 core tests and 29 native app tests). Composer checks cover keyboard routing,
marked-text preservation, conversation isolation, and private-pasteboard handling.
Version 0.1.1 fixes a launch crash when conversation history contains Markdown tables;
native rendering tests now exercise formatted and nested tables.
Version 0.1.2 adds a persistent typing/tool-progress indicator above the composer,
a compact account menu, and an almost-black dark conversation background.
Version 0.1.3 corrects clipping at the account icon's right edge with equal-sized
toolbar controls and native menu padding.
Version 0.1.4 removes the app-name text from the window header.
Version 0.1.5 presents the Dot identity as a plain header label without a button-like pill.
The rebuilt Release package passes integrity and signature checks; an earlier
package also passed a process-launch check. Interactive keyboard, accessibility, and official-client checks remain
open in the [verification tracker](docs/PROGRESS.md).

The app stays focused on the conversation:

- One native conversation with your primary personal Dot.
- Saved Dot and user identities, with server-rendered avatar images.
- Selectable Markdown messages, local history search, and a multiline composer.
- Image and file attachments, with work and approval links opening in ChatGPT.
- Live typing, tool activity, and server-provided progress labels above the composer.
- System, light, and dark appearance, with the default cloud-and-eyes Dot app icon.

Voice, animated avatars, native task approvals, menu-bar mode, and background
services are outside this first release.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/dark.png">
  <img src="assets/screenshots/light.png" width="820" alt="Native dotChat window showing a synthetic conversation in light appearance">
</picture>

*The real native window rendered with synthetic demo content. The
[light](assets/screenshots/light.png) and [dark](assets/screenshots/dark.png)
captures include the title bar, toolbar, conversation, and composer; no private
account content is shown.*

## Build and run

Requirements: macOS 27 on Apple Silicon, Xcode 27.2 or later, and XcodeGen.

```sh
brew install xcodegen
./scripts/test.sh
./scripts/build.sh
open .build/xcode/Build/Products/Debug/dotChat.app
```

The installed test build is `/Applications/dotChat.app`, version **0.1.5 (6)**.
See the [acceptance checklist](docs/TESTING.md) for the remaining interactive checks.

The generated Xcode project is included. `project.yml` is its source of truth;
the build script regenerates the project before building.

For a real account, install and sign in to the official Codex CLI:

```sh
brew install --cask codex
codex login
```

You need a ChatGPT account with an available Dot. dotChat checks the standard
Homebrew locations for Codex. Set `DOTCHAT_CODEX_PATH` when launching from a shell
if your executable is installed elsewhere.

For a synthetic conversation without account access:

```sh
open .build/xcode/Build/Products/Debug/dotChat.app --args --demo
```

## Make a private development build

```sh
./scripts/package.sh
```

This builds Release and produces `artifacts/dotChat-0.1.5-macOS-arm64.zip` and a
SHA-256 checksum. Extract the archive and move `dotChat.app` to Applications.
Artifacts are excluded from Git.

The packaged app has an ad-hoc signature for local integrity. It is not signed
with Developer ID or notarized. The initial project is intended for private
development and GitHub distribution, outside the App Store.

Run native state tests with `./scripts/test-native.sh`. Automated tests use
synthetic services and do not require a ChatGPT login.

GitHub Actions is configured for Xcode 27.2 on the `xcode-27` runner, running
synthetic core and native-state tests and an unsigned Release build. CI does not
contain ChatGPT credentials or run live messaging tests. The
[verified CI run](https://github.com/fuckmaz/dotChat/actions/runs/49024055690)
passed all 33 core tests, all 29 native app tests, and the Release build; its
tested revision is recorded in the [verification tracker](docs/PROGRESS.md).

## Authentication and compatibility

Codex manages the ChatGPT login. dotChat launches an authentication helper and
keeps the resulting access credentials in memory. Disconnecting dotChat does not
sign you out of the shared Codex installation.

The Dot connection follows the internal room protocol visible in OpenAI's
[Codex source](https://github.com/openai/codex/tree/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot).
It is not a public third-party Dot API; backend or CLI changes can require a
compatibility update. The initial connection checks used Codex CLI 0.175.0.
The app does not replace your Dot with an independently created API assistant.

If connecting fails, check `codex login status`, confirm your Dot works in
ChatGPT, and consult the connection error shown by the app. A service permission
or compatibility failure should be resolved before retrying uncertain messages.

## Privacy and local data

- No analytics, hosted dotChat service, or third-party account relay.
- Conversation cache and drafts live under
  `~/Library/Application Support/dotChat/`, partitioned by account, workspace,
  and room. Downloaded images are disposable cache data.
- Credentials stay managed by Codex and are not written into the conversation
  store. Logs and diagnostics must exclude tokens, messages, and signed URLs.
- Personal avatars and real conversation fixtures are never repository assets.
- The app runs outside App Sandbox because it launches the separately installed
  Codex CLI. Local computer access for your Dot remains an official ChatGPT
  setting; dotChat does not grant that access.

## App icon and license

The app icon uses OpenAI's default white cloud-and-eyes Dot avatar, with blue
and graphite backgrounds for light and dark appearance. Its Icon Composer source is
[`dotChatIcon.icon`](App/Resources/dotChatIcon.icon); regenerate previews with
`./scripts/export-icons.sh` using Icon Composer bundled in Xcode.

| Default | Dark |
|:--:|:--:|
| <img src="assets/icons/dotChat-default.png" width="112" alt="White cloud-and-eyes Dot on blue"> | <img src="assets/icons/dotChat-dark.png" width="112" alt="White cloud-and-eyes Dot on graphite"> |

Original dotChat code is [MIT licensed](LICENSE). The OpenAI avatar artwork is
excluded from that license and attributed in the [third-party notices](THIRD_PARTY_NOTICES.md),
alongside the dependencies' upstream licenses. dotChat is an independent project
and is not affiliated with OpenAI.
