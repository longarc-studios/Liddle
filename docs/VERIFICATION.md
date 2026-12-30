# Verification

Run the automated checks from the repository root.

```sh
./script/test.sh
./script/build_and_run.sh --build-only
```

Tests use substitute power tools, simulated clocks and fake displays. They
exercise all seven session states, stale callbacks, competing controllers,
delayed approval, battery transitions, thermal cutoffs, invalid receipts and
recovery. Version 0.3.0 adds checks for expiry at the warm threshold, reserve
loss during startup, expired heartbeats and installing over an open copy.
Version 0.3.1 tests malformed heartbeats before startup, during acquisition
and while the simulated sleep override is active. Version 0.3.2 checks that
only a private, single-link request can trigger Low Power Mode.

Packaging writes a locally signed ZIP in `dist/`. To install a build in another
directory, set `LIDDLE_APP_DIR` to an absolute path and run
`./script/build_and_run.sh --verify` with all copies closed. The installer checks
the running path after launch. Local verification says nothing about hosted CI.

## Liddle 0.3.0 on one Apple silicon Mac

On charger power, build 7 kept a local job running during 41 seconds with the
lid closed. The lid was reopened before the five-minute timer expired.
Build 8 changed the countdown display and its accessibility label. A second
session on build 8 ended manually. Both sessions restored normal sleep and
the original brightness. Both power profiles matched their starting values.

## Checking another Mac

Record the binary version, Mac model and macOS version. Note brightness and
both power profiles before testing. Use an attended Mac with good ventilation.

1. Cancel approval. Check that sleep, brightness and power modes are unchanged.
2. Approve a five-minute session. Wait for On, close the lid, then reopen and
   end early. Confirm the workload progressed and all settings recovered.
3. Repeat on battery and charger. Check switching sources and full expiry.
4. Check Quit and recovery, including whether the next start stays blocked
   until the old session has finished cleanup.
5. Verify the window and menu bar agree. Check keyboard input, Reduce Motion
   and Reduce Transparency. Test upgrades and a return to the prior build.

Keep heat and battery exhaustion simulated. Never obstruct vents to force a test.

## Earlier hardware checks

These results apply to the listed builds on one Apple silicon Mac. Version 0.2.0
was used for battery and charger closures, live power-source changes,
cancellation, normal quit, and recovery after an abrupt app exit. Version 0.2.1
changes the brightness cleanup order; manual ending, closed-lid expiry, and
heartbeat loss were rechecked on that repaired build.

| Check | Local observation | Build |
| --- | --- | --- |
| Administrator approval and cancellation | Approval activated the session; cancellation returned to idle without changing sleep, brightness, or power profiles. | 0.2.0 |
| Battery lid closure | A 79-second observed closed-lid interval had continuous samples, the sleep override active, and Low Power Mode on. | 0.2.0 |
| Charger lid closure | A 134-second observed closed-lid interval had continuous samples, the sleep override active, and Low Power Mode on. | 0.2.0 |
| Live power-source changes | Charger-to-battery and battery-to-charger transitions preserved the session, Low Power Mode, and captured baselines; the countdown continued. | 0.2.0 |
| Manual ending | End restored both power profiles before the final brightness write, then cleared the lock and recovery state. | 0.2.1 |
| Closed-lid expiry | Normal sleep returned after five minutes, with both power profiles and captured brightness restored; macOS recorded sleep and wake. | 0.2.0 on battery; 0.2.1 on charger |
| Normal quit | Quitting during an active Low Power Mode session restored the captured settings and exited the app. | 0.2.0 |
| Unresponsive app | During a controlled 16-second UI pause, independent guards restored sleep, brightness, and both power profiles before the UI resumed. | 0.2.1 |
| Abrupt app exit and recovery | Independent guards restored settings after the verified UI process exited, and the app's approved recovery action cleared the retained recovery baselines. | 0.2.0 |

The root guard, thermal policy, controller, and active display-worker loop were
checked to be unchanged across the cleanup repair. The 0.2.1 rechecks cover its
new ordering: the display worker waits for power cleanup and settling before
restoring brightness. A read-only trace captured the successful brightness
receipt after power restoration, then observed the captured brightness remain
stable for another 37 seconds. Closed-lid expiry also produced the restored
brightness while the lid was still closed.

Each Low Power Mode check used an empty request marker in an approved session
to simulate the thermal worker's request without heating the Mac. This exercises
real power settings and physical lid behavior, while the 30-second thermal
trigger and brief-spike behavior remain fake-clock tests. High Power Mode
restoration remains fixture coverage because the local Mac does not expose
that setting.

## Binary distribution

Test the exact binary across the hardware and OS versions you plan to support.
High Power Mode, Intel compatibility, clean-machine installation, Developer ID
signing and notarization remain separate checks. No public installer is provided.
