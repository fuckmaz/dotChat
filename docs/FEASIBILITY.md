# Connection feasibility evidence

Updated on 2026-12-10 using macOS 27.2.1, Xcode 27.2 / Swift 6.4.2, and the
installed Codex CLI 0.175.0. The initial harness checks below are supplemented by
independent checks through the implemented Swift service. Neither replaces
interactive acceptance of the main app window with a real account.

The harness used a managed `codex app-server --stdio` process. Credentials stayed
in memory. This document contains no account names, user or room identifiers,
message contents, avatar URLs, or signed download URLs.

## Initial connection-harness results — 2026-12-09

| Check | Evidence |
|---|---|
| App-server initialization | Succeeded; returned platform and client metadata. |
| ChatGPT authentication | `getAuthStatus` returned ChatGPT auth and a usable token. |
| Primary Dot | Profile supplied a name, rendered avatar URL, manifest, and room reference. |
| Room ownership | Room Dot ID matched the profile; two member identities were available. |
| History | A 20-message page returned with older/newer cursors. |
| Rendered avatar | Retrieved a valid 77,312-byte PNG. |
| Live connection | Discovered a WebSocket URL and connected; both subscriptions acknowledged. |
| Labeled text send | Request UUID acknowledged at 19:56:46 UTC; retrieved independently from history. |
| Labeled PDF | A 621-byte test PDF uploaded; MIME type and name matched; attachment message retrieved at 19:57:04 UTC. |
| Labeled PNG | A valid 123,844-byte test PNG uploaded; MIME type and name matched; attachment message retrieved at 19:58:59 UTC. |
| Incoming reply | A subsequent message from the Dot member was found using sender identity. |

Observed live event types included message additions and updates, room-read
events, read receipts, and responding heartbeats.

## Implemented Swift service — 2026-12-10

The `DotChatProbe` executable uses the app's `LiveDotService`, `CodexAuthBroker`,
and `AvatarLoader`. Independent runtime checks passed for:

| Check | Evidence |
|---|---|
| Managed authentication and identities | Account identity, user name, and saved Dot name available. |
| Both saved avatars | Dot and user avatar bytes fetched successfully. |
| Current and older history | 20 current and 20 older messages retrieved; the two pages had distinct message IDs. |
| Attachment download | A labeled test PDF downloaded successfully with 621 bytes. |
| Live transport | Connection and incoming event handling exercised through the Swift service. |
| One labeled native publication | PNG, PDF, TXT, Markdown, and CSV uploaded and sent together; acknowledgment and independently fetched history confirmed all five attachments. |
| Events during the publication check | Two message events and two working events observed. |

The native publication was sent exactly once. Its text, request identifier,
file identifiers, names, account details, and signed URLs are intentionally not
retained here. Do not rerun live write tests merely to refresh documentation.

## Implementation implications

- Wire `role` alone is not a reliable human-versus-Dot distinction. The observed
  Dot reply used `role: "user"`. Match the sender's account-user ID to room
  membership and Dot identity.
- A minimal 179-byte PNG test image was rejected with HTTP 400. A normal, valid
  generated PNG subsequently passed. Validate supported image bytes before upload.
- Preserve a publication UUID across uncertain retries; independently reconcile
  history before publishing another message.
- Avatar downloads use their own unauthenticated request session. Do not send
  ChatGPT bearer credentials to the asset host.
- History, uploads, and live transport belong to ChatGPT's internal room service,
  not the public Responses API.

## Compatibility reference

Research was pinned to OpenAI Codex revision
`a54d700dd8b59490c037d65884ffe90d2d7b7574`:

- [Room discovery](https://github.com/openai/codex/blob/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot/transport/catalog.rs)
- [Messaging transport](https://github.com/openai/codex/blob/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot/transport.rs)
- [Live events](https://github.com/openai/codex/blob/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot/live.rs)
- [Attachments](https://github.com/openai/codex/blob/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot/upload.rs)

## Still required

Interact with the real account through the app window and cross-check results
visually in an official ChatGPT client. Keyboard, VoiceOver, increased contrast,
reduced motion, a clean checkout, packaged launch, and installed Dock appearance
remain separate acceptance checks recorded in [PROGRESS.md](PROGRESS.md).

The 12 native state/render tests and their limits are recorded in
[UI_VERIFICATION.md](UI_VERIFICATION.md). Computer-use automation was unavailable
because its native Sky pipe could not start; no interactive acceptance is inferred
from the service probe or view rendering.
