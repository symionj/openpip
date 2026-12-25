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

## Keeping a tab live

In Chrome, open the page with at least one other tab in the same window. Option-click Pinlight or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. Pinlight brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

Pinlight stays above other windows across desktops. When the source stops updating, Pinlight requests fresh frames from the same window. If a source on a different desktop stops supplying frames, Pinlight shows **Waiting** and ignores clicks on the stale picture. Click **Show source** to return to it, or right-click the menu bar icon and choose **Refresh Preview** to retry. To avoid desktop switches, keep both apps in ordinary windows on the same desktop. A page or app that stops drawing in the background, protected video, or a minimized window can still stop supplying frames.

## Building

Use an Apple silicon Mac with macOS 15 or later and Xcode Command Line Tools. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is required to interact with the source. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` checks resizing, pointer alignment, the toolbar and live color changes with interaction off and on. It also resizes the test source to check that empty padding stays out of the picture.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/input/run` checks pointer movement in active Chrome, then covers a test window to verify scrolling, dragging, clicking, typing and focus release. It uses an isolated profile with a local page.
