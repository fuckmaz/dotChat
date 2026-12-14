# Third-party notices

Original dotChat source and artwork are licensed under MIT.

## Default Dot avatar

The app icon embeds OpenAI's default white cloud-and-eyes Dot avatar, at the
user's request for this private development build. The unmodified source is
`App/Resources/dotChatMonochrome.icon/Assets/DefaultDot.png`, extracted from the installed
ChatGPT app version 26.1204.51411 resource `snow-blossie.8e3ecdb39a.png`.
This OpenAI artwork is not covered by dotChat's MIT license. The bundled
`App/Resources/ThirdParty/DefaultDot-NOTICE.txt` records the same attribution.

## Swift Markdown

The native app uses [Swift Markdown](https://github.com/swiftlang/swift-markdown),
version 0.9.0, Copyright (c) 2021 Apple Inc. and the Swift project authors, under
Apache License 2.0 with Runtime Library Exception. The complete upstream license
is retained in `App/Resources/ThirdParty/SwiftMarkdown-LICENSE.txt` and bundled in the app.

## Swift cmark

Swift Markdown depends on [Swift cmark](https://github.com/swiftlang/swift-cmark).
Its copyright and permissive license notices are retained in
`App/Resources/ThirdParty/SwiftCMark-LICENSE.txt` and bundled in the app.

## OpenAI Codex

The Swift Dot transport implementation is adapted from
[OpenAI Codex](https://github.com/openai/codex), Copyright 2025 OpenAI, under
Apache License 2.0, at revision
`a54d700dd8b59490c037d65884ffe90d2d7b7574`. The adaptation translates the Dot room,
message, reaction, live-event, attachment, and app-server authentication behavior to Swift
and adds dotChat's native application interfaces and local persistence. Ephemeral
progress lease, revision, and reply-boundary behavior follows `tui/src/dot/typing.rs`.

The complete pinned upstream license and notice are retained in
`App/Resources/ThirdParty/Codex-LICENSE.txt` and
`App/Resources/ThirdParty/Codex-NOTICE.txt` and bundled in the app. These notices
remain applicable to adapted portions; original dotChat code and artwork retain
the MIT license. ChatGPT and Codex are OpenAI trademarks.
