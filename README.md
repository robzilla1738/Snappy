# Snappy

Snappy is a macOS menu bar app for turning screenshots, screen recordings and spoken feedback into a folder a person or coding agent can read. Each note is Markdown next to the files it describes.

[Download Snappy for macOS](https://github.com/robzilla1738/Snappy/releases/latest) · [MIT license](LICENSE)

## Get started

Requires macOS 26 or later. Open the DMG, drag Snappy into Applications and launch it. Allow Screen & System Audio Recording when prompted. Microphone access is requested separately when starting a narrated Flow.

If you use 1.0.0, install the latest DMG once to switch to the new update feed. Starting with 1.1.0, use **Check for Updates…** in the menu bar.

- **Control-Shift-S** captures an area. Press Space to select a window, or hold Shift to take several shots.
- **Control-Shift-R** starts or stops a screen recording.
- **Control-Shift-N** opens the note composer. Add feedback to everything or select a thumbnail to comment on just that capture.
- **Start Flow** in the menu bar records your narration while you browse. Capture and mark up screenshots, then finish to review the transcript alongside the images before saving.

Shortcuts and Copy Prompt templates are editable in Settings. The folder template accepts `{index}` and the selected-notes template accepts `{notes}`. Both accept `{readme}`. Snappy appends the target paths if omitted.

## Hand off feedback

The default library is `~/Snappy`. Right-click a folder to create a subfolder. Open a note to add code or file references under a screenshot, or use **Read Text** to extract visible text on this Mac. OCR is not a lookup of the underlying source code.

Copy Prompt points a local agent to the relevant notes. A folder's `index.md` contains its open items and links to child indexes. Edit `note.md`, not the generated index. Set `status: done` in the front matter to close an item. For a chat without access to local files, drag the captures into the chat and paste their feedback.

## Speech and privacy

Flow can download the English Parakeet v2 Core ML model (about 464 MB), or use an existing compatible model folder. The download is verified against pinned checksums. Local transcription and screenshot text recognition run on-device.

Alternatively, choose an OpenAI-compatible audio transcription endpoint. Supply the full HTTPS URL (HTTP is allowed on loopback), model name and optional bearer token. Only audio is uploaded, in chunks of up to five minutes. Tokens are not saved. Choose verbose JSON for timed segments; plain JSON text goes into the overview.

Flow stores an unfinished draft, including audio, in `~/Library/Application Support/Snappy/Flow`. Saving or discarding removes the draft. Saved notes contain text and reviewed screenshots, not microphone audio. Check captions, recognized text, markup and transcripts for sensitive information before sharing.

## Build

Open `Snappy.xcodeproj` in Xcode 27 or later. Swift Package Manager resolves Sparkle. For a development build without the maintainer's signing identity:

```sh
xcodebuild -scheme Snappy -destination 'platform=macOS' -derivedDataPath build CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY=- test
```

The built app is in `build/Build/Products/Debug/`. Run `xcodegen generate` after changing `project.yml` or adding sources. Ad hoc builds may need fresh permission grants after a rebuild.

For official releases, `Scripts/release.sh` builds a universal app, notarizes and staples the app and disk image, and signs the Sparkle update. Publish the versioned DMG, ZIP and checksums before committing the generated `sparkle/appcast.xml` to `updates/appcast.xml` on `main` in this repository. Forks should replace the bundle identifier, signing identity, public key and feed before distribution.

## Credits

Snappy's source is MIT licensed. [Sparkle](https://github.com/sparkle-project/Sparkle) retains its own license. The optional [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) model, [converted to Core ML by FluidInference](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml), is licensed separately under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Model weights are not bundled.
