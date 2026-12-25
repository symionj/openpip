# Pinlight

Pinlight is a Mac menu bar app that keeps part of a window live above your other apps. It runs locally, saves no video, and captures no audio.

## Using Pinlight

Click the menu bar icon and draw a box inside one app window. Escape cancels the selection. The preview fades in at its final size. Regular selection leaves the source window, full-screen state and display layout alone.

- Each new preview starts **live and view-only**. Drag anywhere to move it, or double-click to zoom and restore.
- Hover over the preview and click the **pointer** at the top to interact. When it turns green, you can click, drag, scroll, and click a text field to type. A teal border shows keyboard focus. Escape or clicking away releases the keyboard.
- Click the pointer again to stop sending input. The picture keeps updating either way.
- While interacting, drag the dotted handle or Option-drag anywhere to move the preview. Double-click the handle to zoom and restore.
- Drag an edge or corner to resize. Hover for close and reselect buttons.
- Right-click the menu bar icon to change icons, refresh, or enable Open at Login.

Pinlight only forwards keys while interaction is on, the preview has focus, and the original app reports that the pinned window is its focused window. Some apps ignore background input. Chrome may ignore hover while it is in the background or the real pointer is outside its window. Pinlight leaves your real pointer in place. Background clicks and window verification use undocumented macOS functions that may change in future releases.

## Switching desktops and full-screen apps

Most Mac apps work with a normal selection. Some browsers and desktop apps stop drawing a window when you switch desktops. For those apps, set up background drawing before you pin.

1. Save your work. Right-click Pinlight and choose **Keep Apps Live Across Desktops**.
2. Choose Chrome or another listed app. Pinlight asks before opening or restarting it. A restart closes all windows for that app. For browsers, Pinlight requests tab restore, but private tabs and unsaved forms can be lost.
3. Once the app opens, pin your area as usual. Leave the source window open and unminimized. It can stay in full screen.

This works for the current launch. Repeat after quitting the source app. It can use more battery. To return to the usual behavior, quit that app and open it normally. Pinlight leaves your display layout alone.

The menu uses the Chromium launch option `--disable-backgrounding-occluded-windows`. It lists supported browser families and running apps that look like Electron or Chromium apps. Each app decides whether to honor the option. Safari, protected video, minimized windows and apps that pause themselves may still stop updating.

If the selected area stops changing on another desktop, hover over a view-only preview for **No change**. This can also happen with a still page. **Keep live…** offers setup for compatible apps, and **Show source** takes you back to the window. Pinlight samples the selected area locally and saves no images.

## Switching tabs

In Chrome, open the page with at least one other tab in the same window. Option-click Pinlight or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. Pinlight brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

When a source on another desktop stops supplying frames, Pinlight requests a fresh image from that same window. It shows **Waiting** and blocks input until frames resume. Right-click the menu bar icon and choose **Refresh Preview** to retry.

## Building

Use an Apple silicon Mac with macOS 15 or later and Xcode Command Line Tools. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is required to interact with the source. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` checks resizing, pointer alignment, the toolbar and live color changes with interaction off and on. It also resizes the test source to check that empty padding stays out of the picture.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/spaces/run` starts a separate Chrome profile with the same launch option as the menu, enters a full-screen Space and checks that the source is off the current desktop. It compares the picture in the video buffer and the actual preview window, then checks the original window and display layout. Leave the test in front until it returns. This needs Screen Recording.
- `bash test/input/run` checks pointer movement in active Chrome, then covers a test window to verify scrolling, dragging, clicking, typing and focus release. It uses an isolated profile with a local page.
