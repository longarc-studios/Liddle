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
            local recorded
            [ -d "$lock" ] && [ ! -L "$lock" ] &&
            [ -f "$lock/owner" ] && [ ! -L "$lock/owner" ] &&
            IFS= read -r recorded < "$lock/owner" &&
            [ "$recorded" = "$lock_identity" ]
        }
        record_lock() {
            (set -C; printf '%s\\n' "$lock_identity" > "$lock/owner")
        }
        release_lock() {
            owns_lock || return 1
            /bin/rm -f "$lock/owner" && /bin/rmdir "$lock"
        }
        """

    static let energyFunctions = """
        read_modes() {
            local settings
            settings=$("$pmset" -g custom) || return 1
            printf '%s\\n' "$settings" | /usr/bin/awk '
                {
                    line=$0
                    sub(/^[ \\t\\r]+/, "", line)
                    sub(/[ \\t\\r]+$/, "", line)
                    if (line == "Battery Power:" || line == "AC Power:") {
                        source=(line == "Battery Power:" ? "b" : "c")
                        if (seen_source[source]++) bad=1
                        next
                    }
                    if (line ~ /:$/) { source=""; next }
                    n=split(line, field, /[ \\t\\r]+/)
                    key=field[1]
                    if (source == "" || (key != "lowpowermode" && key != "highpowermode")) next
                    if (n != 2 || (field[2] != "0" && field[2] != "1") || seen[source,key]++) {
                        bad=1
                        next
                    }
                    value[source,key]=field[2]
                }
                END {
                    if (bad || !seen["b","lowpowermode"] || !seen["c","lowpowermode"]) exit 1
                    printf "%s %s %s %s\\n", value["b","lowpowermode"],
                        (seen["b","highpowermode"] ? value["b","highpowermode"] : "-"),
                        value["c","lowpowermode"],
                        (seen["c","highpowermode"] ? value["c","highpowermode"] : "-")
                }'
        }
        set_mode() {
            case "$1:$2:$3" in
                -b:0:-|-b:1:-|-c:0:-|-c:1:-) "$pmset" "$1" lowpowermode "$2";;
                -b:0:0|-b:0:1|-b:1:0|-c:0:0|-c:0:1|-c:1:0)
                    "$pmset" "$1" lowpowermode "$2" highpowermode "$3";;
                *) return 1;;
            esac
        }
        restore_modes() {
            local current b_low b_high c_low c_high
            current=$(read_modes) || return 1
            set -- $original_modes
            [ "$#" = 4 ] || return 1
            b_low=$1; b_high=$2; c_low=$3; c_high=$4
            set -- $current
            # Preserve a recognizable mode change made outside this session.
            if [ "$force_mode_restore" = 1 ] || { [ "$1" = 1 ] && [ "$2" != 1 ]; }; then
                if [ "$1 $2" != "$b_low $b_high" ]; then
                    set_mode -b "$b_low" "$b_high" || return 1
                    current=$(read_modes) || return 1
                    set -- $current
                    [ "$1 $2" = "$b_low $b_high" ] || return 1
                fi
            elif [ "$1" = 1 ] && [ "$2" = 1 ]; then return 1
            fi
            current=$(read_modes) || return 1
            set -- $current
            if [ "$force_mode_restore" = 1 ] || { [ "$3" = 1 ] && [ "$4" != 1 ]; }; then
                if [ "$3 $4" != "$c_low $c_high" ]; then
                    set_mode -c "$c_low" "$c_high" || return 1
                    current=$(read_modes) || return 1
                    set -- $current
                    [ "$3 $4" = "$c_low $c_high" ] || return 1
                fi
            elif [ "$3" = 1 ] && [ "$4" = 1 ]; then return 1
            fi
        }
        """

    static func recoveryScript(commands: Commands, modes: PowerModeSnapshot? = nil) -> String {
        """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export LC_ALL=C
        umask 077
        pmset=\(ProcessIO.shellQuote(commands.pmset))
        ioreg=\(ProcessIO.shellQuote(commands.ioreg))
        lock=\(ProcessIO.shellQuote(commands.lock))
        original_modes=\(ProcessIO.shellQuote(modes?.canonical ?? ""))
        force_mode_restore=1
        \(lockFunctions)
        \(energyFunctions)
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
                if [ -n "$original_modes" ]; then restore_modes || exit 32; fi
                release_lock || exit 31
                exit 0
            fi
            /bin/sleep 0.1
        done
        exit 30
        """
    }

    public static func recoveryAppleScript(modes: PowerModeSnapshot? = nil) -> String {
        let command =
            "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash --noprofile --norc -c "
            + ProcessIO.shellQuote(recoveryScript(commands: Commands(), modes: modes))
        return "do shell script " + ProcessIO.appleScriptQuote(command) + " with administrator privileges"
    }

    static func script(commands: Commands) -> String {
        """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        export LC_ALL=C
        umask 077
        [ "$#" = 8 ] || exit 20
        app_pid="$1"
        lease="$2"
        duration="$3"
        owner="$4"
        b_low="$5"; b_high="$6"; c_low="$7"; c_high="$8"
        case "$b_low:$b_high" in 0:-|1:-|0:0|0:1|1:0) ;; *) exit 20;; esac
        case "$c_low:$c_high" in 0:-|1:-|0:0|0:1|1:0) ;; *) exit 20;; esac
        original_modes="$b_low $b_high $c_low $c_high"
        force_mode_restore=0
        pmset=\(ProcessIO.shellQuote(commands.pmset))
        ioreg=\(ProcessIO.shellQuote(commands.ioreg))
        lock=\(ProcessIO.shellQuote(commands.lock))
        \(lockFunctions)
        \(energyFunctions)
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
        # Both signals are regular 0600 files with one link and zero bytes.
        marker_identity="$owner:100600:1:0"
        valid_lease() {
            [ -f "$lease" ] && [ ! -L "$lease" ] || return 1
            local metadata modified age
            metadata=$(/usr/bin/stat -f '%u:%p:%l:%z:%m' "$lease" 2>/dev/null) || return 1
            [ "${metadata%:*}" = "$marker_identity" ] || return 1
            modified=${metadata##*:}
            age=$(( $(/bin/date +%s) - modified ))
            [ "$age" -ge -2 ] && [ "$age" -le 12 ]
        }
        read_power() {
            battery=$("$pmset" -g batt) || return 1
            next_power=${battery%%$'\\n'*}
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
        /bin/mkdir "$lock" || exit 25
        changed=0
        energy_changed=0
        low_power_applied=0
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
            if [ "$energy_changed" = 1 ]; then restore_modes || exit 32; fi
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
        [ "$(read_modes)" = "$original_modes" ] || exit 28
        # A source change during the profile read can put the Mac below reserve.
        read_power || exit 27
        power="$next_power"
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
            request="${lease%/*}/low-power-request"
            if [ "$low_power_applied" = 0 ] && [ -f "$request" ] && [ ! -L "$request" ]; then
                request_info=$(/usr/bin/stat -f '%u:%p:%l:%z' "$request" 2>/dev/null) || break
                [ "$request_info" = "$marker_identity" ] || break
                valid_lease || break
                [ "$(read_modes)" = "$original_modes" ] || break
                if [ "$b_low" != 1 ] || [ "$c_low" != 1 ]; then
                    energy_changed=1
                    [ "$b_low" = 1 ] || set_mode -b 1 "$([ "$b_high" = - ] && printf -- - || printf 0)" || break
                    valid_lease || break
                    [ "$c_low" = 1 ] || set_mode -c 1 "$([ "$c_high" = - ] && printf -- - || printf 0)" || break
                fi
                current_modes=$(read_modes) || break
                set -- $current_modes
                [ "$1" = 1 ] && [ "$2" != 1 ] && [ "$3" = 1 ] && [ "$4" != 1 ] || break
                low_power_applied=1
            elif [ "$low_power_applied" = 1 ]; then
                current_modes=$(read_modes) || break
                set -- $current_modes
                [ "$1" = 1 ] && [ "$2" != 1 ] && [ "$3" = 1 ] && [ "$4" != 1 ] || break
            fi
            [ "$(flag)" = Yes ] || break
            /bin/sleep 1
        done
        """
    }

    static func launchCommand(
        pid: Int32, lease: String, seconds: Int, uid: UInt32, modes: PowerModeSnapshot, program: String
    ) -> String {
        let guardCommand =
            "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash --noprofile --norc -c "
            + ProcessIO.shellQuote(program)
            + " -- \(pid) " + ProcessIO.shellQuote(lease) + " \(seconds) \(uid)"
            + " " + modes.arguments.map(ProcessIO.shellQuote).joined(separator: " ")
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

    public static func appleScript(
        pid: Int32, lease: String, seconds: Int, uid: UInt32, modes: PowerModeSnapshot
    ) -> String {
        "do shell script "
            + ProcessIO.appleScriptQuote(
                launchCommand(
                    pid: pid, lease: lease, seconds: seconds, uid: uid, modes: modes, program: script()))
            + " with administrator privileges"
    }
}
