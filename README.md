<p align="center"><img src="docs/openpip.svg" width="96" alt=""></p>
<h1 align="center">openpip</h1>

<p align="center"><strong>Interactive picture-in-picture for macOS</strong></p>

Pin parts of multiple windows above your work. Watch a race, type in Codex, and keep your lap dashboard in view. Each pin can move and resize independently, even across desktops.

[![Animated demo of a YouTube race and Codex pinned over a lap dashboard](docs/demo.gif)](docs/openpip.mp4)

[20-second demo with sound](docs/openpip.mp4) · [Still preview](docs/demo.jpg) · [Build from source](#building) · [Contribute](CONTRIBUTING.md) · [MIT license](LICENSE)

## Quick start

1. On an **Apple silicon Mac** with **macOS 15+** and **Swift 6.2+**, choose **Code → Download ZIP** on GitHub, unzip it and open Terminal in that folder.
2. Run `./build.sh`, then `open ./openpip.app`. Look for the menu bar icon.
3. Allow Screen Recording for the preview. Allow Accessibility if you want to click or type through it.
4. Press **⌘⇧4** or click the menu bar icon. Draw a box around a video player. Repeat with a second window, then switch desktops to see both pins.

openpip runs locally. It saves no video and captures no audio.

**Before accepting a Keep Live restart**, save your work. Choose **Later** to try a pin without restarting apps.

## Multiple pins

Press **⌘⇧4** or click the menu bar icon again to add another pin. You can select different windows or two parts of the same window. Existing pins hide while you draw and return when you finish or press Escape.

- Each pin has its own size, position and interaction switch. Click a pin to direct typing there.
- Use the viewfinder on a pin to replace just that area. Its old picture stays available until the replacement is ready.
- Click **×** to close one pin. Right-click the menu bar icon for a numbered list with **Bring to Front**, **Reselect Area**, **Refresh Preview** and other controls. **Close All Pins** appears when you have multiple pins.
- Each pin uses a separate capture stream. More pins can use more power. If you run out of room, resize or move them.

## Using openpip

Press **⌘⇧4** or click the menu bar icon. Draw a box inside one app window. Escape cancels the selection. The preview fades in at its final size. Your source window and display layout stay in place.

openpip uses the Mac screenshot shortcut while it’s running. Right-click the icon and uncheck **Use ⌘⇧4 for openpip** to give the shortcut back. openpip remembers your choice and leaves your Mac’s keyboard settings alone. If another app owns the shortcut, use the menu bar icon or free the shortcut and try again.

- Each new pin starts **interactive** when Accessibility is allowed and the window supports it. Otherwise it starts view-only. Click the pointer to request access.
- A green pointer means you can click and scroll. Click a text field to type. Opening a pin leaves keyboard focus where it was. Escape or clicking elsewhere releases the keyboard.
- Click the green pointer for **view-only** mode. Drag anywhere to move the pin or double-click to zoom and restore. Click the pointer again to interact. Reconnecting keeps your choice for that pin.
- Right-click the menu bar icon and choose **Drag Sensitivity**. The setting applies to all pins on the next press and is saved across launches.
- **Fast** (0.10 seconds), **Balanced** (0.15 seconds, default) and **Deliberate** (0.25 seconds) let you drag right away to select text or scrub video. To move the pin, hold until the closed hand appears, then drag. Small movements under 6 points are ignored during the wait.
- **Instant** lets you click normally, but dragging moves the pin as soon as you move 4 points. Switch to a timed mode to drag content inside the pin.
- The dotted handle and Option-drag move the preview immediately in any mode. Double-click the handle to zoom and restore.
- As soon as the pin is ready to move, it shrinks to 86% and becomes translucent. Release to restore it. The effect follows Reduce Motion and Reduce Transparency in macOS.
- Drag an edge or corner to resize. Hover for close and reselect buttons.
- Right-click the menu bar icon to change icons, refresh, or enable Open at Login.

openpip only forwards keys while interaction is on, the preview has focus, and the original app reports that the pinned window is its focused window. Some apps ignore background input. Chrome may ignore hover while it is in the background or the real pointer is outside its window. openpip leaves your real pointer in place. Background clicks and window verification use undocumented macOS functions that may change in future releases.

## Switching desktops and full-screen apps

**Keep Live is on by default.** Right-click openpip and click **Keep Live** to turn it off or back on for all supported apps. openpip saves this choice.

- openpip checks running Chromium browsers and Electron apps at startup and checks again when compatible apps open. A change requires a restart only for apps running in the other mode. Quitting openpip alone does not change their mode.
- openpip lists affected apps before closing anything. Save your work first. **Restart Listed Apps** closes and reopens them one at a time. Private tabs and unsaved work may be lost. Browser tab recovery is requested but not guaranteed.
- **Later** saves your choice and leaves the apps running as they are. Choose **Review Pending Restarts** when ready. **Cancel** leaves the switch unchanged.
- Open apps normally. Every pin uses the same automatic refresh fallback, including native Mac apps like WhatsApp. openpip asks for a fresh picture more often while you interact or while the source is on another desktop. If an app stops drawing, macOS may still return the same picture.
- openpip skips apps with multiple running copies, custom browser sessions or unreadable launch options. The review dialog lists skipped apps.

Keep the source window open and unminimized. To test it, play a video, switch desktops and choose **Check for Picture Changes** from that pin’s submenu. A still page can look the same as a frozen one.

Keep Live can use more battery. The menu uses the Chromium launch option `--disable-backgrounding-occluded-windows`. It lists supported browser families and running apps that look like Electron or Chromium apps. Each app decides whether to honor the option. Safari, protected video, minimized windows and apps that pause themselves may still stop updating.

A text field can sit still on another desktop and still receive your first click or keystroke. openpip checks the connection to the selected window. If macOS reports a blank or suspended stream, the window disappears, or the capture stops responding, input pauses. openpip never replays blocked input.

When the source stops supplying frames, openpip requests another picture from the same window. Right-click the menu bar icon, select the pin and choose **Refresh Preview** to try again.

If the connection drops, openpip pauses input and remembers your pointer setting. It retries once after a temporary error. Click **Retry** if needed, or **Reselect** if the window closed. After reconnecting, click a text field to type again. You can switch the pointer off even while reconnecting. Stopping capture yourself ends the preview.

## Switching tabs

In Chrome, open the page with at least one other tab in the same window. Option-click openpip or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. openpip brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

## Building

Use an Apple silicon Mac with macOS 15 or later and Swift 6.2 or newer. Run `./build.sh` from this folder to create and verify `openpip.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is required to interact with the source. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` temporarily registers ⌘⇧4 and sends a shortcut event to the test app. Use `bash test/run --skip-shortcut` if another running copy already uses the shortcut. It checks simultaneous pins, independent closing, resizing, zoom, pointer alignment, interrupted drags, dropped connections, closed windows and recovery.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/spaces/run` starts a separate Chrome profile with the same launch option as the menu, enters a full-screen Space and checks that the source is off the current desktop. It compares the video buffer with the visible preview. It also checks actual clicks and typing after a pause in a background text field, visual feedback, the source window and the display layout. Leave the test in front until it returns. This needs Screen Recording.
- `bash test/spaces/run --fullscreen-source` puts the test browser itself in full screen, then checks its preview from another desktop. Add `--visual-only` to check the moving picture without sending clicks or typing.
- `bash test/input/run` checks pointer movement in active Chrome, then covers a test window to verify scrolling, dragging, clicking, typing and focus release. It uses an isolated profile with a local page.

## Known limits

Command-click and Shift-click currently behave like plain clicks. Right-click menus and separate pop-up windows may be unavailable through a pin. For a custom browser profile, choose **Later** and check your session before restarting. Closing a selection after detaching a tab can leave it in its own window.

## Project notes

The internal identifier `local.moonbook.Pinlight` comes from the original name and keeps existing preferences in place. Some test windows use the old name. The app uses Apple system frameworks and needs no API key.

Read the [contribution guide](CONTRIBUTING.md) or [security reporting instructions](SECURITY.md). Released under the [MIT license](LICENSE).
