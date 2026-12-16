# Changelog

All notable changes to umo are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and umo uses [Semantic Versioning](https://semver.org/).

## [0.5.0] - 2026-12-16

### Added

- Dictation (⌃⇧D): tap to start and stop, or hold and let go. The text is pasted into the current app. Gemini by default, or Groq Whisper.
- Network speed in umo's menu bar item, shown instead of the clipboard icon by default. Settings → General picks network speed, icon, or both.
- Microphone permission, used only for dictation.
- Esc cancels a dictation. The pill shows how long umo has been listening.
- The first launch opens Settings. An empty clipboard lists what umo does and the keys for it.
- `umo --transcribe gemini|groq file.wav`, `umo --net` and `umo --menu` for testing from the command line.

### Changed

- Settings shows only what applies: permissions still missing (as **Finish Setup**), the services your shortcuts use, and a service's models behind an arrow. The window is about a third shorter.
- With no API key, a service's button is **Get Key…** and opens the provider's key page.
- The menu holds actions only. **Open at Login** and **Clear History…** moved to Settings. **Finish Setup…** appears in the menu while a permission is missing.
- Error pills can be clicked: they open Settings, or the permission that is missing.
- When a shortcut is already taken, the recorder says which action has it.
- The type filter icons have tooltips, and the search field names the active filter.

### Fixed

- After you looked at a picture in the clipboard, umo kept tens of megabytes until it quit. That memory is now released when the panel closes.

## [0.4.0] - 2026-12-16

First public release.

### Added

- Shortcuts that open System Settings: ⌃⇧U for Storage, ⌃⇧Y for Privacy & Security.
- Universal build for Apple silicon and Intel Macs.
- `./build.sh dmg` makes a disk image and its SHA-256 checksum.

## [0.3.0] - 2026-12-09

### Added

- LlamaParse as an OCR engine, now the default for Bangla.

### Removed

- The Mistral OCR engine.

## [0.2.0] - 2026-12-09

### Added

- Settings window: shortcut recorder, OCR engine per action, API keys and models with a Test button, and permission status.

### Fixed

- Screen OCR did nothing when Screen Recording wasn't allowed. umo now opens the right System Settings page and says what to do.

## [0.1.0] - 2026-12-09

### Added

- Clipboard history with search, type filters, pins, previews and plain-text paste.
- Screen OCR: English with Apple Vision, Bangla with Gemini.

[0.5.0]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.5.0
[0.4.0]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.4.0
