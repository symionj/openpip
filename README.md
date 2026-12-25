# Pinlight

Pinlight is a Mac menu bar app that keeps part of a window live above your other apps. It runs locally, saves no video, and captures no audio.

## Using Pinlight

Click the menu bar icon and drag a box. Press Escape to cancel. Select inside one window to follow it when another app covers it. A selection across windows follows a fixed screen area.

- Drag the preview to move it. Drag an edge or corner to resize, or double-click to zoom and restore.
- Hover to pause, close, select again, or turn on pointer control.
- A teal border means clicks and scrolling go to the source window. Hold Option while dragging to move the preview in this mode.
- Right-click the menu bar icon to change icons, choose capture settings, or enable Open at Login.

Pointer control works with single-window previews. Some apps ignore background input. Typing is not supported. Background clicks use an undocumented macOS function that may change in future releases.

## Building

Use an Apple silicon Mac with macOS 15 or later and Xcode Command Line Tools. Run `./build.sh` from this folder to create and verify `Pinlight.app`. The build leaves any installed copy untouched.

Screen Recording permission is required for live previews. Accessibility is optional and enables pointer control. Local builds use ad hoc signing. After replacing the installed app, you may need to remove the old permission entries and add the new copy in System Settings → Privacy & Security.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run` checks resizing, cropping, live rendering, pause and resume.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
