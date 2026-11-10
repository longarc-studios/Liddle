import Foundation

/// The elevated program executes only Apple system tools and fixed code, never
/// any file from the app bundle or commands read from its user-owned lease.
public enum GuardProgram {
    public static let lockPath = "/private/var/db/com.longarc.Lids.guard"

    struct Commands {
        var pmset = "/usr/bin/pmset"
        var ioreg = "/usr/sbin/ioreg"
        var lock = GuardProgram.lockPath
    }

    public static func script() -> String { script(commands: Commands()) }

    private static let lockFunctions = """
        lock_identity="$$:$(/bin/ps -p "$$" -o lstart=)"
        owns_lock() {
            [ -d "$lock" ] && [ ! -L "$lock" ] &&
            [ -f "$lock/owner" ] && [ ! -L "$lock/owner" ] &&
            [ "$(/bin/cat "$lock/owner")" = "$lock_identity" ]
        }
        record_lock() {
            (set -C; printf '%s\\n' "$lock_identity" > "$lock/owner")
        }
        release_lock() {
            owns_lock || return 1
            /bin/rm -f "$lock/owner" && /bin/rmdir "$lock"
        }
        """

    static func recoveryScript(commands: Commands) -> String {
        """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export LC_ALL=C
        umask 077
        pmset=\(ProcessIO.shellQuote(commands.pmset))
        ioreg=\(ProcessIO.shellQuote(commands.ioreg))
        lock=\(ProcessIO.shellQuote(commands.lock))
        \(lockFunctions)
        if [ -e "$lock" ] || [ -L "$lock" ]; then
            [ -d "$lock" ] && [ ! -L "$lock" ] || exit 31
            [ "$(/usr/bin/stat -f %u "$lock")" = "$EUID" ] || exit 31
            if [ -e "$lock/owner" ] || [ -L "$lock/owner" ]; then
                [ -f "$lock/owner" ] && [ ! -L "$lock/owner" ] || exit 31
                record=$(/bin/cat "$lock/owner")
                old_pid=${record%%:*}
                old_identity=${record#*:}
                case "$old_pid" in *[!0-9]*|'') exit 31;; esac
                [ "$old_pid" -gt 1 ] && [ "$old_identity" != "$record" ] && [ -n "$old_identity" ] || exit 31
                actual=$(/bin/ps -p "$old_pid" -o lstart= 2>/dev/null) || actual=
                if [ "$actual" = "$old_identity" ]; then
                    /bin/kill -TERM "$old_pid" || exit 31
                    for attempt in {1..150}; do
                        [ ! -e "$lock" ] && [ ! -L "$lock" ] && break
                        /bin/sleep 0.1
                    done
                    [ ! -e "$lock" ] && [ ! -L "$lock" ] || exit 31
                else
                    [ "$(/bin/cat "$lock/owner")" = "$record" ] || exit 31
                    /bin/rm -f "$lock/owner"
                    /bin/rmdir "$lock"
                fi
            else
                /bin/rmdir "$lock"
            fi
        fi
        # Recovery acquires its own lock before changing any setting.
        /bin/mkdir "$lock" || exit 25
        record_lock || exit 31
        "$pmset" -a disablesleep 0
        for attempt in {1..10}; do
            flag=$("$ioreg" -r -c IOPMrootDomain -d 1 | /usr/bin/awk '/"SleepDisabled" =/ { print $3; exit }')
            if [ "$flag" = No ]; then
                release_lock || exit 31
                exit 0
            fi
            /bin/sleep 0.1
        done
        exit 30
        """
    }

    public static func recoveryAppleScript() -> String {
        let command =
            "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash --noprofile --norc -c "
            + ProcessIO.shellQuote(recoveryScript(commands: Commands()))
        return "do shell script " + ProcessIO.appleScriptQuote(command) + " with administrator privileges"
    }

    static func script(commands: Commands) -> String {
        """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export LC_ALL=C
        umask 077
        app_pid="$1"
        lease="$2"
        duration="$3"
        owner="$4"
        pmset=\(ProcessIO.shellQuote(commands.pmset))
        ioreg=\(ProcessIO.shellQuote(commands.ioreg))
        lock=\(ProcessIO.shellQuote(commands.lock))
        \(lockFunctions)
        for number in "$app_pid" "$duration" "$owner"; do
            case "$number" in *[!0-9]*|'') exit 20;; esac
        done
        [ "$app_pid" -gt 1 ] || exit 20
        [ "$duration" -ge 1 ] && [ "$duration" -le 3600 ] || exit 21
        app_identity=$(/bin/ps -p "$app_pid" -o lstart=)
        [ -n "$app_identity" ] || exit 22
        flag() { "$ioreg" -r -c IOPMrootDomain -d 1 | /usr/bin/awk '/"SleepDisabled" =/ { print $3; exit }'; }
        wait_flag() {
            for attempt in 1 2 3 4 5 6 7 8 9 10; do
                [ "$(flag)" = "$1" ] && return 0
                /bin/sleep 0.1
            done
            return 1
        }
        valid_lease() {
            [ -f "$lease" ] && [ ! -L "$lease" ] || return 1
            local lease_owner modified age
            lease_owner=$(/usr/bin/stat -f %u "$lease" 2>/dev/null) || return 1
            [ "$lease_owner" = "$owner" ] || return 1
            modified=$(/usr/bin/stat -f %m "$lease" 2>/dev/null) || return 1
            age=$(( $(/bin/date +%s) - modified ))
            [ "$age" -ge -2 ] && [ "$age" -le 12 ]
        }
        read_power() {
            battery=$("$pmset" -g batt) || return 1
            next_power=$(echo "$battery" | /usr/bin/head -1)
            case "$next_power" in
                "Now drawing from 'AC Power'") return 0;;
                "Now drawing from 'Battery Power'") ;;
                *) return 1;;
            esac
            percent=$(echo "$battery" | /usr/bin/awk -F ';' '
                /^[[:space:]]*-InternalBattery-[0-9]+[[:space:]]/ {
                    value=$1
                    sub(/[[:space:]]+$/,"",value)
                    sub(/^.*[[:space:]]/,"",value)
                    if (value ~ /^[0-9]+%$/) {
                        sub(/%$/,"",value)
                        print value
                    }
                    exit
                }')
            case "$percent" in *[!0-9]*|'') return 1;; esac
            [ "$percent" -le 100 ] && [ "$percent" -gt 10 ]
        }
        valid_lease || exit 23
        [ "$(flag)" = No ] || exit 24
        # Unknown power data and low battery must fail before any mutation.
        read_power || exit 27
        power="$next_power"
        /bin/mkdir "$lock" || exit 25
        changed=0
        deadline_pid=
        cleanup() {
            trap - EXIT
            trap '' HUP INT TERM
            if [ -n "$deadline_pid" ]; then
                # The tracked timer may inherit ignored TERM; KILL still cancels it.
                # Job ownership prevents signaling a PID reused after timer exit.
                if [ "$(jobs -pr)" = "$deadline_pid" ]; then
                    /bin/kill -KILL "$deadline_pid" 2>/dev/null || true
                fi
                wait "$deadline_pid" 2>/dev/null || true
            fi
            if [ "$changed" = 1 ]; then
                owns_lock || exit 31
                for attempt in 1 2 3; do
                    "$pmset" -a disablesleep 0 || true
                    wait_flag No && break
                    /bin/sleep 1
                done
                # Preserve the lock if restoration could not be verified.
                [ "$(flag)" = No ] || exit 30
            fi
            # Restoring the flag may need a fresh closed-lid sleep request.
            if [ "$changed" = 1 ] && "$ioreg" -r -c IOPMrootDomain -d 1 | /usr/bin/grep -q '"AppleClamshellState" = Yes'; then
                /bin/sleep 3
                if [ "$(flag)" = No ] && "$ioreg" -r -c IOPMrootDomain -d 1 | /usr/bin/grep -q '"AppleClamshellState" = Yes'; then
                    "$pmset" sleepnow || true
                fi
            fi
            if owns_lock; then release_lock || exit 31; fi
        }
        trap cleanup EXIT
        trap 'exit 0' HUP INT TERM
        record_lock || exit 31
        # Authorization and power reads can outlive the original preconditions.
        valid_lease || exit 23
        [ "$(/bin/ps -p "$app_pid" -o lstart=)" = "$app_identity" ] || exit 22
        [ "$(flag)" = No ] || exit 24
        # Arm restoration before mutation so a signal in pmset still restores.
        changed=1
        "$pmset" -a disablesleep 1
        wait_flag Yes || exit 26
        # A relative OS sleep bounds elapsed time independently of wall-clock
        # changes. Track our own job, rather than a potentially reused PID.
        /bin/sleep "$duration" &
        deadline_pid=$!
        while valid_lease; do
            owns_lock || break
            [ "$(/bin/ps -p "$app_pid" -o lstart=)" = "$app_identity" ] || break
            [ "$(jobs -pr)" = "$deadline_pid" ] || break
            read_power || break
            # Reapply only across a power-source change. Do not fight another
            # utility or an intentional external reset on the same source.
            if [ "$next_power" != "$power" ]; then
                valid_lease || break
                "$pmset" -a disablesleep 1
                wait_flag Yes || break
                power="$next_power"
            fi
            [ "$(flag)" = Yes ] || break
            /bin/sleep 1
        done
        """
    }

    static func launchCommand(pid: Int32, lease: String, seconds: Int, uid: UInt32, program: String) -> String
    {
        let guardCommand =
            "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash --noprofile --norc -c "
            + ProcessIO.shellQuote(program)
            + " -- \(pid) " + ProcessIO.shellQuote(lease) + " \(seconds) \(uid)"
        return """
            set -eu
            # AppleScript's administrator context has no controlling console;
            # nohup can fail there before exec. Inherit ignored HUP directly.
            trap '' HUP
            diagnostic=$(/usr/bin/mktemp /private/tmp/LidSession-root.XXXXXX)
            trap '/bin/rm -f "$diagnostic"' EXIT
            \(guardCommand) </dev/null >"$diagnostic" 2>&1 &
            guard_pid=$!
            /bin/sleep 1
            if /bin/kill -0 "$guard_pid" 2>/dev/null; then
                printf 'GUARD_STARTED\\n'
            else
                set +e
                wait "$guard_pid"
                result=$?
                /bin/cat "$diagnostic"
                printf 'GUARD_EXIT:%s\\n' "$result"
                exit 1
            fi
            """
    }

    public static func appleScript(pid: Int32, lease: String, seconds: Int, uid: UInt32) -> String {
        "do shell script "
            + ProcessIO.appleScriptQuote(
                launchCommand(pid: pid, lease: lease, seconds: seconds, uid: uid, program: script()))
            + " with administrator privileges"
    }
}
