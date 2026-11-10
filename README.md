# Liddle

A little more time, lid closed.

Liddle is a small menu bar app that lets your MacBook stay awake with its lid
closed for a session you choose, whether it is plugged in or running on battery.
When you finish, or the timer runs out, it restores normal sleep and the display
brightness you had before the session.

You can choose 5, 15, 30, or 60 minutes, and Liddle dims the built-in display to
12% while the session is active. It also ends the session if the battery reaches
10% while running on battery, macOS reports serious or critical thermal pressure,
or the app stops responding. After any cutoff, starting again is always your
choice.

**Liddle is currently a source preview.** There is no ready-made installer, and
hardware testing is still in progress. Keep your Mac on a ventilated surface;
Liddle cannot tell whether it is inside a bag or make that safe. Its safeguards
cannot guarantee that a task will finish or that macOS will keep running through
a hardware or operating-system failure.

## Build and open Liddle

You will need a MacBook with a built-in display, macOS 14 or later, and a Swift 6
toolchain from Xcode or Command Line Tools. In Terminal, clone this repository
and run the checks before building the app:

```sh
git clone https://github.com/longarc-studios/Liddle.git
cd Liddle
./script/test.sh
./script/build_and_run.sh --verify
```

The last command builds the app, signs it for local use, installs it at
`~/Applications/Liddle.app`, and checks that it launches. You can reopen it from
there whenever you need it, or click the laptop icon in the menu bar.

If you only want to build a ZIP without installing the app or interrupting an
existing instance, run `./script/build_and_run.sh --build-only`. The result is
`dist/Liddle.zip`, which is a local development build rather than a notarized
installer. Both build commands remove their temporary build files when they
finish.

## Start and end a session

1. Choose how long you want the session to last, then click **Start session**.
2. Approve the macOS administrator prompt, which allows Liddle to change the
   system setting that normally puts your Mac to sleep when you close its lid.
3. Wait until Liddle shows **On**, then close the lid and leave the Mac on a
   ventilated surface.
4. When you are finished, reopen the lid and click **End session**, or let the
   timer end the session for you.

Liddle checks that the sleep override and display dimming are working before it
shows **On**. When a session ends, it checks restoration before allowing another
one to start; if something needs attention, the app offers a recovery button.

While a session is active, Liddle maintains its display dimming, so a manual
brightness change can be followed by an adjustment back to 12%. If macOS cannot
confirm the requested brightness, including when another display control is
changing it at the same time, Liddle ends the session and restores normal sleep.

## If sleep or brightness needs restoring

The sleep override is a persistent macOS setting, so an interrupted cleanup can
leave it enabled even after the app has closed. If that happens, stop any other
keep-awake tools, reopen Liddle, and choose **Restore normal sleep & brightness**.
macOS will ask for administrator approval again.

If you cannot reopen the app, this Terminal command restores normal sleep after
you approve it with your administrator password:

```sh
sudo pmset -a disablesleep 0
```

That command restores the sleep setting only; it does not restore brightness.
Use the app's recovery button for its saved brightness baseline. Liddle refuses
to start when another sleep override or a retained guard lock is present, and
recovery should never be used to take over another app's active session.

## What runs on your Mac

Liddle has no account, analytics, network client, or third-party packages. Each
session uses a temporary administrator-approved process to manage the sleep
setting and a separate process, running as your user, to manage the built-in
display and watch thermal pressure. It installs no permanent background service,
login item, updater, or sudoers rule, and it leaves external displays alone.

Brightness control uses private Apple DisplayServices functions, so support can
vary between Macs and macOS versions. If Liddle cannot read, set, and verify the
requested brightness, activation fails and it begins restoring the session.
The thermal status comes from macOS and is a pressure signal, not a temperature
measurement.

For the process boundaries and recovery details, see the
[architecture guide](docs/ARCHITECTURE.md) and [security notes](SECURITY.md).

## Contribute

The Swift package separates the app in `Sources/LidSession` from the power,
brightness, policy, and lifecycle code in `Sources/SessionCore`. Automated tests
use substitute power tools and displays, so they run without administrator
access and leave your Mac's power settings and brightness alone.

The [contribution guide](CONTRIBUTING.md) explains the development checks, and
the [verification guide](docs/VERIFICATION.md) distinguishes automated coverage
from hardware testing that still needs to be done. Liddle is available under
the [MIT license](LICENSE).
