# How a session works

Liddle changes whether macOS can sleep. Your agent, terminal or build runs
independently. Liddle does not inspect the workload or its network traffic.

```text
 Window and menu bar
          |
  SessionController  ---- saved brightness and power profiles
          |
          +---- one-second heartbeat in a private session directory
          |                    |                       |
          |             power guard              display worker
          |            administrator             signed-in user
          |                    |                       |
          |               sleep policy           display at 12%
          |               battery limit          thermal samples
          |               power modes <--------- empty request
          |                    |
          +--- completion <--- lock released, then brightness verified
```

## Ownership

A per-user advisory lock protects the controller and its recovery preferences.
The temporary power guard holds a separate machine-wide lock with its process
ID and launch time. The controller creates a fresh directory for each session.
The controller and both guards require an empty regular file owned by the
session user, with one link and mode 0600. The controller renews only the
descriptor it checked. Heartbeats expire after 12 seconds. Timestamps more
than two seconds in the future are invalid. The workers have independent deadlines.

## Lifecycle

```text
 Idle -> Authorizing -> Verifying -> Active
              |             |           |
              +-------------+-----------+
                            |
                          Ending -- confirmed --> Idle
                            |
                        unconfirmed
                            |
                    Recovery required <--- failed or cancelled
                            |                      |
                            +----> Recovering -----+
                                       |
                                   confirmed --> Idle
```

An operation ID binds each response to its request. Only a verified override,
a running display worker and its ready receipt allow activation. The controller
revokes the heartbeat on End, Quit or a cutoff. It waits for the authorization
process to finish, normal sleep, lock release and worker exit. A started worker
must also leave a successful restoration receipt. Missing confirmation blocks
a new start. Recovery is always explicit.

## Power and display

The controller saves brightness and separate battery and charger profiles.
After approval the guard checks ownership, profile consistency and battery reserve
before enabling the override. On a power-source change it checks the new source
and reapplies the override without extending the deadline.

Thirty continuous seconds of Warm pressure trigger one request for Low Power
Mode. The guard requires the same file type, owner, permissions, link count
and size as the heartbeat. Normal pressure or a gap longer than 2.5 seconds
resets the warmup.
The display worker ends the session if Low Power Mode remains unconfirmed after
five seconds. Serious, Critical and unknown thermal states end it immediately.

Cleanup restores profiles still in the mode requested by Liddle and preserves
recognizable later changes. Explicit recovery reapplies the saved snapshot.
The worker waits up to 15 seconds for the power lock, then allows half a second
for display adjustments to settle before restoring brightness. A timeout still
permits a best-effort brightness change, without a success receipt.

## Interface

The window and menu share a controller. The timer ring represents up to an hour.
The Metal layer draws the prism only when needed. A missing GPU or failed shader
leaves the underlying dial usable. Reduce Motion disables pointer tracking and
Reduce Transparency uses an opaque panel. The interface never grants permission
to change power settings.
