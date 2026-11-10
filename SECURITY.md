# Security

Liddle is a source preview that changes system-wide macOS power settings for a
limited session. The notes below explain where administrator access is used,
what the safeguards cover, and what to do if restoration is interrupted.

## Administrator access and local data

After you approve the macOS prompt, a temporary shell guard manages the
`disablesleep` and energy-mode settings using fixed code and absolute paths to Apple system
tools. It starts with a clean environment and treats the user-owned heartbeat
file as data; it never executes code from that file or the app bundle. A thermal
request is an empty marker with a fixed name, checked for ownership, size, and
file type without reading its contents. Privileged commands accept only the
supported Boolean mode values and fixed battery or charger selectors; the root
guard never writes into the user-owned session directory.

The guard refuses an existing sleep override and takes an exclusive lock under
the root-owned `/private/var/db` directory, where an unprivileged user cannot
pre-create its name. The lock records the guard's process identity, and the
guard checks the heartbeat, parent identity, power source, battery state, and an
independent time limit throughout the session. Its maximum duration is one hour.

A separate process running as your user handles built-in display brightness and
thermal pressure. The app saves brightness and typed power-profile baselines in its local preferences,
and temporary session files live under `/private/tmp/lids.<UUID>` with private
permissions. The internal executable remains `LidSession`, and the bundle and
guard keep the `com.longarc.Lids` identity across the Liddle rename so recovery
and preferences stay consistent.

A per-user kernel advisory lock prevents a second controller from overwriting
those shared recovery baselines. Both battery and charger mode settings must
be readable and must still match the captured values when the power guard
activates; a change during administrator approval causes activation to fail.

Liddle has no network client, analytics, third-party packages, permanent
privileged helper, login item, updater, or sudoers rule.

## Restoration and recovery

The power guard attempts to restore normal sleep when the session expires,
the app exits, the heartbeat is lost, or battery power becomes low or
unreadable. If it cannot verify restoration, it retains its lock so another
session cannot silently proceed over an unfinished cleanup. Power-mode changes
arm restoration before the first write, so a partial change uses the same
cleanup path. Normal cleanup restores the profiles still owned by the session
and preserves a recognizable later external choice. Explicit recovery restores
the saved snapshot, which should be reviewed alongside any other power tools.

Recovery rejects symlinked locks and locks owned by another user, checks a
recorded process identity before signaling a live guard, and takes its own lock
before changing the sleep setting. The controller waits for the previous
display worker to exit and verifies restoration before clearing the saved
brightness and power baselines. Malformed saved mode data is rejected before
authorization instead of being interpreted as a command or a guessed default.

If cleanup was interrupted, stop other keep-awake tools, reopen Liddle, and
choose **Restore sleep, brightness & power mode**. That action requests
administrator approval. If the app is unavailable, you can restore normal sleep
in Terminal with:

```sh
sudo pmset -a disablesleep 0
```

This command changes only the sleep setting; the app uses its saved baselines
for brightness and power-mode recovery. If those settings are unavailable,
review Energy Mode in System Settings rather than assuming a default.

## Limits to keep in mind

The `disablesleep` setting persists until it is changed back, so force-killing
the root guard with `SIGKILL`, losing power, or encountering a failure in macOS
or its system tools can interrupt restoration. These safeguards cannot make
operation inside an enclosed bag safe, and they do not guarantee that a task
will finish with the lid closed.

Brightness control relies on private Apple DisplayServices functions resolved
at runtime, which may behave differently after a macOS update or on another
Mac. Activation fails when those functions are unavailable or the requested
brightness cannot be verified. Thermal pressure also comes from macOS; it is
not a temperature reading or an enclosure sensor.

## Report a security issue

Use this repository's **Security → Report a vulnerability** option when private
reporting is available. Otherwise, open an issue with a minimal description and
ask for a private reporting channel before sharing sensitive details. Keep
credentials, personal logs, and working privilege-escalation details out of
public issues.
