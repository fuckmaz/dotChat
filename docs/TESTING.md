# Test the installed development build

Installed app: `/Applications/dotChat.app`, version **0.1.27 (28)**.
Quit and reopen it from Finder's Programs/Programme folder to load this update.
The default window width is 700 points; an existing saved frame remains in use.
The near-black cloud-and-eyes icon remains the default in both light and dark appearance.

The preceding 0.1.16 build passed all 43 core tests and 54 native tests. The 0.1.18 icon update passed Release packaging and matched light and dark macOS icon checks. An earlier read-only
live probe decoded reactions on four user messages across two history pages;
no messages or reactions were sent. The earlier 0.1.1 executable survived a
20-second process check. The installed demo was checked for the Find workflow. Other
interactive checks below remain open unless explicitly marked.
The offscreen bitmap renderer does not capture all Liquid Glass compositor
layers. Opaque preview captures and editor bounds checks establish layout and
draft preservation, not live glass appearance or interactive accessibility.

## 0.1.27 public preview

- [x] All 51 core and 115 native tests passed on the signing Mac. The release check verified the signed 0.1.27 archive, rejected a version mismatch and fetched and staged public 0.1.26 without credentials.
- [x] Verified the installed bundle, signature, checksum and near-black icon. The installed demo ran separately for six seconds with a clean log. Reviewed Merlin’s light and dark screenshots at 590 × 810 points and checked the Storage and Updates controls.
- [x] Tested rightward swipes for both natural scrolling preferences, including reversal, momentum, short gestures, cancellation and vertical scrolling. Injected gesture phases over rendered incoming and outgoing bubbles and a Markdown table. Only the bubbles started a reply. The draft stayed intact and nothing was sent.
- [x] Verified the history preference survives restart, calendar month boundaries, search and paging limits, pending messages, bookmarks, draft replies and resuming a limited sync after reloading the cache.
- [ ] Try a physical two-finger swipe in both directions on the trackpad. Check scrolling on long code and tables, Reduce Motion, thread replies and focus in the composer.
- [ ] Check the selected range with a live account after sleep and wake, then switch to Forever and scroll back past the earlier limit.

To test anonymous release discovery, download and signature verification, set
`TEST_RUNNER_DOTCHAT_PUBLIC_RELEASE` to the current stable version without its
`v` prefix when running `./scripts/check-release.sh`. The app uses public
GitHub endpoints. Credential checks in older entries are historical.

## 0.1.26 folded replies, developer files, Mac input and updates

- [x] All 51 core and 105 native tests passed on the signing Mac via `./scripts/check-release.sh`. The native suite staged the signed 0.1.26 archive and rejected a version mismatch. Save As cancels when a lock cycle interrupts the destination picker. Run the native suite with `TEST_RUNNER_DOTCHAT_SIGNED_FIXTURE` pointing to an absolute ZIP path with its adjacent `.sig` and `TEST_RUNNER_DOTCHAT_FIXTURE_VERSION` set to the expected version.
- [x] Checked the combined reply and code preview layouts in `artifacts/screenshots/code-reply-400.png` and `code-reply-700.png`, the thread view, and Chat and Updates settings. Regression tests cover replies after cache reload, both acknowledgement orders, retries, cancel and missing parents.
- [x] Validated staging, upload byte fidelity, the ten-file limit, invalid UTF-8 rejection, delayed provider callbacks, Return during staging, gallery data, and code export guards. Used synthetic providers and services.
- [x] Verified the installed Services entry, lock transitions, pending text while sheets are open and screenshot redaction pixels. No changes to login registration or screen permissions.
- [x] Verified private release API access and Keychain storage. The repository had no published releases at the time of the credential check. Tested archive signing, altered bytes, wrong versions, stale destination and a failed relaunch using a temporary bundle. Verified installed code signature, icon and SHA-256 archive checksum. The installed executable ran in a separate `--demo` process for six seconds without logging errors. The existing session remained open.
- Private update checks were retired in 0.1.27. Check an in-place update from Settings when a newer public release is available.
- [ ] Manually check the region picker, Services in another app, a real account upload, Quick Look by extension, Finder drag, Save dialog, login registration, VoiceOver and keyboard navigation. The hosted suite still logs occasional SwiftUI geometry and AppIntents connection warnings.

## 0.1.24 message hover controls

- [x] All 44 core and 73 native tests passed. Compared the light and dark snapshots in `artifacts/screenshots/hover-light.png` and `hover-dark.png`. Both examples force hover for comparison, including the outgoing message with a heart.
- [x] The new test compares incoming and outgoing row sizes with and without actions at content widths of 360 and 660 points. The hover overlay leaves width and height unchanged.
- [x] Checked the packaged demo in both appearances and after resizing to 400 points. Hosted tests still log SwiftUI scroll geometry warnings. The installed demo logs were clear.

## 0.1.23 daily use

- [x] 44 core and 72 native tests passed. A hosted chat loaded two extra history pages with synthetic scroll-wheel events and preserved the reading position. A separate resize check covered a short chat becoming taller than the viewport.
- [x] Checked highlighting in formatted text and filenames, bookmark presence, sort and search, staged-file preview selection and removal, prompt editing and scope, and keyboard insertion without sending.
- [x] Simulated authentication success, rejection and a stale completion after re-locking. Verified that the lock closes Find, prompts, preview state and the library, keeps the draft and blocks sending.
- [x] Registered Control–Option–D and delivered an app-local hotkey event to the native handler. The handler fired once and stopped responding after unregistration.
- [x] Inspected the installed demo at 700 points in both appearances and after resizing from 700 × 840 to 400 × 660 in dark mode. Captures are under `artifacts/demo-0123/`. Hosted screenshots include `narrow-find.png`, `narrow-prompts.png`, `files-find-dark.png`, `locked-dark.png` and `prompts-light.png` under `artifacts/screenshots/`.
- [ ] Check the physical shortcut from another app, Touch ID and password fallback, background locking, notification redaction, and Quick Look with a real account. Confirm the five-second hint in a regular session. Demo mode retains its own preview label and disables the global shortcut and lock.
- [ ] Recheck SwiftUI scroll geometry warnings on a physical trackpad. Offscreen tests logged multiple updates per frame. Neither installed demo log contained the warning.

## 0.1.22 Orbit demo

- [x] The default synthetic conversation includes one heart from Orbit on Alex’s “The new app” message. The regular light and dark screenshots use the same data as `--demo`.
- [x] All 44 core and 62 native tests passed. The offscreen minimum-size multiline glass fixture logged a SwiftUI multiple-updates-per-frame warning. The dedicated scroll regression passed without that warning.

## 0.1.21 automatic scrolling

- [x] A hosted native test measures the bottom of the transcript above the composer. It checks an edit that adds 18 lines, another reply, draft expansion and contraction, and a window resize.
- [x] A synthetic scroll-wheel event moves the transcript up 60 points. The next message preserves the reading position. Returning to the bottom resumes following. Find, jumping to history, sending while reading, and jumping back during an incoming demo reply are covered.
- [ ] Check a real attachment loading late and a live reply while reading earlier messages. Confirm the Latest button and Shift–Command–J both resume following.

## 0.1.20 icon and layout review

- [x] All 43 core and 61 native tests passed. The native icon test checks the resource count and samples the actual ICNS background. Packaging checks the icon name, file and appearance fills.
- [x] Captured the pinned Dock tile reverting to blue on quit. Checked the refreshed tile with the app running and closed. The default and dark Icon Composer exports match byte for byte.
- [x] Compared reaction row heights with one, two identical and two different emoji on both sides, with and without a group header. Reviewed the 560-point window with adjacent short replies and a failed file.
- [x] Reviewed synthetic screenshots of all four Settings panes, the Saved and Files sheets, quoting, the offline banner, filtered empty results, attachment cards, activity and large text. Open `artifacts/audit-0120/review.html` for the gallery.
- [ ] In a real conversation, verify a reaction on an older message after scrolling and a failed upload with a real attachment.

## Attachment cards

- [x] The synthetic light and dark chat captures show distinct monochrome icons for PDF, image, video and text files. The overlay has no visible title and keeps its accessible filename.
- [ ] Verify a real attachment in chat and Files. Click to preview, use Save As, then drag to Finder.

## Reliability regression checks

- [x] In the installed demo, keep a draft, open Find, immediately type “focus” and press Return. Verify 1 of 2, the entire query in Find, and the original draft unchanged. Repeat after Escape and verify Command–L restores the composer.
- [x] Synthetic service tests cover 20 cached messages plus 25 new messages, interrupted catch-up with an early live event, unread jumps, and a failed status check without a duplicate submission.
- [x] Verify legacy bookmarks after clearing history and reopening with a different downloaded page. Verify draft-only writes and account isolation.
- [x] Local HTTP fixture verifies file bytes, redirect refusal, and oversized transfers with and without a declared length.
- [ ] Repeat catch-up after a real sleep/wake cycle and verify notification routing, Quick Look, and Finder file promises with an existing real attachment.

## Daily-use navigation and reading

- [ ] Command–F opens find with keyboard focus; repeated Command–F refocuses it. Match message text and attachment names, including case/diacritic variations. Surrounding messages remain visible and the active matching bubble is outlined.
- [ ] Return / Command–G move to the next matching message; Shift–Command–G and the up/down controls cycle through matches. Check no-match and whitespace-only searches.
- [ ] Search while reading older history, receive a new reply, then close with Escape. Check selection stays stable during incoming messages and closing restores your previous reading position. The search covers downloaded history only.
- [ ] Scroll to older history without receiving a reply; confirm “Latest” appears. Shift–Command–J and the button return to the bottom. Check “New messages” when a reply arrives while reading earlier messages.
- [ ] Change text size in Settings → Appearance or the View menu, then quit/reopen. Verify message text, Markdown headings/code/tables and editor scale together, with a usable 560 × 480 layout at 20 pt.
- [ ] Change reading size while an actual Japanese/Chinese input-method candidate is active. Verify candidate composition remains intact, and the new font applies after commit.
- [ ] Check the offline/reconnecting footer and disabled send action while drafting. Command–R refreshes or reconnects without automatically sending the draft.

## Drag downloads and account menu

- [ ] Drag a downloadable attachment from chat and from Conversation → Files to the desktop and a writable Finder folder. Verify the filename and exact contents. Repeat with an attachment that has not been previewed.
- [ ] Cancel a drag. Confirm no file is created. Check a drop with a name conflict and confirm the existing file is preserved.
- [ ] Click an attachment to use Quick Look, then check Preview and Save As in its context menu.
- [ ] Hover the account avatar and open its menu. Confirm the avatar has no surrounding pill in either state and the native menu remains accessible by keyboard.

## Daily-use features in 0.1.14

- [ ] Reconnect from sleep or a network switch while loading earlier messages. Verify the draft, download cursor, and reading position are retained.
- [ ] Preview the same attachment twice, save it to an existing file, and transfer multiple attachments. Verify Quick Look feedback, upload progress for each file, and successful file replacement.
- [ ] Receive a reply while away, open it from the optional notification, and confirm the unread marker. Check that reaction events never interrupt find.
- [ ] Save and reopen a message, then locate an attachment with Conversation → Files. Restart to confirm saved messages survive.
- [ ] Combine a date and attachment filter, run Search Earlier, and cancel a second batch. Close find to return to the original reading position.
- [ ] Quote an excerpt into a nonempty draft. In Command–Return mode, verify Return inserts a newline. Check failed-send dismissal and retry.

## Liquid Glass design

- [ ] Check the floating glass composer, circular attachment/send controls, search field, new-message button, connection actions, and Settings buttons in light and dark appearance.
- [ ] Scroll long history beneath the top and bottom bars; check that the native edge effects keep text and controls legible, including with a tall multiline draft and attachments at the minimum window size.
- [ ] Toggle macOS Reduce Transparency, Increase Contrast, and Reduce Motion. Confirm solid alternatives and readable controls, and check keyboard focus rings and pointer feedback.
- [ ] Confirm the centered Dot identity remains a plain label and the profile menu remains fully visible.

## Message reactions

- [ ] Confirm reactions attach to the top-left corner of your outgoing messages and top-right corner of Dot's incoming messages, following Messages' conversation-facing placement. Check both long messages and short replies, including older history. Confirm the height is preserved and badges do not cover message text or sender labels.
- [ ] Confirm added, changed, and removed reactions update while connected, without jumping away from the older messages you are reading.
- [ ] Quit/reopen and confirm reactions are restored with downloaded history. Confirm the pre-update cache still opens normally.
- [ ] Check emoji variants, shared-emoji counts, tooltip attribution, and VoiceOver descriptions in light and dark appearance.

## First check: the reported crash

- [ ] Open the installed app and confirm your existing Dot's identity, avatar, and conversation appear.
- [ ] Load earlier messages, especially those containing Markdown tables. Confirm the app stays open and table content is readable.
- [ ] Compare the displayed history with the same conversation in the official ChatGPT client.
- [ ] Confirm the white cloud-and-eyes app icon on near-black appears correctly in Finder and the Dock in both light and dark appearance.
- [ ] Open the top-right account menu at narrow and normal window widths; verify Open in Browser, Settings, Reconnect, and Disconnect actions.
- [ ] Confirm the account menu shows only your circular profile picture (initials fallback or disconnected account symbol), with no oval toolbar pill around it. Confirm the menu still opens by mouse and keyboard. Native light/dark renders with synthetic initials were reviewed for 0.1.9; the real profile photo and interactive menu remain to be checked.
- [ ] Confirm a window without a saved frame starts at 700 points wide and that resizing is still remembered.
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
