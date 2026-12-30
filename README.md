# Liddle

Keep your MacBook awake with the lid closed while a build or local agent runs.
Choose 5, 15, 30 or 60 minutes from the menu bar.

## Install from source

Use a MacBook with Low Power Mode, macOS 14 or later and Swift 6 from Xcode
or the Command Line Tools.

Choose **Code → Download ZIP** on GitHub. Unzip it and open the source folder
in Terminal. To replace an existing copy, [quit and back up Liddle](docs/VERIFICATION.md#upgrade-or-roll-back) first.

```sh
./script/build_and_run.sh --verify
```

The script installs Liddle in your Applications folder and opens it.

## Start a session

1. Place your MacBook on a firm, well-ventilated surface. Keep it out of bags.
2. Pick a duration and choose **Start session**.
3. Approve the macOS administrator prompt. Wait for **On** before closing the lid.

Choose **End session** or let the timer expire to restore normal sleep.
If a crash leaves sleep disabled, follow the [recovery steps](SECURITY.md#recovery).

Liddle dims the built-in display to 12% using a private Apple API. If dimming
fails, the session won’t start. After 30 seconds of **Warm** status, Liddle requests
Low Power Mode. Sessions end early if the Mac gets too hot, Liddle stops
responding or the battery reaches 10% while unplugged.

[Power and display settings](docs/ARCHITECTURE.md#power-and-display) · [Upgrades and checks](docs/VERIFICATION.md) · [Forking](CONTRIBUTING.md) · [MIT license](LICENSE)
