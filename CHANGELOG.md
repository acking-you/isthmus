# Changelog

All notable changes to this project will be documented in this file.

## [0.1.9] - 2026-12-26
- Translate what you select, on macOS and Windows. Press Ctrl+` in any app and the translation appears beside the selection as it is written: Chinese becomes English and English becomes Chinese, recognized on your computer. Copy it, paste it over the original, or pick another language for one text or for good. With nothing selected an input box opens.
- The translator connects to Liftgate by itself when `lg` is installed, and starts it when needed. You can also enter the address, API key and model of any service with the OpenAI Responses API. The key is kept in the Keychain or the Windows Credential Manager.
- The new Translate page changes the shortcut, tests the service and lists the apps that keep the shortcut. Remote desktops and virtual machines do from the start, and VS Code, whose terminal opens with Ctrl+`, is asked about once.
- Add a device by its address, for networks that keep two computers from finding each other: **Add by address** beside **Nearby** on the Devices page, with the IPv4 address the other computer shows under **This device**. Both computers show the same six digits and both users confirm them, since nothing else says who answered there. The two then reconnect at that address by themselves.
- The menu bar menu and the Windows tray menu show files on their way: how far, which way and with whom, or how much several transfers have left. Point at the icon to see the same line without opening the menu.
- Choose where received files go: **Change folder…** under **This device** on the Devices page. Isthmus checks at once that it can write there, a transfer already coming in finishes in the folder it started in, and **Use Downloads** goes back to the default. When a folder is gone or can no longer take files, nothing is saved elsewhere, and the receiving computer now lists the transfer as failed too, instead of only the sender. Until now this took editing `link.json`.
- With several cables between computers, a paired device is tried through each of them, not only the first.
- A send you cancel ends at once, also while it connects or waits, and the receiving computer is told as soon as it can be reached.
- A receive you cancel while its connection is down stays canceled when the sender tries again, as long as Isthmus is not restarted in between.
- When a transfer reconnects while the receiving computer is still busy with a slow folder, the two connections take turns, so they can no longer damage or double a file.
- Files of the same name from different folders, sent together, all arrive: later ones are numbered. Until now only the last was saved, or the transfer never finished.

## [0.1.8] - 2026-12-19
- Drag files to the top-right Isthmus hint on macOS or Windows. It expands into a drop target. Release to open Files to send, even when the app is hidden.
- Preview photos and videos, compare paths in a list, and add or remove files and folders before sending. The receiving computer and Send button stay visible. Back keeps the draft. After sending, track the latest batch at the top of Devices.
- Fixed a macOS crash when accessibility clients followed changes to a pairing code, transfer detail or update message. The text can still be selected and copied.
- Long network addresses now fit the Devices page with large text.

## [0.1.7] - 2026-12-19
- On macOS and Windows, drag files or folders to the top-right corner of any display. When the Isthmus prompt appears, drop to open Devices, even with the window hidden. Review the selection and click Send beside a paired device. Turn this off in Settings › General.
- While Isthmus prepares a transfer, repeated clicks cannot send the same files twice. New drops wait for the next send.
- On macOS and Windows, Settings › About › Update proxy lets you use the environment, connect directly or set an HTTP proxy for update checks and downloads. File and clipboard sharing are unaffected.
- On macOS, reopening a hidden or minimized window refreshes its status even when AppKit skips a focus or minimize event.
- Launching Isthmus again or clicking a notification on macOS brings back the existing window even when the app is hidden on a disconnected display.
- The sidebar and settings controls fit the smallest desktop window at 200% text size.

## [0.1.6] - Unpublished
The release was stopped before publication to investigate a macOS window restoration failure. Its changes are included in 0.1.7.

## [0.1.5] - 2026-12-17
- On Windows, clicking the tray icon or a notification, choosing Open, or launching the same copy again brings back the existing window and page. A window left on a disconnected display returns to an available screen. Closing keeps the app running. If the notification area is unavailable, the window minimizes to the taskbar.
- Quitting from the Windows tray now closes the app cleanly.
- On macOS, Open, Dock reopen, notification clicks and a second launch restore the main window, including when minimized. Hidden permission panels stay hidden.

## [0.1.4] - 2026-11-23
- On Windows the app answers again after its window is closed to the notification area; 0.1.3's notification fix did not reach this. Closing the window also makes Flutter ask whether to exit the app, and Isthmus answered as if quitting: it let go of the notification-area icon and the Rust library, while the window, kept from closing, stayed behind with nothing left to answer clicks. Closing the window now only hides it, and only Quit in the menu quits. The Windows test in CI now clicks the tray as Windows does, which is what let this through before.

## [0.1.3] - 2026-11-23
- On Windows the app no longer freezes after it went to the notification area. A clipboard copy crossing while the window was hidden posted a notification through local_notifier, which called Flutter from Windows' notification threads when the notification went away, and the app stopped answering for good. Notifications now come from Isthmus's own notification-area icon, posted on the right thread, and CI runs the Windows app through the tray with a notification in between.
- On Windows the notification-area menu closes when you click elsewhere.

## [0.1.2] - 2026-11-22
- Pairing is one click on the other computer: both show the same six digits and the other computer's user clicks Accept, with nothing to type. The digits come from the encrypted connection and from random values each side commits to before seeing the other's, so a machine in the middle cannot make them match; comparing them before accepting is what catches one. A computer still on 0.1 pairs by code as before.
- The clipboard is shared with paired devices: copy text on one computer, paste it on the other, both ways, with a notice each time (a toast with the window in front, a system notification otherwise). A switch on the Devices page turns it off; what a password manager copies stays put. On a Mac that asks before apps read the clipboard (macOS 15.4 and later), the Devices page says how to allow it.
- A transfer whose path dies resumes within seconds instead of waiting minutes for TCP to give up: a write that moves nothing for 10 seconds ends the attempt, the other paths are tried first, retries start after a quarter second and keep going for 2 minutes after bytes last moved, and the receiver waits for the sender meanwhile. A retrying transfer says which retry it is, what went wrong on which path and interface, and the system's own words, and its bar keeps the real progress.
- On Windows the window has its own title bar in the app's surface, with Windows' minimize, maximize and close buttons, and Chinese text uses a bundled Noto Sans SC, whose medium and semibold weights Microsoft YaHei lacks, behind Segoe UI.

## [0.1.1] - 2026-11-22
- On Windows, file sharing starts and keep-awake can be switched on. In 0.1.0 every state file failed to save there just after it was written (the folder was opened as a file to flush it, which Windows refuses), so file sharing stopped at its first file and said "could not save the file sharing state".
- A file that cannot be read or written now says which file and why, down to the system's own words, wherever the app shows the failure.

## [0.1.0] - 2026-11-22
- Keeping the computer awake with the screen off: one switch, in Settings and in the menu bar or the notification area, stops the computer sleeping on its own while the display still turns off on its schedule, so downloads, builds, remote sessions and file sharing keep running. It is the system's own idle-sleep request (`caffeinate -i` on a Mac, a power request on Windows), named so `pmset -g assertions` and `powercfg /requests` say who holds it, released when Isthmus quits, and remembered in `awake.json`.
- Isthmus updates itself. Settings › About checks GitHub for a newer release, and the app checks on its own about twice a day unless that is switched off, announcing each new version once. Update downloads the file for this computer, checks it against the release's manifest, whose Ed25519 signature the app verifies with the key it carries, and installs it: the Windows installer updates in place and reopens the app; a Mac copies the new app out of the disk image, checks it is signed by the same developer, and swaps it in after quitting, so Accessibility stays granted; a portable copy gets the file in Downloads. The next launch says whether the update went in.
- A Windows installer, `Isthmus-windows-x86_64-setup.exe`, beside the portable zip: a Start menu shortcut and an optional desktop one, for this user or, with an administrator's permission, for everyone, removed from Settings › Apps.
- Isthmus has its own icon, the isthmus glyph (two shores joined by a narrow neck) on the blue tile, in the Dock, Finder, the Windows taskbar and the Windows notification area, in place of Flutter's.
- Holding the middle button and moving the mouse scrolls toward the pointer, faster the further it is, as Windows autoscroll does; a middle click without moving still clicks, so links still open in new tabs. It is on with the Windows preset, has a switch on the Mouse page, and leaves virtual machines and apps that drag with the middle button (Blender, Figma, CAD apps and others) alone.
- Tapping Shift alone switches between the input method and ABC, as Shift switches Chinese and English in a Windows IME (macOS's own way is Caps Lock). It is on by default, has its own switch on the Keyboard page's input source card, follows the Windows and Mac presets, and is used only when an input method such as Pinyin or WeType is installed; a key, click or other modifier in between cancels it.
- File sharing between computers. Isthmus finds other computers running it on the local network (mDNS), pairs with each once using a six-digit code shown on the other computer (SPAKE2 over a Noise-encrypted connection, keys pinned), reconnects to paired devices by itself, and sends the files and folders dropped on its window with one click on the new Devices page. Received files land in Downloads, under a free name.
- A cable straight between two computers (a USB Ethernet adapter on a KVM's hub cabled to the other computer, say) is used before the shared network: connections try it first, a session on the network moves to it when it answers, and a transfer whose path drops carries on over the next one from where it stopped.
- A Windows build of the app, for file sharing with a PC: the Devices and Settings pages, in the notification area.
- Keyboards with a Mac/Windows mode switch (Keychron and other keyboards using Apple's vendor id, and brands known for the switch) show their mode instead of a layout guess. Isthmus finds the mode with one key press (the key beside the space bar), and the menu bar has a "Windows mode" checkbox per such keyboard for after the switch is flipped, since the switch tells macOS nothing.
- Granting Accessibility is a drag and a switch: Grant opens System Settings at the Accessibility pane and puts a card under its window holding Isthmus's icon to drag into the list, so nobody has to find the app behind "+". The system's own prompt is no longer raised.
- Granting Accessibility takes effect at once: Isthmus notices the grant within a second (tccd's change notification, and a faster poll while it waits) and installs the event tap without a restart. When macOS still refuses the tap with the grant in place, the app restarts itself once instead of asking the user to.
- Isthmus makes a Mac's keyboard and mouse behave the way Windows taught your hands, from a menu-bar app that needs macOS 13 or later. A new install starts switched off and changes nothing until it is switched on; switching it off puts everything back.
- Each Windows-style keyboard gets a HID key mapping on its own services: Ctrl acts as Command, and Win and Alt sit where Windows puts them. The mapping reaches every app, password fields included. Whether a keyboard has a PC or a Mac modifier row is detected and can be corrected, and a keyboard left in Mac style is not touched. Keyboards that send media keys on F1–F12 get standard function keys in Windows style.
- An event tap translates the Windows shortcuts one key cannot express: Home and End by line, Ctrl+arrows and Ctrl+Backspace by word, Ctrl+Home and Ctrl+End, Alt+Tab with the switcher held open while Alt is held, Alt+F4, Win+D, Win+E, Win+L, Win+Tab, Win+arrows (macOS 15 tiling), Win tapped alone for Spotlight, Ctrl+Shift+Esc, Ctrl+Alt+Delete, PrintScreen and Win+Shift+S, and fixes for browsers, VS Code, Office and Finder. Ctrl+Q, Ctrl+H, Ctrl+M and Ctrl+Tab are kept from becoming Quit, Hide, Minimize and the app switcher. The shortcuts come in eight groups that switch separately, and need Accessibility.
- The app in front decides how Ctrl behaves. Terminals keep Ctrl as Ctrl and copy and paste with Ctrl+Shift+C/V; JetBrains IDEs, Emacs and Vim keep Ctrl; virtual machines and remote desktops get every key by position with nothing translated. The user's own rules, by bundle id or prefix, win over the built-in lists.
- Each wheel mouse gets Windows wheel habits: rolling toward you scrolls down, each notch scrolls three lines (one to twelve) without acceleration, buttons 4 and 5 go back and forward, and Ctrl+wheel zooms. Trackpads and the Magic Mouse keep natural scrolling.
- Each mouse gets Windows pointer speed, Windows' 1–20 scale with "Enhance pointer precision" off, as linear tracking on macOS 14 and later; on macOS 13 acceleration is switched off instead. The gain is divided by the main display's panel pixels per point, so a mouse shared through a KVM crosses the same share of the same monitor as it does on Windows.
- The keyboard and the mouse each have their own switch, each keyboard and each mouse its own settings, and the Windows and Mac presets apply to both or either in one click. Device settings follow a device across replugs, KVM switches and restarts.
- The settings live in one file, `settings.json`, that every later version reads. A key a newer version wrote, at the top level, in the keyboard or mouse section, in a device entry or in an app rule, is kept when this version rewrites the file.
- Every HID property Isthmus writes is journalled before it is written, and put back on quit, on pause, on switching to another user and, after a crash, at the next start, never over a value someone else set meanwhile. A KVM switch or a replug gets the settings again as soon as the device reappears.
- One Isthmus changes a Mac at a time: a second copy, such as another build or `isthmus run`, runs but changes nothing.
- The `isthmus` command lists devices (`devices`), shows the status and the settings (`status`, `settings`), applies a preset (`preset windows` or `preset mac`), runs without the app (`run`), puts back what a crashed run left (`restore`) and prints what devices send (`inspect`).
