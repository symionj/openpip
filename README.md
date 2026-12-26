<p align="center"><img src="docs/openpip.svg" width="96" alt=""></p>
<h1 align="center">openpip</h1>

<p align="center"><strong>Interactive picture-in-picture for macOS</strong></p>

Keep part of a window on top. Pin a video and a chat side by side, then click, scroll or type in either one across Mac desktops.

[![Animated demo of a YouTube race and Codex pinned over a lap dashboard](docs/demo.gif)](docs/openpip.mp4)

[Watch with sound](docs/openpip.mp4) · [User guide](docs/guide.md) · [Contribute](CONTRIBUTING.md) · [MIT license](LICENSE)

## What you can do

- **Pin multiple areas.** Keep a chat beside a video, or pin two parts of the same window.
- **Minimize to bubbles.** Click **−** on a pin and drag its bubble to a corner. Click to restore it. Press **⌃⌥M** to minimize or restore all pins.
- **Watch for changes.** An orange dot appears on a pin or bubble when the picture changes and settles. Click to clear it. Continuous motion is usually ignored.

## Quick start

Requires an **Apple silicon Mac**, **macOS 15+** and **Swift 6.2+**. openpip runs locally. Building from source requires no API key or Apple Developer account.

### With an AI coding tool

Paste this into Codex or another tool that can run commands on your Mac.

```text
Set up openpip on my Mac. Use the openpip folder if available.
Otherwise clone https://github.com/symionj/openpip.git
Check for Apple silicon, macOS 15+ and Swift 6.2+.
Review build.sh, then run ./build.sh from the repo root.
If the build succeeds, run open ./openpip.app.
Guide me through permissions and my first pin.
Leave other apps running.
```

### With Terminal

Install the Xcode Command Line Tools with `xcode-select --install` if needed. Quit any running copy of openpip, then run these commands in Terminal.

```sh
git clone https://github.com/symionj/openpip.git
cd openpip
./build.sh && open ./openpip.app
```

## Pin your first window

1. Allow **Screen Recording** for previews and **Accessibility** to interact.
2. Press **⌘⇧4** or click the menu bar icon. Draw a box inside one window. Repeat to add another pin.
3. Hold until the pin shrinks, then drag to move it. Drag a corner to resize.

If **Keep Live** asks to restart apps, choose **Later** to keep working. Save your work before restarting.
