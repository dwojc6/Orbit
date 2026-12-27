# Control your Mac from Orbit

Open **Screen Sharing** on a Mac, then swipe up with three fingers to see its windows. If you're holding your phone in one hand, tap **⌘** and use one thumb on **Swipe here**. The pad follows your three-finger settings.

<img src="MacShortcuts.png" width="230" alt="Swipe pad and shortcut buttons on the cover"> <img src="MacShortcutsInner.png" width="480" alt="Shortcuts on the unfolded display">

## Wake a locked display

In an active Mac screen session, open the session menu and choose **Wake Mac Display**. Authenticate on your phone or iPad, then check that the Mac’s password field is selected before signing in manually. Orbit never types a saved password into the desktop.

This action requires a shared screen on port 5900, **Mac login**, and an SSH tunnel signed in to the same account. Orbit checks for a single locked console before requesting a display wake and checks the session again afterwards. The Mac must already be awake and connected. The action is unavailable in Observe mode and while protocol tracing is enabled.

## Move around the Mac

| Gesture on the desktop | Default action |
| --- | --- |
| Swipe up with three fingers | Open Mission Control. Select a window on the Mac to bring it forward. |
| Swipe down with three fingers | Start the Mac's Command-Tab switcher. Swipe across the screen or tap the arrows, then tap **Open**. Tap **×** to cancel. |
| Swipe left with three fingers | Bring in the Space to the right. |
| Swipe right with three fingers | Bring in the Space to the left. |
| Tap with two or three fingers | Right-click with two, middle-click with three. |
| Hold, then move | Drag. Adjust the hold time under **Touch**. |
| Slide two fingers in trackpad mode | Scroll. |

Tap **⌘** for individual buttons. From left to right, the top row moves one Space left, shows Mission Control, opens the app switcher, shows the front app's windows, opens Spotlight, cycles windows and moves one Space right.

If Spaces do not move, check that the Mac has another desktop and that the [macOS Mission Control shortcuts](https://support.apple.com/guide/mac-help/view-open-windows-spaces-mission-control-mh35798/mac) are enabled. Orbit sends keyboard shortcuts over the existing screen connection. A Mac with different key bindings may respond differently.

## Make the controls yours

Tap **⌘ → hand icon** or choose **Edit Mac → Gestures & Keyboard**. Swipe with one or three fingers on the practice card to see what would happen without sending anything. Try mapping a swipe to **App Exposé** to see windows of the current app, or **Switch Sessions** to change computers. Changes apply to this connection. Choose **Restore Defaults** to reset it.

<img src="MacGestures.png" width="225" alt="Gesture practice and per-computer settings"> <img src="MacSwitcher.png" width="225" alt="Controls for the Mac app switcher"> <img src="SwitchSessions.png" width="225" alt="Switching back to a minimized SSH session">

**App Switcher** controls apps on the current Mac. Orbit releases Command when you open or cancel a selection and cancels after 12 seconds of inactivity. **Switch Sessions** moves between your open connections. Minimize the first session, connect to another and tap **⌘** followed by the overlapping rectangles beside the swipe pad. From SSH, open **Terminal options → Switch Sessions**.

Orbit automatically enables Mac shortcuts for recognised Macs and leaves them off for Linux profiles. For a Mac using a generic VNC server, choose **Keyboard → Shortcuts → macOS**. A connected keyboard can send Command with Control + Option. Try Control + Option + Space for Spotlight.

## Use the phone as a trackpad

<img src="TrackpadOnly.png" width="230" alt="Trackpad Only with a Show Screen button">

If you can see the Mac's display, tap the connection symbol in the toolbar and choose **Trackpad Only**. Move the cursor with one finger, tap to click and use the keyboard as usual. Tap **Show Screen** to return. Orbit continues receiving the desktop while the image is hidden on your phone.

On a compatible iPad, Apple Pencil points and drags directly even in trackpad mode. Double-tap defaults to right-click and Apple Pencil Pro squeeze opens shortcuts. You can change both actions. System settings can reserve or disable them. Orbit forwards pointer actions without pressure or tilt.

On the same network you can use the Mac's local address and built-in sharing services. For use away from home, the phone still needs a route to the computer, such as Tailscale. These controls add no relay or separate Mac helper.

The coloured bars in these screenshots come from a test desktop.
