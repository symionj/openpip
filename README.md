<p align="center"><img src="docs/openpip.svg" width="96" alt=""></p>
<h1 align="center">openpip</h1>

<p align="center"><strong>Interactive picture-in-picture for macOS</strong></p>

Keep part of a window on top. Pin a video and a chat side by side, then click, scroll or type in either one across Mac desktops.

[![Animated demo of a YouTube race and Codex pinned over a lap dashboard](docs/demo.gif)](docs/openpip.mp4)

[Watch with sound](docs/openpip.mp4) · [User guide](docs/guide.md) · [Contribute](CONTRIBUTING.md) · [MIT license](LICENSE)

## Quick start

Requires an **Apple silicon Mac**, **macOS 15+** and **Swift 6.2+**. openpip runs locally without an API key.

### With an AI coding tool

Paste this into Codex or another tool that can run commands on your Mac.

```text
Set up openpip on my Mac. Use the openpip folder if available.
Otherwise clone https://github.com/symionj/Pinlight.git.
Check for Apple silicon, macOS 15+ and Swift 6.2+.
Review build.sh, then run ./build.sh from the repo root.
If the build succeeds, run open ./openpip.app.
Guide me through permissions and my first pin.
Leave other apps running.
```

### With Terminal

Choose **Code → Download ZIP** on GitHub. Unzip it and run this command in Terminal from the project folder.

```sh
./build.sh && open ./openpip.app
```

## Pin your first window

1. Allow **Screen Recording** for previews and **Accessibility** to interact.
2. Press **⌘⇧4** or click the menu bar icon. Draw a box inside one window. Repeat to add another pin.
3. Hold until the pin shrinks, then drag to move it. Drag a corner to resize.

If **Keep Live** asks to restart apps, choose **Later** to keep working. Save your work before restarting.
