# Changelog

All notable changes to umo are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and umo uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.5.2] - 2026-12-22

### Changed

- Dictation leaves out "uh", "um" and other filler sounds. With ElevenLabs Scribe, most stutters, repeated words and false starts go too, live and uploaded, with no added wait. A cut-off word goes when the full word follows ("tempera- temperature"). Gemini is asked to do the same.

## [0.5.1] - 2026-12-17

### Added

- **Settings → General → Dictate in**: the languages you dictate in, as codes such as `en, bn`.
- **ElevenLabs Scribe** as a dictation engine. It hears Bangla and English switching inside one recording, keeps English words in English. It listens live: the recording streams to Scribe while you speak, so the text is ready a second or two after you stop, even for a long dictation. If the live connection fails, the whole recording is sent instead (models `scribe_v3`, then `scribe_v2`).
- If the dictation service fails or takes too long, the same recording goes to your other dictation services that have a key, so what you said isn't lost.
- `umo --live file.wav` streams a recording to Scribe at speaking pace and says how long the text took after the end.
- `umo --dictate file.wav` runs a recording through the same path as a real dictation, fallbacks included.

### Fixed

- Longer dictations timed out. Speech services now get 30 seconds plus a quarter of the recording's length to answer, and umo moves on after one timeout instead of trying another model and waiting again. The message says which service was too slow.
- Groq Whisper lost, translated or garbled speech that switched between languages, because a Bangla hint was sent with every recording. The hint is gone. With more than one language set, umo sends each stretch between pauses on its own and keeps the answer to the languages you set.

### Changed

- Gemini is told which languages to expect and not to translate.
- Dictation shows a small capsule of sound bars at the bottom of the screen instead of a text pill: they move with your voice while umo listens and ripple while it transcribes. No timer, and no pill when the text arrives or when you cancel. Problems still get a pill.
- The menu bar item keeps its width while umo is listening.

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

[0.5.2]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.5.2
[0.5.1]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.5.1
[0.5.0]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.5.0
[0.4.0]: https://github.com/Shad-Iqbal/umo/releases/tag/v0.4.0
