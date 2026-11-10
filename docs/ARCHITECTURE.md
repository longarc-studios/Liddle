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
    Events[Timer and thermal events] --> Controller
    Controller <--> Lifecycle[Lifecycle and operation identity]
    Controller --> Intent[Current operation and quit intent]
    Intent -->|fixed AppleScript| Approval[macOS administrator approval]
    Approval --> PowerGuard[Power guard or recovery]
    PowerGuard --> Lock[Exclusive root lock and process identity]
    PowerGuard --> Power[pmset and I/O Registry]
    Controller -->|fixed helper arguments| DisplayGuard[User display and thermal guard]
    HelperCLI[Validated helper CLI] --> DisplayGuard
    Controller -->|refresh or remove| Lease[Private session lease and receipts]
    PowerGuard -->|read lease only| Lease
    DisplayGuard <--> Lease
    DisplayGuard --> Display[Built-in display and brightness readback]
    Controller <--> Preferences[Local brightness recovery baseline]
    Controller --> Gate[Shared resource completion check]
    Power -->|readback| Gate
    Lock -->|absence| Gate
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
brightness baseline.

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
before restoring sleep. Once cleanup begins, further graceful termination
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
    Restoring --> Released: normal sleep verified / lock released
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

## How these boundaries are checked

Tests exercise these boundaries with mock power tools and displays, generated
event histories, malformed arguments, quoted strings, lease ages, and races
controlled by barriers. Those checks cover specific local inputs and schedules;
they cannot establish every hardware behavior or operating-system failure.
The [verification guide](VERIFICATION.md) describes the cases in detail, and the
[security notes](../SECURITY.md) explain the remaining limits.
