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

The test script runs 96 tests without requesting administrator access, changing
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

## Native session checks before the thermal feature

The installed build was also exercised with real administrator approval and
physical lid closure. These observations come from one Apple silicon Mac, with
the tested binary checked against the reviewed runtime and build inputs:

| Check | Local observation |
| --- | --- |
| Administrator approval | Approval activated a session, while cancellation returned to Off without changing sleep or brightness. |
| Charger lid closure | The Mac continued running through a 32-second active interval before a deliberate Quit. |
| Battery lid closure | The Mac continued running through a 50-second closed-lid interval, with uninterrupted samples and the sleep override active throughout. |
| End, expiry, and quit | Manual ending, a full five-minute timer, and quitting during a session restored normal sleep and the saved brightness, then released the guard lock. |
| Unresponsive app | During a controlled 16-second UI pause, the independent guards restored sleep and the captured brightness before the UI resumed. |

Manual brightness controls were also exercised during a session. When macOS
could not confirm the requested level, Liddle ended the session and restored
normal sleep instead of continuing with an unverified display state. Brightness
restoration was checked against the baseline captured by that session; later
user or macOS adjustments were kept separate from that measurement.

## Native Low Power Mode check

Version 0.2.0 was installed and exercised with real administrator approval,
using an empty request marker in the approved session to simulate the thermal
worker's request without heating the Mac. Both battery and charger profiles
changed from Low Power Mode off to on, and the app showed **Low Power Mode On**
while the sleep override remained active.

Ending the session restored both original profiles, normal sleep, and the
captured brightness, then removed the guard lock and recovery baselines. This
check was repeated after repairing a stale status label, and the final app
returned to **Off** with the correct power-mode label. Source revision, runtime
inputs, and binary identity were recorded for both runs.

This verifies the native actuator and manual ending path on one Mac. The
30-second trigger and brief-spike behavior remain fake-clock tests, while
power-mode recovery, failure handling, and other cleanup triggers remain
fixture tests. High Power Mode restoration has also been checked only in
fixtures, since the local Mac does not expose that setting.

## Physical checks before a binary release

The original local prototype was exercised with the lid closed on charger and
battery, but an earlier build's results do not qualify a later build or another
Mac. Record the exact source revision and built binary when repeating these
checks:

- Cancel the administrator prompt and verify that sleep and brightness remain
  unchanged, then approve a new session and verify **On** and display dimming.
- Exercise closed-lid sessions separately on charger and battery, including
  changes between the two power sources while a session is active.
- Check timer expiry, **End session**, and normal quit, including the return to
  normal sleep, previous display brightness, and each saved power profile.
- Check the lost-heartbeat path and explicit recovery in a controlled test,
  verifying that an unfinished cleanup prevents another session from starting.

The earlier lid tests do not qualify the new power-mode feature. Repeat the
closed-lid, expiry, quit, recovery, and live power-source checks on the exact
final build before distributing a ready-to-use binary, including cleanup after
Low Power Mode has been enabled. Serious and critical thermal
conditions remain simulated in tests, and no enclosed-bag safety or physical
temperature threshold has been established.

Developer ID signing, notarization, clean-machine installation, Intel execution,
and a broader macOS compatibility matrix are also unqualified. The repository
provides source and local build instructions rather than a public binary
release.
