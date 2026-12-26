# Contributing to openpip

Use an Apple silicon Mac with macOS 15 or later and Swift 6.2 or later.
Run `./build.sh`, then `open ./openpip.app`. Quit any other copy first.
See the [user guide](docs/guide.md) for permissions and shortcuts.

## Reporting a bug

Search existing issues first. Describe what you selected, which desktop the source was on, what you expected and what happened. Include app and macOS versions. Use sample content. Remove names, private addresses, browser profiles and messages from any screenshots. For sensitive reports, follow [SECURITY.md](SECURITY.md).

## Sending a change

1. Start a branch from the latest default branch. Keep each change focused.
2. Add a check for the behavior you changed. Run `bash test/run --skip-shortcut` in a desktop session with Screen Recording and Accessibility. See [Testing](#testing) for optional browser and desktop checks.
3. Run `git diff --check`. Explain what you tested, including any checks you skipped. Include a short sample clip for visible changes when useful.

Keep capture local. Preserve the selected window checks, stop sending input when the target cannot be verified, and always ask before restarting apps. Avoid adding real screen captures or local profiles to fixtures.

## Testing

Run these commands from the repo folder in a Mac desktop session. The tests briefly display their own windows.

- `bash test/run --skip-shortcut --bubbles` checks layout, picture changes, bubbles and the minimize shortcut without capturing your screen.
- `bash test/run` temporarily registers ⌘⇧4 and sends a shortcut event to the test app. Use `bash test/run --skip-shortcut` if another running copy already uses the shortcut. It checks simultaneous pins, independent closing, resizing, zoom, pointer alignment, interrupted drags, dropped connections, closed windows and recovery.
- `bash test/cross` sends a click and scroll to a separate test window. Check for both click and wheel messages at (23, 140). This test needs permission to send events.
- `bash test/browser/run` starts an isolated Chrome profile with local test pages, detaches a tab and verifies that its preview changes color behind another window. This needs Screen Recording and Accessibility.
- `bash test/spaces/run` starts a separate Chrome profile with the same launch option as the menu, enters a full-screen Space and checks that the source is off the current desktop. It compares the video buffer with the visible preview. It also checks actual clicks and typing after a pause in a background text field, visual feedback, the source window and the display layout. Leave the test in front until it returns. This needs Screen Recording.
- `bash test/spaces/run --fullscreen-source` puts the test browser itself in full screen, then checks its preview from another desktop. Add `--visual-only` to check the moving picture without sending clicks or typing.
- `bash test/input/run` checks pointer movement in active Chrome, then covers a test window to verify scrolling, dragging, clicking, typing and focus release. It uses an isolated profile with a local page.

## Where things live

- `main.swift` runs the menu and coordinates selection and restart prompts.
- `Picker.swift` and `Shortcut.swift` handle selection and the global shortcut.
- `Capture.swift`, `PinSession.swift` and `PictureActivity.swift` handle frames and recovery.
- `Preview.swift` draws the pin and handles gestures. `Interaction.swift` maps input to the source.
- `BrowserTab.swift` and `LiveApp.swift` handle browser tabs and Keep Live.

The internal identifier `local.moonbook.Pinlight` comes from the original name and keeps existing preferences in place. The app uses Apple system frameworks and needs no API key.

Contributions are offered under the [MIT license](LICENSE).
