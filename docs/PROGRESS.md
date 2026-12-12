# Implementation and verification tracker

Updated: 2026-12-12.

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
- Version 0.1.1 (2): reproduced the user's launch crash in native rendering tests. Swift Markdown 0.9.0 intentionally traps when `format()` is called on a table cell. The app now formats detached inline children and lets SwiftUI render the table structure. This also removes inherited quote/list prefixes from nested content. Three regression checks cover inline source, formatted/empty cells, and tables nested in quotes/lists; rendered table captures were visually inspected.
- Version 0.1.1 (2): replaced the original bubble mark with OpenAI's default white cloud-and-eyes Dot artwork, sourced unmodified from the installed ChatGPT app. Default/dark Icon Composer exports were visually reviewed; compiled icon resources and artwork attribution are present in the installed app. The original artwork milestone above is historical and superseded by this user-requested icon.
- Version 0.1.1 (2): all 25 core tests and 27 native tests passed locally at 18:13 CET; Release build and packaging passed. Logs: `/tmp/dotchat-core-011.log`, `/tmp/dotchat-native-011.log`, `/tmp/dotchat-package-011.log`. Native result: `.build/xcode/Logs/Test/Test-dotChat-2026.12.10_18-13-45-+0100.xcresult`.
- Version 0.1.1 (2): installed the archive's verified app at `/Applications/dotChat.app` (Programs/Programme in Finder). ZIP CRC, SHA-256, strict/deep ad-hoc signature, arm64, version/build, bundled icon/attribution, and absence-of-test-bundle checks passed. The installed executable stayed alive for 20 seconds in normal account mode, then only that smoke-test process was stopped. No UI interactions or sends were performed. Result: `/tmp/dotchat-installed-011-launch.json`. This verifies process survival, not a connected main window or interactive acceptance.
- Version 0.1.1 (2): [GitHub Actions run 48601788654](https://github.com/fuckmaz/dotChat/actions/runs/48601788654) passed the core tests, native tests, and unsigned Release build for `03f91780fed2cd2b563efde1df84dbbbe12763f7`. The subsequent evidence update changes documentation only. Log: `/tmp/dotchat-ci-011.log`.
- User acceptance: on 2026-12-10 the user confirmed that live chat with Dot works in the installed app and supplied a connected-window screenshot. The reported toolbar overflow issue is addressed below. This does not establish an official-client visual comparison or the remaining accessibility checks.
- Version 0.1.2 (3): replaced the avatar-based account menu label with a compact native account symbol, hid the redundant disclosure indicator, and gave the account toolbar item high visibility priority. Native full-window renders at 820 px and the 560 px minimum width show the account control directly without the overflow submenu. Opening the live menu remains an interactive check.
- Version 0.1.2 (3): added a persistent activity row above the composer and activity text in the toolbar status. Progress labels (including inline labels with `typing=false`), emoji, legacy typing/tool heartbeats, expiry, revision ordering, reply dismissal/continuations, history recovery, and account/disconnect resets are handled separately from the room's working state. Remote images are not loaded for activity labels. No progress is invented before a server event arrives.
- Version 0.1.2 (3): changed the dark conversation background to nearly black with subtly lighter reply and composer surfaces. Light appearance is retained. Synthetic light/dark screenshots were refreshed and the minimum-width dark activity render was visually reviewed (`artifacts/screenshots/dark-activity-560.png`). No private screenshot or chat content was added to the repository.
- Version 0.1.2 (3): all 33 core tests and 29 native tests passed locally; Release packaging passed. Logs: `/tmp/dotchat-core-012.log`, `/tmp/dotchat-native-012.log`, `/tmp/dotchat-package-012.log`; native result: `.build/xcode/Logs/Test/Test-dotChat-2026.12.10_18-36-03-+0100.xcresult`. A read-only probe connected, retrieved two distinct 20-message pages and both avatars, and received the live subscription event. No activity event arrived during its 15-second sample, so real active-Dot acceptance is still open. Probe log: `/tmp/dotchat-live-012.log`. No test message was sent.
- Version 0.1.2 (3): installed the verified package at `/Applications/dotChat.app`; archive CRC/checksum, strict/deep signature, version/build, and absence-of-test-bundle checks passed. The previous installed bundle is retained under ignored `artifacts/previous-installed-0cbd2fd1bb414c5fb91c8d0af8fde6e7.app`. The user's existing process was left running and needs a quit/reopen to load 0.1.2; no new installed-process or interactive launch is claimed.
- Version 0.1.2 (3): [GitHub Actions run 48606656501](https://github.com/fuckmaz/dotChat/actions/runs/48606656501) passed all 33 core tests, 29 native tests, and the unsigned Release build for `1af9aa55ef6ef415055e3a85395aa283085c75d6`. The subsequent evidence update changes documentation only.
- Version 0.1.3 (4): addressed the user's screenshot showing the account symbol clipped/crowded at the shared toolbar pill's right edge. Removed borderless/fixed intrinsic menu sizing, retained the native toolbar menu style, and gave the Open in ChatGPT and Account labels equal 32×32-point frames. Visually inspected actual native renders at 560 px (dark, with activity) and 820 px (light and dark): the full circular symbol is visible with clear right-side space. The prior 0.1.2 visual review missed this defect; its earlier toolbar acceptance statement is superseded by this correction.
- Version 0.1.3 (4): all 29 native tests passed and Release packaging succeeded. Logs: `/tmp/dotchat-native-013.log`, `/tmp/dotchat-package-013.log`; native result: `.build/xcode/Logs/Test/Test-dotChat-2026.12.12_21-28-46-+0100.xcresult`. No core/service code changed. Repository screenshots were refreshed from synthetic native captures only.
- Version 0.1.3 (4): installed `/Applications/dotChat.app` after verifying archive CRC/SHA-256, version/build, absence of tests, and the installed strict/deep ad-hoc signature. Previous bundle: ignored `artifacts/previous-installed-ca5b12bb91134689a65709c9d4349910.app`. Existing running process was preserved; quit/reopen is required. Native computer-use access was retried and again failed with `Sky Computer Use native pipe startup failed`, so no interactive installed-menu acceptance is claimed.
- Version 0.1.3 (4): [GitHub Actions run 49022785650](https://github.com/fuckmaz/dotChat/actions/runs/49022785650) passed all 33 core tests, 29 native tests, and the unsigned Release build for `51244b18a29b6b76c905e51167782923b5a253ff`. The subsequent evidence update changes documentation only. A cropped native toolbar preview is at `artifacts/screenshots/toolbar-013-dark.png`.
- Version 0.1.4 (5): removed app-name text from the main-window header by hiding the native title when the content attaches to its window. The disconnected identity label now reads `Your Dot`. Native light/dark 820 px and dark 560 px renders were visually reviewed: the Dot identity is centered, the app-name title is absent, and the account icon retains its corrected spacing. Updated synthetic repository screenshots.
- Version 0.1.4 (5): all 29 native tests and the Release package build passed. Logs: `/tmp/dotchat-native-014.log`, `/tmp/dotchat-package-014.log`; native result: `.build/xcode/Logs/Test/Test-dotChat-2026.12.12_21-43-46-+0100.xcresult`. No core/service code changed.
- Version 0.1.4 (5): installed `/Applications/dotChat.app` with verified archive CRC/SHA-256, version/build, absence of tests, and installed strict/deep ad-hoc signature. Previous bundle retained under ignored `artifacts/previous-installed-6cd0068961b249508b2426e21ee5630e.app`. Quit/reopen is required for an existing process to load the update; no new interactive launch is claimed.
- Version 0.1.4 (5): [GitHub Actions run 49024055690](https://github.com/fuckmaz/dotChat/actions/runs/49024055690) passed all 33 core tests, 29 native tests, and the unsigned Release build for `e846bd8078cc2f26a1208fc8d490a06027e5cb80`. The subsequent evidence update changes documentation only.

## Outstanding

- Installed Dock appearance checks for the compiled default/dark app icon.
- After quit/reopen into 0.1.4: interactive header/account-menu and active-Dot progress checks; official-client visual cross-check. The user has confirmed live chat works in 0.1.1. Native title-free header and toolbar-spacing renders were visually reviewed as described above.
- Interactive keyboard shortcuts, real input-method candidate confirmation, VoiceOver, file panels, drag/drop, system paste, Quick Look, increased contrast, and reduced motion acceptance. The component tests above cover only their explicitly listed native paths.

## Verified local development artifact

- Installed app: `/Applications/dotChat.app`, version 0.1.4 (5); quit/reopen the running app to load it.
- Archive: `artifacts/dotChat-0.1.4-macOS-arm64.zip` (3,134,696 bytes).
- SHA-256: `30127dce2c1f8c6fd37f0034ca87f4e9f90d9dc51d8e0c0a384bd22ea03e970d`.
- Build/package log: `/tmp/dotchat-package-014.log`.
- Ad-hoc signature verifies; Developer ID signing and notarization are deferred.

Native computer-use automation was retried on 2026-12-12. Direct app access
returned `Sky Computer Use native pipe startup failed`. This remains a
verification limitation; no agent-driven manual UI, official
client, or Dock acceptance is claimed.

The 0.1.4 development build is installed and ready for user testing. Follow
[the acceptance checklist](TESTING.md). The remaining interactive acceptance
checks above stay open until their evidence is recorded. This is an ad-hoc
development build, not a notarized release.
