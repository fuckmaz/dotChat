# Implementation and verification tracker

Updated: 2026-12-10.

## Completed

- Phase 0: managed Codex authentication, live primary profile/history/avatar and WebSocket checked.
- Phase 0: labeled text, PNG, and PDF tests accepted and retrieved by the connection harness.
- Phase 1: domain contracts, synthetic mock, SwiftData cache, reconciliation, and app target created.
- Phase 1: all 25 core tests passed, including account partitioning, reconciliation, uncertain delivery, transport, authentication IPC, and Retry-After enforcement.
- Phase 1: unsigned Debug build succeeds with Xcode 27.2 / Swift 6.4.2; Markdown pinned to 0.9.0.
- Phase 1: upstream Markdown/cmark license notices are retained and bundled.
- Phase 2: Swift authentication, participant-based identity mapping, profiles, both avatars, paginated room history, live updates, and attachment transfer implemented.
- Phase 2: independent Swift read checks passed for identity, both avatars, 20 current messages, 20 distinct older messages, a 621-byte labeled PDF download, and live connection events.
- Phase 2: one labeled Swift write check uploaded PNG, PDF, TXT, Markdown, and CSV, received a matching acknowledgment, and found the five attachments in independently retrieved history. Live observations included two message events and two working events. This publication was not repeated.
- Phase 3: native SwiftUI/AppKit chat, Markdown, multiline composer, attachments, search, Settings, draft recovery, and account-change handling implemented.
- Phase 3: all 12 hosted native tests passed on 2026-12-10 at 00:09 CET, including cold offline identity validation and older-page acknowledgment reconciliation.
- Phase 3: actual native full-window light/dark renders with synthetic content passed and were visually reviewed. Repository screenshots contain no private conversation or account content.
- Phase 4: original editable Icon Composer source and default/dark/monochrome PNG previews created.
- Phase 4: default and graphite monochrome dark renders visually inspected; native `actool` compilation passed.
- Phase 5: synthetic CI workflow, native test script, and reproducible ad-hoc package/checksum script created.
- Phase 5: pinned Codex license and notice bundled, with actual adaptation attribution in third-party notices.
- Phase 5: Release build and package script passed on 2026-12-10 at 04:57 CET against the final Retry-After transport changes.
- Phase 5: the extracted archive passed ZIP CRC, SHA-256 manifest, strict/deep ad-hoc signature, arm64, bundle version 0.1.0, minimum macOS 27.0, and bundled-icon/license checks. No test bundle was included.
- Phase 5: an independently extracted packaged app stayed alive during a three-second synthetic demo smoke launch, then was stopped. This establishes process launch, not interactive acceptance.
- Phase 5: a clean local clone of implementation commit `53dfb01d4ba18959a7a5e6c4f2e1e3dfa72f57f5` built Release successfully with `./scripts/build.sh Release`; log: `/tmp/dotchat-clean-build.log`.
- Phase 5: private GitHub repository [fuckmaz/dotChat](https://github.com/fuckmaz/dotChat) created and privacy verified before pushing source; GitHub recognizes the MIT license.
- Phase 5: [GitHub Actions run 48469150681](https://github.com/fuckmaz/dotChat/actions/runs/48469150681) passed all 25 core tests, all 12 native state/render tests, and the unsigned Release build on Xcode 27.2 / Swift 6.4.2. The tested revision is `4100199a0c793f7859ab7fbcbd195ccd0dbee5eb`; the final evidence update changes documentation only.
- Phase 3/5 continuation: fixed a reproduced composer defect where an unrelated SwiftUI refresh discarded active input-method composition. The editor now distinguishes binding changes from an unchanged draft and resets when the conversation identity changes, preventing composition from crossing accounts or rooms.
- Phase 3/5 continuation: 12 native composer component tests pass for Return/keypad Return, Shift–Return, send suppression during marked input, composition preservation and commit, explicit draft replacement, conversation isolation, accessibility metadata/focus, multiline growth/scrolling, file/PNG/TIFF paste precedence, and plain-text selection replacement. Tests use synthetic services, direct native component calls, and private pasteboards. They do not establish interactive input-method or VoiceOver acceptance.
- Phase 5 continuation: all 25 core tests and all 24 native state/render/component tests passed locally on 2026-12-10 at 12:21 CET. Full light/dark native renders were visually reviewed. Logs: `/tmp/dotchat-core-current.log`, `/tmp/dotchat-native-current.log`; native result: `.build/xcode/Logs/Test/Test-dotChat-2026.12.10_12-21-29-+0100.xcresult`. No test-host crash occurred in these runs; the earlier intermittent crash remains undiagnosed.
- Phase 5 continuation: Release packaging passed after the composition fix; the extracted archive passed ZIP CRC, SHA-256, strict/deep ad-hoc signature, arm64, and absence-of-test-bundle checks. The new package has not received an interactive launch check.
- Phase 5 continuation: [GitHub Actions run 48534783006](https://github.com/fuckmaz/dotChat/actions/runs/48534783006) passed all 25 core tests, all 24 native tests, and the unsigned Release build on Xcode 27.2 / Swift 6.4.2 for `da77087832576ec1a449dd317803a33239b4bbae`. The subsequent evidence update changes documentation only.

## Outstanding

- Installed Dock appearance checks for the compiled default/dark app icon.
- Interactive main-window acceptance with a real account and visual cross-check in an official ChatGPT client. Swift runtime checks and native render tests do not establish this.
- Interactive keyboard shortcuts, real input-method candidate confirmation, VoiceOver, file panels, drag/drop, system paste, Quick Look, increased contrast, and reduced motion acceptance. The component tests above cover only their explicitly listed native paths.

## Verified local development artifact

- Archive: `artifacts/dotChat-0.1.0-macOS-arm64.zip` (2,732,600 bytes; rebuilt with the composition fix).
- SHA-256: `492b5f978734e9e1367bf06896496200156eaceb36005af7b4bbeaef341ef40e`.
- Build/package log: `/tmp/dotchat-package-current.log`.
- Ad-hoc signature verifies; Developer ID signing and notarization are deferred.

Native computer-use automation was retried on 2026-12-10 at 12:21 CET. App
discovery timed out, and direct app access returned `Sky Computer Use native pipe
startup failed`. This remains a verification limitation; no manual UI, official
client, or Dock acceptance is claimed.

The native implementation and private development-build delivery are complete.
The remaining interactive acceptance checks above stay open until their evidence
is recorded. This is an ad-hoc development build, not a notarized release.
