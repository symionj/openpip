# Using openpip

[Quick start](../README.md#quick-start) · [Building](#building) · [Known limits](#known-limits)

## Multiple pins

Press **⌘⇧4** or click the menu bar icon again to add another pin. You can select different windows or two parts of the same window. Existing pins hide while you draw and return when you finish or press Escape.

- Each pin has its own size, position and interaction switch. Click a pin to direct typing there.
- Use the viewfinder on a pin to replace just that area. Its old picture stays available until the replacement is ready.
- Click **×** to close one pin. Right-click the menu bar icon for a numbered list with **Bring to Front**, **Reselect Area**, **Refresh Preview** and other controls. **Close All Pins** appears when you have multiple pins.
- Each pin uses a separate capture stream. More pins can use more power. If you run out of room, resize or move them.

## Minimize to bubbles

Hover over a pin and click **−**. Its app icon appears in a bubble at the top right of that display. More bubbles stack below it. Drag a bubble and release it to snap to the nearest corner. Click it to restore the pin at its previous size and position.

Tap **Control + Option (⌃⌥)** together and release both within half a second to minimize all open pins. If every pin is already a bubble, the same shortcut restores them all. You can also right-click the menu bar icon and choose **Minimize All Pins** or **Restore All Pins**. The shortcut is active only while you have pins. It skips long holds and other key combinations. Use the menu if Accessibility is off or VoiceOver is running.

Minimizing keeps the capture running. Close a pin to stop its capture.

## Watch for Changes

A blue dot in the top-right corner of a pin or bubble means the selected area changed and then stayed still for about a second. Click the pin or open its bubble to clear the dot. To turn watching off or on, right-click the menu bar icon, choose a pin and click **Watch for Changes**. New pins start with it on.

openpip compares a small grid of pixels on your Mac. It uses no AI, saves no pictures to disk and sends no notifications. Continuous motion like video is usually ignored. A nearly still video can trigger the dot, and very small or fast changes can be missed. For the best results, pin just the part you want to watch.

## Controls and shortcuts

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
- Right-click the menu bar icon to refresh a preview or enable Open at Login.

openpip only forwards keys while interaction is on, the preview has focus, and the original app reports that the pinned window is its focused window. Some apps ignore background input. Chrome may ignore hover while it is in the background or the real pointer is outside its window. openpip leaves your real pointer in place. Background clicks and window verification use undocumented macOS functions that may change in future releases.

## Switching desktops and full-screen apps

**Keep Live is on by default.** Right-click openpip and click **Keep Live** to turn it off or back on for all supported apps. openpip saves this choice.

- openpip checks running Chromium browsers and Electron apps at startup and checks again when compatible apps open. A change requires a restart only for apps running in the other mode. Quitting openpip alone does not change their mode.
- openpip lists affected apps before closing anything. Save your work first. **Restart Listed Apps** closes and reopens them one at a time. Private tabs and unsaved work may be lost. Browser tab recovery is requested but not guaranteed.
- **Later** saves your choice and leaves the apps running as they are. Choose **Review Pending Restarts** when ready. **Cancel** leaves the switch unchanged.
- Open apps normally. Every pin uses the same automatic refresh fallback, including native Mac apps like WhatsApp. openpip asks for a fresh picture more often while you interact or while the source is on another desktop. If an app stops drawing, macOS may still return the same picture.
- openpip skips apps with multiple running copies, some custom browser sessions or unreadable launch options. The review dialog lists skipped apps.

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

## Known limits

Command-click and Shift-click currently behave like plain clicks. Right-click menus and separate pop-up windows may be unavailable through a pin. For a custom browser profile, choose **Later** and check your session before restarting. Closing a selection after detaching a tab can leave it in its own window.

## Updating from source

For a Git checkout, quit openpip, then run `git pull --ff-only` and `./build.sh && open ./openpip.app` in the project folder. You may need to allow screen access and interaction again. This works without an Apple account.

### Optional signed updates

If you installed openpip in your home folder’s Applications folder, double-click **Update openpip.command** in the updated project folder. It builds the code in that folder, backs up the installed app, and restarts openpip. Open pins close during the restart. It does not download code.

The updater uses an Apple Development certificate from your Mac. If you need one, open Xcode Settings, select Apple Accounts, sign in, select your team, then choose Manage Certificates → + → Apple Development. If you have several certificates, set OPENPIP_SIGN_IDENTITY to the one you want to use.

The first switch from a temporary signature may require allowing Screen Recording and Accessibility again. Keep using the same signing identity for later updates. If the updater cannot find a certificate or the new build fails the installed signed app’s identity check, it leaves the installed app in place.
