# dotChat implementation plan

## Primary goal

Deliver a small, professional native macOS app for the user's existing ChatGPT Dot,
showing the configured Dot and user identities and supporting synchronized chat and attachments.

## Agreed defaults

- macOS 27+, Apple Silicon, Xcode 27.2+, SwiftUI and selective AppKit integration.
- Existing Codex CLI manages ChatGPT authentication; no API key or separate backend.
- One primary personal Dot room, no permanent sidebar or fake new conversation.
- Native selectable Markdown messages, multiline composer, Return to send and Shift–Return newline.
- Text, image and document attachments; local history search and links to official ChatGPT review.
- Read-only saved profile names and rendered avatars; no avatar animation or editing in v1.
- System/light/dark appearance; native controls and clear content surfaces.
- Default white cloud-and-eyes Dot avatar on blue/default and graphite/dark backgrounds (updated by the user on 2026-12-10).
- Private GitHub repository, MIT original source/artwork, direct unsigned development builds.

## Phase 0 — Prove the connection

How this serves the primary goal: establish the real account and room connection before building the UI.

Verify managed app-server authentication, primary profile, member identities, avatar bytes,
paged history, live updates, labeled text/image/PDF tests, and independently retrieved acknowledgments.
Pin protocol compatibility to Codex source revision
`a54d700dd8b59490c037d65884ffe90d2d7b7574`.
The wire role is not a reliable human/Dot distinction: normalize by member identity.
Do not substitute a public API assistant for the existing Dot.

## Phase 1 — Establish the project

How this serves the primary goal: provide reproducible native app targets and independently testable core logic.

Create domain/service contracts, a synthetic mock, SwiftData persistence, reconciliation tests,
build scripts, MIT license, dependency notices, and a truthful progress tracker.
Verify package tests and an unsigned Xcode build from generated project metadata.

## Phase 2 — Authentication and transport

How this serves the primary goal: make conversations dependable across reconnection and relaunch.

Implement a managed `codex app-server` authentication broker, source-backed Dot room transport,
identity hydration, pagination, UUID-preserving message delivery, attachments and live recovery.
Keep credentials in memory, partition caches by user/workspace/room, cancel stale session work,
and do not sign out the shared Codex installation when disconnecting dotChat.

## Phase 3 — Native conversation experience

How this serves the primary goal: make everyday messaging natural on macOS.

Implement saved identity in toolbar/account controls, grouped transcript, native Markdown,
composer, search, attachments, settings, error recovery, keyboard behavior and accessibility.
Preserve reading position and drafts; show uncertain delivery honestly; link unsupported work cards to ChatGPT.

## Phase 4 — Application icon

How this serves the primary goal: give dotChat a distinct professional identity.

Use the default white cloud-and-eyes Dot avatar in an Icon Composer `.icon`, with
blue/default and graphite/dark backgrounds, 1024px previews and installed Dock
verification. Retain the source asset and distinguish OpenAI artwork from MIT
original project code.

## Phase 5 — Verification and packaging

How this serves the primary goal: deliver a reviewable private project and usable app.

Run automated core/UI checks, real cross-client messaging checks, keyboard/VoiceOver/light-dark review,
clean-checkout build and unsigned packaged-app launch. Add private GitHub CI with Xcode 27.2
and reproducible `.app.zip` packaging. Never put live credentials in CI.

## Deferrals

Voice, native task/approval management, animated avatars, background agents, menu-bar mode,
multiple accounts and automatic updates. Signing/notarization follows the private development release.

## Documentation sources

- [Codex Dot source](https://github.com/openai/codex/tree/a54d700dd8b59490c037d65884ffe90d2d7b7574/codex-rs/tui/src/dot)
- [App server](https://learn.chatgpt.com/docs/app-server)
- [Dot personalization](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot)
- [SwiftData ModelActor](https://developer.apple.com/documentation/swiftdata/modelactor)
- [Swift Markdown](https://github.com/swiftlang/swift-markdown)
- [Apple app icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)
