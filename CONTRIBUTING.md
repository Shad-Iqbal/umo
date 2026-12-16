# Contributing to umo

Thanks for helping. umo aims to stay small: one menu bar app, no dependencies, built with the Command Line Tools alone.

## Before you start

- For a bug, open an issue with the bug report form. Include your macOS version, umo version and the steps that cause it.
- For a new feature, open an issue first so we can agree it fits before you write code.

## Build and test

```sh
./build.sh            # builds build/umo.app and runs the self-test
./build.sh install    # also installs to /Applications and opens it
```

- `umo --selftest` checks colour parsing, link detection, titles and shortcut parsing. Add a check there for any new logic.
- `umo --ocr apple|gemini|llama image.png` runs OCR on a file through the same code as the shortcuts.
- `UMO_DATA=/some/folder umo` uses a separate history, so tests don't touch yours.
- `umo --shot out.png [--settings] [--window] [--look light|dark]` saves a picture of the clipboard panel or the settings window.

## Code

- Swift and AppKit only. Don't add packages.
- Keep changes small and focused. Prefer deleting code to adding it.
- Match the style of the file you're editing.
- Never log or print clipboard contents or API keys.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make sure `./build.sh` passes.
3. For a visible change, add a screenshot to the pull request.
4. Add a line under an `Unreleased` heading in [CHANGELOG.md](CHANGELOG.md).

By contributing you agree that your work is released under the [MIT License](LICENSE), and that you'll follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Releases (maintainers)

1. Update `CFBundleShortVersionString` in `Info.plist` and move the `Unreleased` notes in `CHANGELOG.md` under the new version.
2. Run `./build.sh dmg`.
3. Tag `vX.Y.Z` and create a GitHub release with `build/umo-X.Y.Z.dmg` and its `.sha256` file.
