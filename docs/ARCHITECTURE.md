# Architecture

Liddle separates the user interface from the processes that change power and
brightness, with one controller coordinating the session on the main actor.
An administrator-approved guard handles power settings, while a separate worker
handles the display as the signed-in user; neither executes commands from
session files.

## Components and data flow

```mermaid
flowchart TB
    Controls[Window, menu bar, and Quit] --> Controller[Main-actor controller]
    InstanceLock[Per-user kernel lock] -->|single controller| Controller
    Events[Timer and thermal events] --> Controller
    Controller <--> Lifecycle[Lifecycle and operation identity]
    Controller --> Intent[Current operation and quit intent]
    Intent -->|fixed AppleScript| Approval[macOS administrator approval]
    Approval --> PowerGuard[Power guard or recovery]
    PowerGuard --> Lock[Exclusive root lock and process identity]
    Lock -->|released before brightness restoration| DisplayGuard
    PowerGuard --> Power[pmset and I/O Registry]
    Controller -->|fixed helper arguments| DisplayGuard[User display and thermal guard]
    HelperCLI[Validated helper CLI] --> DisplayGuard
    Controller -->|refresh or remove| Lease[Private session lease and receipts]
    PowerGuard -->|check lease and empty request marker| Lease
    DisplayGuard <--> Lease
    DisplayGuard --> WarmPolicy[Monotonic sustained-heat policy]
    WarmPolicy -->|one request after 30 seconds Warm| Lease
    DisplayGuard --> Display[Built-in display and brightness readback]
    Controller <--> Preferences[Typed brightness and power recovery baselines]
    Controller --> Gate[Shared resource completion check]
    Power -->|readback| Gate
    Lock -->|absent after power restoration| Gate
    DisplayGuard -->|worker exit| Gate
    Gate --> BrightnessCheck[Verify restored brightness]
    BrightnessCheck --> Lifecycle
    DiagnoseCLI[Read-only diagnose CLI] --> Readback[Power, brightness, and thermal reads]
    Build[Build and run script] --> Bundle[Local app or local ZIP]
```

The arrows into the completion check describe information the controller
observes, rather than direct messages between the workers. It requires normal
sleep, an absent power-guard lock, and an exited display worker before checking
brightness through the worker's restoration receipt or manual recovery's
readback. Recovery checks those resources again before clearing the saved
brightness and power baselines. A retained lock prevents completion when energy
mode restoration cannot be confirmed.

Only one controller per user can hold the kernel advisory lock for the shared
recovery preferences. Another app instance can show status but cannot start or
recover a session. The lock file is kept in place, and the kernel releases its
ownership when the process exits, avoiding a stale PID or a replaced lock inode
as the authority for those writes.

## Session lifecycle

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Authorizing: start preconditions
    Authorizing --> Verifying: matching approval
    Verifying --> Active: power and display verified
    Authorizing --> Ending: cancel / failure / quit
    Verifying --> Ending: cutoff / failure / quit
    Active --> Ending: end / cutoff / failure / quit
    Ending --> Idle: restoration confirmed
    Ending --> RecoveryRequired: restoration failed
    RecoveryRequired --> Recovering: recover
    Recovering --> Idle: restoration confirmed
    Recovering --> RecoveryRequired: cancel / fail
```

Each authorization and recovery attempt carries its own operation ID, so a late
or repeated callback cannot advance another operation. The controller checks
both that ID and the current quit intent before launching authorization, which
prevents a cancelled queued request from creating a later approval prompt. UI
labels are derived from these states; they do not grant authority or decide
whether a transition is allowed.

## Power guard and cleanup

The power guard checks lease freshness, parent identity, and the existing power
state again after taking its lock. That lock lives in the root-owned
`/private/var/db` directory and holds a private process-ID and start-identity
record, so an unprivileged user cannot pre-create its name there. The guard's
deadline is independent of UI progress and wall-clock adjustment.

Recovery identifies a live guard before signaling it and takes its own lock
before restoring sleep and the saved power profiles. Once cleanup begins, further graceful termination
requests are ignored until restoration and lock release finish; if restoration
fails, the lock remains for another explicit attempt.

Cleanup force-stops only its tracked deadline sleeper before waiting for it,
because that child can inherit an ignored termination signal from its launcher.
The shell's job record identifies the running child, avoiding a signal to a PID
that has been reused after the timer exits.

```mermaid
stateDiagram-v2
    [*] --> Checking
    Checking --> Owned: lock and fresh preconditions
    Owned --> Running: arm restoration / enable override
    Running --> Restoring: deadline / lost lease / termination
    Restoring --> Restoring: further graceful signals ignored
    Restoring --> Released: sleep and owned power settings verified / lock released
    Restoring --> RecoveryNeeded: restoration failure / lock retained
    Released --> [*]
    RecoveryNeeded --> [*]
```

## Display restoration

The display worker watches its own deadline, lease, parent process, and thermal
pressure, then restores its captured brightness baseline on normal exit. The UI
retains a separate baseline for interrupted restoration, and a delayed display
worker prevents recovery from declaring success or allowing another session to
start.

During cleanup, the display worker waits for the power guard to release its
lock and allows the power-mode display transition to settle before restoring
and verifying brightness. This ordering keeps macOS's Low Power Mode adjustment
from superseding an earlier brightness restoration. The wait is bounded to
15 seconds; if power cleanup cannot be confirmed, brightness is still restored
as a best effort, while the missing success receipt keeps recovery required.

## Sustained heat and power modes

The thermal worker observes macOS thermal pressure once per second and uses a
monotonic clock to distinguish a brief Warm spike from 30 continuous seconds of
Warm pressure. Normal resets that interval, and a gap longer than 2.5 seconds
restarts it. The request is issued only once per session. Serious, Critical,
unknown pressure, or an unreadable clock ends the session without waiting.

```mermaid
stateDiagram-v2
    [*] --> Observing
    Observing --> Warming: Warm
    Warming --> Observing: Normal
    Warming --> Warming: observation gap / restart interval
    Warming --> Requested: 30 continuous seconds Warm
    Requested --> Requested: Normal or Warm
    Observing --> Ending: unsafe pressure or invalid clock
    Warming --> Ending: unsafe pressure or invalid clock
    Requested --> Ending: unsafe pressure or invalid clock
    Requested --> Ending: power change not confirmed
    Ending --> [*]
```

Before authorization, the controller saves a typed snapshot of the battery and
charger profiles. The power guard accepts only the finite supported mode values
and checks that snapshot again before activation and before changing a mode.
The worker requests the change by creating an empty, private marker at a fixed
name beside the lease. The root guard checks the marker's type, owner, and size;
it never reads its contents, executes it, or writes into the user's session
directory. The worker ends the session if macOS does not confirm Low Power Mode
within five seconds of its request.

Low Power Mode stays enabled until the session ends. Cleanup restores profiles
still in the state Liddle requested and preserves recognizable later external
choices; explicit recovery instead restores the saved snapshot. A partial
write arms the same restoration path as a completed change. An unreadable or
failed restoration retains the lock and recovery state, while corrupt saved
preferences are rejected before any privileged recovery command is built.

## How these boundaries are checked

Tests exercise these boundaries with mock power tools and displays, generated
event histories, malformed arguments, quoted strings, lease ages, and races
controlled by barriers. Those checks cover specific local inputs and schedules;
they cannot establish every hardware behavior or operating-system failure.
The [verification guide](VERIFICATION.md) describes the cases in detail, and the
[security notes](../SECURITY.md) explain the remaining limits.
