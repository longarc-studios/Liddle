# Security

## Recovery

An interrupted cleanup can leave the system-wide sleep override enabled.
Stop other keep-awake tools and reopen Liddle. Choose **Restore saved settings**
and approve the prompt. If the app offers **Keep current brightness**, it has
checked that normal sleep is allowed and both power profiles already match.
That choice keeps your current display setting and clears the saved snapshot.

If the app cannot open, an administrator can restore normal sleep in Terminal.

```sh
sudo pmset -a disablesleep 0
```

This resets only the sleep override. Check display brightness and Energy Mode
for both battery and charger in System Settings. Use Liddle for any remaining
recovery. Never remove a guard lock by hand.

## What approval permits

The temporary power guard uses a fixed script, a clean environment and absolute
paths to system tools. It checks the parent process, lease, power source and
deadline. It holds an exclusive lock in a root-owned directory until it verifies
cleanup. A failed check can leave the lock in place for explicit recovery.

A separate process runs as the signed-in user. It controls the built-in display
and requests Low Power Mode with an empty marker. The guard checks the marker's
type, size and owner. It never executes user files.

Liddle saves brightness and power profiles in local preferences under
`com.longarc.Lids`. It uses a private temporary directory per session.
There is no network client, analytics, updater or permanent privileged service.
The app does not read prompts or agent output.

## Limits

Liddle cannot guarantee completion after power loss, forced termination or an
OS failure. Brightness depends on private DisplayServices functions. Thermal
pressure comes from macOS and cannot detect a bag or measure case temperature.
Use a stable, well-ventilated surface. See [Apple’s guidance](https://support.apple.com/en-us/102336).

## Reporting

Use **Security → Report a vulnerability** if available. Otherwise, request
a private contact in an issue. Keep sensitive details, logs and credentials
out of public discussions.
