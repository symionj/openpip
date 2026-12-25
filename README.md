# Pinlight

Pinlight is a Mac menu bar app that keeps part of a window live above your other apps. It runs locally, saves no video, and captures no audio.

## Using Pinlight

Press **⌘⇧4** or click the menu bar icon. Draw a box inside one app window. Escape cancels the selection. The preview fades in at its final size. Your source window and display layout stay in place.

Pinlight uses the Mac screenshot shortcut while it’s running. Right-click the icon and uncheck **Use ⌘⇧4 for Pinlight** to give the shortcut back. Pinlight remembers your choice and leaves your Mac’s keyboard settings alone. If another app owns the shortcut, use the menu bar icon or free the shortcut and try again.

- Each new preview starts **live and view-only**. Drag anywhere to move it, or double-click to zoom and restore.
- Hover over the preview and click the **pointer** at the top to interact. When it turns green, you can click, drag, scroll, and click a text field to type. The blue outline stays on while interaction is selected. A thicker outline means you can type. Escape or clicking elsewhere releases the keyboard and keeps interaction on.
- Click the pointer again to stop sending input. The picture keeps updating either way.
- While interacting, drag the dotted handle or Option-drag anywhere to move the preview. Double-click the handle to zoom and restore.
- Drag an edge or corner to resize. Hover for close and reselect buttons.
- Draw a new box to replace your pin. If you cancel, miss the window, or the new picture fails to load, your previous pin comes back.
- Right-click the menu bar icon to change icons, refresh, or enable Open at Login.

Pinlight only forwards keys while interaction is on, the preview has focus, and the original app reports that the pinned window is its focused window. Some apps ignore background input. Chrome may ignore hover while it is in the background or the real pointer is outside its window. Pinlight leaves your real pointer in place. Background clicks and window verification use undocumented macOS functions that may change in future releases.

## Switching desktops and full-screen apps

Most Mac apps work with a normal selection. Some browsers and desktop apps stop drawing a window when you switch desktops. For those apps, set up background drawing before you pin.

1. Save your work. Right-click Pinlight and choose **Keep Apps Live Across Desktops**.
2. Choose Chrome or another listed app. Pinlight asks before opening or restarting it. A restart closes all windows for that app. For browsers, Pinlight requests tab restore, but private tabs and unsaved forms can be lost.
3. Once the app opens, pin your area as usual. Leave the source window open and unminimized. It can stay in full screen.

This works for the current launch. Repeat after quitting the source app. It can use more battery. To return to the usual behavior, quit that app and open it normally. Pinlight leaves your display layout alone.

The menu uses the Chromium launch option `--disable-backgrounding-occluded-windows`. It lists supported browser families and running apps that look like Electron or Chromium apps. Each app decides whether to honor the option. Safari, protected video, minimized windows and apps that pause themselves may still stop updating.

On another desktop, Pinlight waits for the selected area to change before sending input. If the picture stops changing for three seconds, input pauses again. This can happen with a still page too. **No change** appears during interaction or when you hover. **Keep live…** offers setup for compatible apps, and **Show source** takes you back to the window. Pinlight checks the selected area locally and saves no images.

When the source stops supplying frames, Pinlight shows **Waiting** and requests another picture from the same window. Right-click the menu bar icon and choose **Refresh Preview** to try again.

If the connection drops, Pinlight pauses input and remembers your pointer setting. It retries once after a temporary error. Click **Retry** if needed, or **Reselect** if the window closed. After reconnecting, click a text field to type again. You can switch the pointer off even while reconnecting. Stopping capture yourself ends the preview.

## Switching tabs

In Chrome, open the page with at least one other tab in the same window. Option-click Pinlight or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. Pinlight brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

## Building

Use an Apple silicon Mac with macOS 15 or later and Swift 6.2 or newer. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is required to interact with the source. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` temporarily registers ⌘⇧4 and sends a shortcut event to the test app. Use `bash test/run --skip-shortcut` if another running copy already uses the shortcut. It checks resizing, zoom, pointer alignment, interrupted drags, dropped connections, closed windows and recovery.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/spaces/run` starts a separate Chrome profile with the same launch option as the menu, enters a full-screen Space and checks that the source is off the current desktop. It compares the video buffer with the visible preview. It also checks a still selection on a moving page, recovery, the source window and the display layout. Leave the test in front until it returns. This needs Screen Recording.
- `bash test/input/run` checks pointer movement in active Chrome, then covers a test window to verify scrolling, dragging, clicking, typing and focus release. It uses an isolated profile with a local page.
