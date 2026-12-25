# Pinlight

Pinlight is a Mac menu bar app that keeps part of a window live above your other apps. It runs locally, saves no video, and captures no audio.

## Using Pinlight

Click the menu bar icon and drag a box. Press Escape to cancel. Select inside one window to follow it when another app covers it. A selection across windows follows a fixed screen area.

- Drag the preview to move it. Drag an edge or corner to resize, or double-click to zoom and restore.
- Hover to pause, close, select again, or turn on pointer control.
- A teal border means clicks and scrolling go to the source window. Hold Option while dragging to move the preview in this mode.
- Right-click the menu bar icon to change icons, choose capture settings, or enable Open at Login.

Pointer control works with single-window previews. Some apps ignore background input. Typing is not supported. Background clicks use an undocumented macOS function that may change in future releases.

## Keeping a tab live

In Chrome, open the page with at least one other tab in the same window. Option-click Pinlight or right-click it and choose **Pin Browser Tab in New Window**. Draw inside the new window. Pinlight brings the original window back so you can switch tabs there. Keep the separate window open and unminimized. After closing the preview, drag the tab back to rejoin it.

This uses the browser’s English menu command and Accessibility. Safari can also work when it offers the same command. For other browsers, move the tab to its own window first, then use Select Area. Regular Select Area follows a window, including changes to its active tab.

Pinlight refreshes stalled previews when you switch apps or desktops. Right-click the icon and choose **Refresh Preview** to retry manually. A page or app that stops drawing in the background, protected video, or a minimized window can still stop supplying frames.

## Building

Use an Apple silicon Mac with macOS 15 or later and Xcode Command Line Tools. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is optional and enables pointer control. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` checks resizing, cropping, live rendering, pause and resume.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
