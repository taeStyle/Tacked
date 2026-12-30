# Tacked

**English** | [한국어](README.ko.md)

A macOS menu bar app for screenshots and screen recordings. Pick an area, mark it up, then copy it, save it, or keep it **tacked** to your screen as a floating pin.

<img src="docs/editor.png" width="720" alt="Tacked editor: a highlighted title, a blurred line, a red box with an arrow and note, numbered markers, and the toolbar below the area">

## Features

- **Capture (⌥A):** drag an area, click a window, press Space for the whole screen or D for the last area. The screen keeps moving while you pick, so videos don't freeze.
- **Mark up:** box, arrow, text, mosaic, numbers and highlighter in five colors, with undo. The area is copied to the clipboard as soon as you pick it. After marking it up, save it to a file and copy it (⌘S), just copy it (Enter), pin (P) or pull out the text (T).
- **Pins:** keep a capture floating on top of other windows. Drag it, zoom with scroll or pinch, change its opacity, double-click to close.
- **Text from images:** reads Korean and English on your Mac with Apple's Vision and copies it.
- **Record (⌥W):** record an area to MP4 with system sound and, if you want, the microphone. A magnifier helps you pick the exact edge. Pause and resume from the small control under the area or from the menu bar; the pieces are joined into one file.
- Shortcuts, file format, save folder, delayed capture and what happens after you pick an area are all in Settings.

Nothing leaves your Mac. The app uses the internet only to check for updates.

## Install

You need an Apple Silicon Mac with macOS 15 or later.

1. Download the DMG file from [Releases](https://github.com/taeStyle/Tacked/releases/latest), open it, and drag `Tacked.app` to the Applications folder. From then on the app tells you when a new version is out and can update itself.
2. Open the app. It isn't signed with an Apple certificate, so macOS may block it. If it does, go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Allow **Screen & System Audio Recording** for Tacked when asked, then reopen the app.

**Website:** [itchworks.net/en/tacked](https://itchworks.net/en/tacked)

## Build it yourself

You need the Xcode command line tools.

```bash
./build.sh
```
