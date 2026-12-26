# Liddle

Keep your MacBook awake with the lid closed while a local agent or build finishes.
Pick 5, 15, 30, or 60 minutes from the menu bar. Liddle runs entirely on your Mac.

## Build from source

This source preview requires a MacBook with macOS 14 or later, Low Power Mode
and Swift 6 from Xcode or Command Line Tools. Run these in the repository root.

```sh
./script/test.sh
./script/build_and_run.sh --verify
```

This installs Liddle in your Applications folder. To upgrade or roll back, end
the session, quit Liddle, check out the revision you want and repeat the steps.
Use `--build-only` to create a locally signed ZIP without installing.

## Use it

Choose **Start session**, approve the macOS administrator prompt and wait for
**On** before closing the lid. Keep the Mac on a ventilated surface, out of bags.

Liddle dims the built-in display to 12%. If macOS reports Warm for 30 seconds
straight, Liddle requests Low Power Mode. The session ends early if the Mac
gets too hot, the heartbeat stops or the unplugged battery reaches 10%.

Choose **End session** or let the timer expire. Liddle checks that sleep, power
settings and brightness return to normal. If cleanup is interrupted, reopen
Liddle and follow the [recovery steps](SECURITY.md#recovery). The sleep
override can persist after a crash.

Brightness control uses a private Apple API that can change with macOS.
If Liddle can't verify dimming, the session won't start.

See [hardware checks](docs/VERIFICATION.md), [architecture](docs/ARCHITECTURE.md)
and [forking](CONTRIBUTING.md). [MIT licensed](LICENSE).
