# Changelog

All notable changes to umo are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and umo uses [Semantic Versioning](https://semver.org/).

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

[0.4.0]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.4.0
