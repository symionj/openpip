<p align="center"><img src="docs/openpip.svg" width="96" alt=""></p>
<h1 align="center">openpip</h1>

<p align="center"><strong>Interactive picture-in-picture for macOS</strong></p>

Keep part of a window on top. Pin a video and a chat side by side, then click, scroll or type in either one across Mac desktops.

[![Animated demo of a YouTube race and Codex pinned over a lap dashboard](docs/demo.gif)](docs/openpip.mp4)

[Watch with sound](docs/openpip.mp4) · [User guide](docs/guide.md) · [Contribute](CONTRIBUTING.md) · [MIT license](LICENSE)

## What you can do

- **Pin multiple areas.** Keep a chat beside a video, or pin two parts of the same window.
- **Minimize to bubbles.** Click **−** on a pin and drag its bubble to a corner. Click to restore it. Tap and release **Control + Option (⌃⌥)** to minimize or restore all pins.
- **Watch for changes.** A blue dot appears on a pin or bubble when the picture changes and settles. Click to clear it. Continuous motion is usually ignored.

## Quick start

Requires an **Apple silicon Mac**, **macOS 15+** and **Swift 6.2+**. openpip runs locally. Building from source requires no API key or Apple Developer account.

### With an AI coding tool

Copy the whole prompt below into Codex or another tool that can run commands on your Mac. It covers first installs and updates. You’ll approve Mac permissions yourself.

```text
Install or update openpip on my Mac. Do the setup for me and use plain language.
Leave other apps running. Pause for any permission prompts I need to approve.

1. Check my Mac and get the latest release
- Check for Apple silicon, macOS 15+ and Swift 6.2+. If tools are missing,
  help me install or update the Xcode Command Line Tools, then check again.
- Find the latest stable release at https://github.com/symionj/openpip/releases/latest
  and check whether openpip is already installed or running.
- If that version is already installed and working, skip the rebuild.
  Otherwise use a clean copy of the release tag from https://github.com/symionj/openpip.git
  or download the release source ZIP. Preserve any local edits.

2. Build and install
- Read docs/guide.md and review build.sh. Run ./build.sh from the project folder
  and verify the build succeeded before replacing anything. The standard build
  needs no Apple Developer account or certificate setup.
- Back up any existing app. Warn me before quitting openpip if I have open pins,
  since quitting closes them. Install openpip.app in ~/Applications, or update
  the existing copy in place. Launch only the installed copy and check its version.
  If the update fails, restore the backup.

3. Help me enable access
- Open System Settings → Privacy & Security. Guide me through Screen & System
  Audio Recording (Screen Recording) for previews and Accessibility for clicks,
  scrolling and typing. Show me the installed app in Finder if I need to add it.
- If access still fails after an update, quit openpip and help me remove only
  its stale entries with − and add the installed copy with +. Relaunch and retest.

4. Explain Keep Live and battery use
- Right-click the menu bar icon and check Keep Live. It starts on and helps
  supported apps keep updating behind windows or on other desktops. It can use
  more battery. Turning it off may save power, but some previews may freeze.
  Keep my current choice unless I ask to change it.
- If asked to restart apps, choose Later. Show me Review Pending Restarts.
  Explain that affected apps may need a restart for changes to take effect.
  Never restart them without my approval. Remind me to save work first.

5. Walk me through a real test using harmless sample content
- Click the menu bar icon or press ⌘⇧4 and draw inside one window. Explain how
  to return ⌘⇧4 to Mac screenshots from the menu. Keep the source window open
  and unminimized. Test clicks, scrolling and typing with the green pointer.
- Show me how to drag the dotted handle, resize a corner and add another pin.
  Click − to minimize, drag the bubble to a corner and click to restore.
  Test tapping and releasing Control + Option together to minimize and restore all pins.
- Show me Watch for Changes in a pin’s menu. Change some text in the original
  window and let it settle. Check for the blue dot on the pin or bubble.
  Click to clear it. Continuous motion like video is usually ignored.
- Try moving content on another desktop. If it looks frozen, use the pin’s
  Check for Picture Changes and Refresh Preview commands and review Keep Live.
- Leave openpip running. Tell me the installed version and location, what
  passed, what you could not verify and any remaining steps for me.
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
