<p align="center"><img src="docs/icon.png" width="96" alt=""></p>

<h1 align="center">umo</h1>

<p align="center">A small macOS menu bar app for clipboard history, screen text capture (OCR) and System Settings shortcuts.<br>
Under 1 MB to download, about 17 MB of memory, no dependencies.</p>

<p align="center"><a href="https://github.com/Shad-Iqbal/umo/releases/latest"><b>Download the latest release</b></a></p>

![Clipboard history with a colour selected](docs/clipboard-colour.png)

## Features

- **Clipboard history** (⌃⇧W). Text, code, links, colours, images and files, with search and type filters. Rich content from apps like Figma pastes back intact.
  - Pin what you reuse. Pins never expire.
  - Colours show a swatch. Click HEX, RGB or HSL to paste that format.
  - Paste as plain text with ⇧↵. Paste any of the first nine items with ⌘1–⌘9.
- **Copy text from the screen** (⌃⇧E). Select a region and its text goes to the clipboard. English is read on your Mac with Apple Vision.
- **Copy Bangla text from the screen** (⌃⇧R). Uses LlamaParse or Gemini with your own API key, because Apple Vision can't read Bangla.
- **System Settings shortcuts.** ⌃⇧U opens Storage and ⌃⇧Y opens Privacy & Security.
- Every shortcut can be changed in Settings.

| | |
| --- | --- |
| ![Clipboard history in light mode](docs/clipboard-image.png) | ![Settings window](docs/settings.png) |

## Install

1. Download `umo-<version>.dmg` from [Releases](https://github.com/Shad-Iqbal/umo/releases/latest).
2. Open it and drag **umo** onto **Applications**.
3. Open umo. umo isn't notarized by Apple yet, so macOS will refuse to open it the first time:
   - Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about umo.
   - Or run `xattr -dr com.apple.quarantine /Applications/umo.app` in Terminal.
4. In umo's menu, choose **Settings…** and allow:
   - **Accessibility**, so umo can paste into the app you were using.
   - **Screen Recording**, so umo can read text from the screen. Reopen umo after turning it on.

Requires macOS 13 Ventura or later, on Apple silicon or Intel.

You can check the download against the `.sha256` file in the release:

```sh
shasum -a 256 -c umo-<version>.dmg.sha256
```

## Clipboard keys

| Keys | Action |
| --- | --- |
| Type | Search, including the source app's name |
| ↑ ↓ | Move |
| ↵ | Paste |
| ⇧↵ | Paste as plain text |
| ⌘1 – ⌘9 | Paste that item |
| ⌘P | Pin or unpin |
| ⌘⌫ | Delete |
| Tab, ⇧Tab | Change the type filter |
| Esc | Clear the search, then close |

## Bangla OCR setup

Bangla OCR sends the selected region of your screen to the provider you choose. English OCR stays on your Mac unless you pick a cloud engine for it.

1. Get an API key from [LlamaCloud](https://cloud.llamaindex.ai) (LlamaParse) or [Google AI Studio](https://aistudio.google.com/apikey) (Gemini).
2. Paste it into **Settings…**. Separate several keys with commas; umo tries them in order.
3. Click **Test**. It reads a small generated picture and shows the provider's answer or error.

LlamaParse tiers and Gemini models are tried in the order listed. The default LlamaParse tier is `agentic`, falling back to `cost_effective`.

## Privacy

- Clipboard history stays on your Mac in `~/Library/Application Support/umo/`, a folder only your user account can open. It is not encrypted.
- Items that password managers mark as concealed or transient are never saved.
- Up to 500 items are kept, plus every pinned item. **Clear History…** in the menu deletes everything except pins.
- API keys are stored in `~/Library/Application Support/umo/keys.json`, readable only by your user account.
- umo has no analytics and makes no network requests except to the OCR provider you choose.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Xcode itself isn't needed.

```sh
git clone https://github.com/Shad-Iqbal/umo.git
cd umo
./build.sh            # build/umo.app, universal, runs the self-test
./build.sh install    # also copies to /Applications and opens it
./build.sh dmg        # also makes build/umo-<version>.dmg and its checksum
```

Without a signing identity the app is signed ad hoc, and macOS asks for the permissions again after every build. To keep them, create a code signing certificate in Keychain Access (**Certificate Assistant → Create a Certificate…**, type **Code Signing**) and name it `umo Local Signing`, or set `UMO_SIGN` to the name of yours.

## Uninstall

Quit umo, then delete `/Applications/umo.app` and `~/Library/Application Support/umo/`. Remove umo from **Privacy & Security → Accessibility** and **Screen Recording**, and from **General → Login Items** if you turned on Open at Login.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
