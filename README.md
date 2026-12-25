# Pinlight

Pinlight is a Mac menu bar app that keeps part of a window live above your other apps. It runs locally, saves no video, and captures no audio.

## Using Pinlight

Click the menu bar icon and draw a box inside one app window. Escape cancels the selection. The preview stays live and interactive by default.

- Click or scroll directly. Click a text field to type. A teal border shows keyboard focus. Escape or clicking away releases it.
- Drag the dotted handle or Option-drag anywhere to move the preview. Double-click the handle to zoom and restore.
- Drag an edge or corner to resize. Hover for close and reselect buttons.
- Right-click the menu bar icon to change icons, refresh, or enable Open at Login.

Pinlight only forwards keys while the preview has focus and the original app reports that the pinned window is its focused window. Some apps ignore background input. Background clicks and window verification use undocumented macOS functions that may change in future releases.

## Switching desktops

When you pin a window on a Mac with one screen and separate Spaces enabled, Pinlight moves the original window to a temporary virtual display. This lets it keep drawing while you switch desktops. Setup takes a few seconds and your screen may shift briefly. A full-screen source leaves full screen while pinned. Close the preview or choose **Show Source Window** to return it. Quitting normally also restores the window and removes the temporary display.

The right-click menu shows **All desktops** when the move worked. **Original desktop** means the window stayed in place. Pinlight uses this fallback for multiple monitors, windows it cannot move, and Macs without the required display APIs. macOS may stop drawing an inactive window in this case. Protected content and apps that block background input can still limit interaction. The virtual display uses undocumented macOS APIs.

## Keeping a tab live

In Chrome, open the page with at least one other tab in the same window. Option-click Pinlight or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. Pinlight brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

Pinlight stays above other windows across desktops. When the source stops updating, Pinlight requests fresh frames from the same window. If a source on a different desktop stops supplying frames, click **Show source window** to return to it. That first click only switches desktops. Click again when the window is live. To avoid desktop switches, keep both apps in ordinary windows on the same desktop. Right-click the icon and choose **Refresh Preview** to retry manually. A page or app that stops drawing in the background, protected video, or a minimized window can still stop supplying frames.

## Building

Use an Apple silicon Mac with macOS 15 or later and Xcode Command Line Tools. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is required to interact with the source. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` checks resizing, cropping, live rendering, pause and resume.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/input/run` checks clicking, typing and focus release against a covered Chrome text field in an isolated profile.
- `bash test/display/run` temporarily adds a virtual display, moves a disposable Chrome window to it, verifies a click, and checks restoration. Run on a single display with separate Spaces enabled.
