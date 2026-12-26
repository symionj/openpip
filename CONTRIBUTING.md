# Contributing to openpip

Use an Apple silicon Mac with macOS 15 or later and Swift 6.2 or later.
Run `./build.sh`, then `open ./openpip.app`. Quit any other copy first.
Check the permission and shortcut notes in the [README](README.md).

## Reporting a bug

Search existing issues first. Describe what you selected, which desktop the source was on, what you expected and what happened. Include app and macOS versions. Use sample content. Remove names, private addresses, browser profiles and messages from any screenshots. For sensitive reports, follow [SECURITY.md](SECURITY.md).

## Sending a change

1. Start a branch from the latest default branch. Keep each change focused.
2. Add a check for the behavior you changed. Run `bash test/run --skip-shortcut` in a desktop session with Screen Recording and Accessibility. The README lists optional browser and desktop tests.
3. Run `git diff --check`. Explain what you tested, including any checks you skipped. Include a short sample clip for visible changes when useful.

Keep capture local. Preserve the selected window checks, stop sending input when the target cannot be verified, and always ask before restarting apps. Avoid adding real screen captures or local profiles to fixtures.

## Where things live

- `main.swift` runs the menu and coordinates selection and restart prompts.
- `Picker.swift` and `Shortcut.swift` handle selection and the global shortcut.
- `Capture.swift`, `PinSession.swift` and `PictureActivity.swift` handle frames and recovery.
- `Preview.swift` draws the pin and handles gestures. `Interaction.swift` maps input to the source.
- `BrowserTab.swift` and `LiveApp.swift` handle browser tabs and Keep Live.

Contributions are offered under the [MIT license](LICENSE).
