# Upgrades and checks

## Upgrade or roll back

1. End any active session and wait for **Ready**. If you see **Recovery**,
   [restore the saved settings](../SECURITY.md#recovery) before continuing.
2. Quit Liddle. Keep a copy of the current app in a separate folder.
3. Run `./script/build_and_run.sh --verify` from the new source folder. The
   installer replaces Liddle in your account’s Applications folder and checks
   that the new copy opens. To roll back, quit it and reopen the previous copy.

Liddle ships as source. The build script signs the app locally. The ZIP is
intended for use on the Mac that built it.

## Build without installing

Run `./script/build_and_run.sh --build-only` from the source folder. Unzip
`dist/Liddle.zip` and move **Liddle** to the folder of your choice. To run
the installer in a different location instead, set `LIDDLE_APP_DIR` to an
absolute folder path before using `--verify`.

## Automated checks

Run these commands from the source folder.

```sh
./script/test.sh
./script/build_and_run.sh --build-only
```

The tests simulate power changes, temperature, display brightness and time.
They check that the session ends on expiry or lost contact with the app,
and that incomplete cleanup blocks a new session. The build verifies the
app signature and creates `dist/Liddle.zip`.

## Check a session on your Mac

Use a firm, well-ventilated surface. Stay with your Mac during these checks.
Note the display brightness and the energy settings for battery and charger.

1. Start a session and cancel the administrator prompt. Check that Liddle
   returns to **Ready** and the settings are unchanged.
2. Start a five-minute session. Approve the prompt and wait for **On**.
   Close the lid briefly while a local task runs. Reopen it and check that
   the task progressed.
3. Choose **End session**. Check that normal sleep, brightness and power
   settings are restored. Repeat and let the timer expire.
4. Check battery and charger operation separately. Switching the power source
   during a session should leave the original deadline in place.

Use the automated tests for high temperatures and low battery levels.
Never block the vents or deliberately overheat a Mac.
