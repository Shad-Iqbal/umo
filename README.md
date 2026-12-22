<p align="center"><img src="docs/icon.png" width="96" alt=""></p>

<h1 align="center">umo</h1>

<p align="center">A small macOS menu bar app for clipboard history, screen text capture (OCR), dictation, network speed and System Settings shortcuts.<br>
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
- **Dictation** (⌃⇧D). Tap to start and tap again to stop, or hold while you speak and let go. Esc cancels. The text is typed into the app you're in and kept in clipboard history. English, Bangla or both, through Gemini, ElevenLabs Scribe or Groq Whisper with your own API key.
- **Network speed** in the menu bar: upload on top, download below, updated every second. It takes the place of umo's icon; in Settings choose **Network speed**, **Icon** or **Icon and speed**.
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
4. umo opens its Settings the first time. Under **Finish Setup**, allow:
   - **Accessibility**, so umo can paste into the app you were using.
   - **Screen Recording**, so umo can read text from the screen. Reopen umo after turning it on.
   - **Microphone**, for dictation.

   Each row disappears once it is allowed. While something is missing, **Finish Setup…** stays at the top of umo's menu.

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
2. In **Settings…**, pick the service next to **Bangla OCR**. Its line appears under **Services**: paste the key there. Separate several keys with commas; umo tries them in order.
3. Click **Test**. It reads a small generated picture and shows the provider's answer or error.

Settings lists only the services your shortcuts use. With no key yet, the button beside the field says **Get Key…** and opens the provider's key page.

The arrow at the end of a service's line shows its LlamaParse tiers or models. They are tried in the order listed. The default LlamaParse tier is `agentic`, falling back to `cost_effective`.

## Dictation setup

Dictation uses your Gemini keys by default, so if Bangla OCR already works, dictation does too. To use another service, pick it next to the Dictation shortcut in Settings, paste a key into the line that appears, and click **Test**:

- **ElevenLabs Scribe** ([key](https://elevenlabs.io/app/settings/api-keys)): the best for Bangla and for speech that mixes Bangla and English. It keeps English words in English inside a Bangla sentence, and it listens while you speak, so the text is ready a second or two after you stop, however long you talk.
- **Groq Whisper** ([key](https://console.groq.com/keys)): the fastest for English only.

If you dictate in more than one language, list them under **Settings → General → Dictate in** as codes, for example `en, bn`. Gemini is then told you may switch between them, and Scribe hears the switches on its own. Whisper can only hear one language per request, so umo cuts the recording at your pauses and sends each stretch on its own; a language switch in the middle of a sentence still confuses it. Leave the field empty to let the service decide.

Fillers such as "uh" and "um" are left out. Scribe also drops most stutters, repeated words and false starts; Gemini drops some, and Groq Whisper keeps them. Words like "I mean" and corrections such as "Thursday, no wait, Friday" stay as you said them.

If the service you picked fails or is too slow, umo sends the same recording to your other dictation services that have a key. Recordings stop by themselves after 5 minutes. A recording with no sound in it is not sent.

## Privacy

- Clipboard history stays on your Mac in `~/Library/Application Support/umo/`, a folder only your user account can open. It is not encrypted.
- Items that password managers mark as concealed or transient are never saved.
- Up to 500 items are kept, plus every pinned item. **Clear History…** in Settings deletes everything except pins.
- API keys are stored in `~/Library/Application Support/umo/keys.json`, readable only by your user account.
- umo listens only while dictation is on, shown by a red microphone in the menu bar. The recording is sent to the provider you chose and deleted from your Mac once the text is back.
- The network meter reads your Mac's own byte counters. It sends nothing.
- umo has no analytics and makes no network requests except to the OCR and dictation providers you choose.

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

Quit umo, then delete `/Applications/umo.app` and `~/Library/Application Support/umo/`. Remove umo from **Privacy & Security → Accessibility**, **Screen Recording** and **Microphone**, and from **General → Login Items** if you turned on Open at Login.

## Contributing

Bug reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
