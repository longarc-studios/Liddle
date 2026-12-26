# Liddle

Keep your MacBook awake with the lid closed while a local agent or build finishes.
Pick 5, 15, 30, or 60 minutes from the menu bar. Liddle runs entirely on your Mac.

## Build from source

Use a MacBook with macOS 14 or later, Low Power Mode, and Swift 6 from Xcode or
Command Line Tools. From the repository root, run

```sh
./script/test.sh
./script/build_and_run.sh --verify
```

This installs a locally signed build in `~/Applications/Liddle.app`. To upgrade
or return to an earlier revision, end your session, quit Liddle, check out that
revision and repeat the steps. Use `--build-only` to create a ZIP without installing.

## Use it

Choose **Start session**, approve the macOS administrator prompt and wait for
**On** before closing the lid. Keep the Mac on a ventilated surface, out of bags.

Liddle dims the built-in display to 12%. After 30 seconds of continuous Warm
pressure it requests Low Power Mode. Serious heat, a lost heartbeat or 10%
battery on battery power ends the session early.

Choose **End session** or let the timer expire. Liddle checks that sleep, power
settings and brightness return to normal. If cleanup is interrupted, reopen
Liddle and follow the [recovery steps](SECURITY.md#recovery). The sleep
override can persist after a crash.

This is a source preview. Brightness uses a private Apple API.
See [hardware checks](docs/VERIFICATION.md), [architecture](docs/ARCHITECTURE.md)
and [forking](CONTRIBUTING.md). [MIT licensed](LICENSE).
