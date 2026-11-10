# Verification

Liddle's automated tests check power-management rules and failure handling with
substitute system tools and displays. Physical testing checks how the built app
behaves on a real Mac; the two kinds of evidence answer different questions and
need to be recorded separately.

## Run the automated checks

From the root of the repository, run:

```sh
./script/test.sh
./script/build_and_run.sh --build-only
```

The test script runs 101 tests without requesting administrator access, changing
power settings, or dimming the display. The build command produces a locally
signed app ZIP and verifies its signature without installing or launching it.

The GitHub Actions workflow is configured to run both commands on a macOS
runner. A local pass confirms only the local run; it does not mean that hosted
CI has already run or passed.

### Power, brightness, and recovery

The shell guard runs against temporary mock `pmset` and `ioreg` programs, while
brightness tests use fake displays. Coverage includes expiry, clocks that stop
advancing, battery cutoffs, power-source changes, unreadable power data, lost
heartbeats, parent exit, termination, and competing sleep overrides.

Recovery cases cover live and stale guards, reused process IDs, malformed
ownership records, symlinked locks, private file permissions, failed sleep
restoration, and a display worker that has not exited. Lifecycle tests exercise
all seven states and require late or repeated authorization and recovery
callbacks to belong to the operation that is still current.

Power-mode fixtures exercise separate battery and charger baselines, settings
that already have Low Power Mode enabled, activation drift, later external
changes, partial writes, failed restoration, and explicit recovery. Malformed
mode tokens must be rejected consistently by the Swift and shell parsers, while
symlinked or nonempty request files cannot activate a power-mode change. A
separate kernel-lock test checks that only one controller can own recovery
preferences and that ownership is released when it closes.

The sustained-heat policy is checked at the exact 30-second boundary, through
short spikes, missed samples, clock errors, and Serious or Critical pressure
before and after a request. Fake-clock worker tests check the empty request
marker, confirmation timeout, and brightness restoration. These tests do not
heat a physical Mac or establish a threshold in degrees.

### Generated inputs and concurrency

The deterministic lifecycle tests check 262,144 events across 64 fixed seeds,
including invalid actions, stale operation IDs, repeated completions, and
recovery. Other bounded cases cover 96 malformed numeric argument sets, 128
quoted shell values, 512 lease ages, nine malformed battery-percentage tokens,
and all twelve resource-completion combinations.

Another 65,536 generated thermal observations across 32 fixed seeds check that
only a continuous Warm interval can request Low Power Mode, while emergency
cutoff remains immediate.

Barrier-driven tests pause guard startup while another process changes the
power flag, removes the lease, or terminates the parent. The guard must check
those preconditions again after taking its lock and leave power settings alone
if they no longer hold. Eight pairs of concurrent mock guards also verify that
only one guard in each pair writes the power setting.

Additional regressions cover cancellation before a queued authorization request
launches, unavailable process inspection during a build, packaging while an app
is running, and another termination request arriving during root-guard cleanup.
The lock's parent directory is checked to be root-owned and not writable by its
group or other users.

An inherited-signal regression checks that early restoration still completes
promptly when a launcher has ignored termination signals. Cleanup must cancel
its own deadline worker without waiting for the session's original duration.

These are reproducible property and fixture tests with bounded inputs. They do
not establish every possible process schedule, coverage-guided binary fuzzing,
or behavior under arbitrary operating-system failures.

## Build and local app checks

The app has been built and launched on an Apple silicon Mac, with strict
verification of its local ad-hoc signature. Read-only diagnostics have confirmed
a readable built-in display, normal thermal pressure, and normal sleep while the
app is idle. These observations do not establish active-session energy use or
battery life.

For an isolated development installation, set `LIDDLE_APP_DIR` to an absolute
directory before running the build script. Packaging mode leaves a running app
alone, and temporary build directories are removed on exit. The app retains
`com.longarc.Lids` as its bundle and guard identity across the Liddle rename;
the internal executable remains `LidSession`.

## Native session checks

The local checks below were performed on one Apple silicon Mac, with the
installed binary tied to its reviewed runtime and build inputs. Version 0.2.0
was used for battery and charger closures, live power-source changes,
cancellation, normal quit, and recovery after an abrupt app exit. Version 0.2.1
changes the brightness cleanup order; manual ending, closed-lid expiry, and
heartbeat loss were rechecked on that repaired build.

| Check | Local observation | Build |
| --- | --- | --- |
| Administrator approval and cancellation | Approval activated the session; cancellation returned to Off without changing sleep, brightness, or power profiles. | 0.2.0 |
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

## Qualification before a binary release

These results describe specific routes on one Mac, with their tested builds
listed above. Repeat the full matrix on the exact release binary after runtime
changes, and extend it to the hardware and macOS versions that will be supported.
Keep restoration measurements tied to the worker's completion; a later user or
macOS brightness adjustment should not be mistaken for the app's restoration
result.

Serious and critical heat, low-battery exhaustion, failed privileged power
commands, and malformed recovery settings remain simulated. There is no
enclosed-bag safety claim or physical temperature threshold in degrees.

Developer ID signing, notarization, clean-machine installation, Intel execution,
and a broader macOS compatibility matrix are also unqualified. The repository
provides source and local build instructions rather than a public binary
release.
