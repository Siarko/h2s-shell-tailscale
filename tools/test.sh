#!/usr/bin/env bash
# Checks the stand-ins do what the module's end-to-end tests count on: module/tests/stand-in
# (tailscale, pkexec, curl, timeout, systemctl, openssl — the manifest's testPrograms, which the
# shell hands the module in module test mode) and tools/stand-in (xdg-open, nmcli: put on the
# lock bed's PATH for the shell's own use). Each is run by its absolute path, never through PATH — so
# the real tailscale (or pkexec, or curl) can never be the one that runs — with a private
# state directory, and nothing reaches a daemon or the network.
#
#   tools/test.sh     prints PASS / FAIL lines; exit 0 when all passed, 1 otherwise
set -uo pipefail

TOOLS=$(cd "$(dirname "$(readlink -f "$0")")" && pwd -P)
FIXTURES=$(cd "$TOOLS/../fixtures" && pwd -P)
STANDINS=$(cd "$TOOLS/../module/tests/stand-in" && pwd -P)
TS=$STANDINS/tailscale
PKEXEC=$STANDINS/pkexec
CURL=$STANDINS/curl
work=$(mktemp -d "${TMPDIR:-/tmp}/ts-standin.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
passed=0
failed=0

pass() { passed=$((passed + 1)); echo "  PASS: $1"; }
fail() { failed=$((failed + 1)); echo "  FAIL: $1"; }
check() { # check <description> <command…>: passes when the command succeeds
    local description=$1
    shift
    if "$@"; then pass "$description"; else fail "$description"; fi
}

# A fresh state for each scenario; TS_FAKE_* from the caller are dropped
fresh() {
    rm -rf "$work/state" "$work/log" "$work/pkexec.log"
    mkdir -p "$work/state"
    unset SSH_CLIENT
    unset TS_FAKE_CALLS TS_FAKE_STATE TS_FAKE_DAEMON TS_FAKE_OPERATOR TS_FAKE_ROOT TS_FAKE_PKEXEC TS_FAKE_BUS_END TS_FAKE_PING TS_FAKE_LOGIN_RESULT TS_FAKE_UP_DELAY TS_FAKE_UP_URL TS_FAKE_STATUS_HANG TS_FAKE_CERT_DELAY TS_FAKE_CERT_NOT_AFTER TS_FAKE_ASK_SECONDS TS_FAKE_FETCH_DELAY TS_FAKE_FETCH_STALL TS_FAKE_DELETE_HANG
    export TS_FAKE_STATE_DIR=$work/state TS_FAKE_LOG=$work/log TS_FAKE_PKEXEC_LOG=$work/pkexec.log
    export TS_FAKE_LOGIN_DELAY=0 TS_FAKE_USER=tester TS_FAKE_FIXTURES=$FIXTURES
}

# The pids of this run's processes (by the stand-ins' state directory in their environment)
# whose command line is exactly $1: what a stand-in left behind, never another process.
# (The braces: a process gone meanwhile fails the `<`, which the shell reports before a
# redirection of the same command applies)
own_processes() { own_processes_in "$work/state" "$1"; }
# own_processes_in <state dir> <command line>: the pids of the processes with that state dir
own_processes_in() {
    local file pid
    for file in $(grep -lzx "TS_FAKE_STATE_DIR=$1" /proc/[0-9]*/environ 2> /dev/null); do
        pid=${file#/proc/}; pid=${pid%/environ}
        [ "$({ tr '\0' ' ' < "/proc/$pid/cmdline"; } 2> /dev/null)" = "$2 " ] && echo "$pid"
    done
    return 0
}

backend() { "$TS" status --json | sed -n 's/^  "BackendState": "\(.*\)",$/\1/p'; }
pref() { "$TS" debug prefs | sed -n "s/^  \"$1\": \\(.*\\),\$/\\1/p"; }
run() { # run <stdout file> <stderr file> <command…> → the exit status in $status
    local out=$1 err=$2
    shift 2
    "$@" > "$out" 2> "$err"
    status=$?
}

echo "=== stand-in tailscale ==="
fresh
check "status --json replays the running fixture" cmp -s <("$TS" status --json) "$FIXTURES/status-running.json"
check "debug prefs replays the running prefs" cmp -s <("$TS" debug prefs) "$FIXTURES/prefs-running.json"
check "exit-node list replays its fixture" cmp -s <("$TS" exit-node list) "$FIXTURES/exit-node-list.txt"
check "exit-node suggest replays its fixture" cmp -s <("$TS" exit-node suggest) "$FIXTURES/exit-node-suggest.txt"
check "version works" grep -q '^1.104.4$' <("$TS" version)

# Read-only: every change denied with the real text, nothing changed
run "$work/out" "$work/err" "$TS" set --exit-node=peer4
check "read-only: set exits 1" test "$status" = 1
check "read-only: the real denial text" grep -q "^Access denied: prefs write access denied$" "$work/err"
check "read-only: the advice names the command as typed" grep -qF "Use 'sudo tailscale set --exit-node=peer4'." "$work/err"
check "read-only: nothing changed" test "$(pref ExitNodeID)" = '""'
run "$work/out" "$work/err" "$TS" switch --list
check "read-only: switch --list denied (profiles access denied)" grep -q "^Access denied: profiles access denied$" "$work/err"
run "$work/out" "$work/err" "$TS" logout
check "read-only: logout denied" grep -q "^Access denied: logout access denied$" "$work/err"
run "$work/out" "$work/err" "$TS" down
check "read-only: down denied, still running" test "$status" = 1 -a "$(backend)" = Running

# Operator: changes go through and show in status / prefs
export TS_FAKE_OPERATOR=1
run "$work/out" "$work/err" "$TS" set --accept-routes=false --shields-up --hostname=box
check "operator: set succeeds" test "$status" = 0
check "operator: RouteAll follows" test "$(pref RouteAll)" = false
check "operator: ShieldsUp follows" test "$(pref ShieldsUp)" = true
check "operator: Hostname follows" test "$(pref Hostname)" = '"box"'
run "$work/out" "$work/err" "$TS" set --exit-node=100.64.0.4
check "operator: an exit node by address" test "$status" = 0 -a "$(pref ExitNodeID)" = '"nPEER4CNTRL"'
check "operator: status shows the exit node" grep -q '"ExitNodeStatus"' <("$TS" status --json)
run "$work/out" "$work/err" "$TS" set --exit-node=
check "operator: no exit node" test "$(pref ExitNodeID)" = '""' -a "$(backend)" = Running
run "$work/out" "$work/err" "$TS" set --exit-node=nowhere
check "operator: an unknown exit node is an error" test "$status" = 1
run "$work/out" "$work/err" "$TS" set --nonsense
check "operator: an unknown flag is Go's flag error (one dash)" grep -q "flag provided but not defined: -nonsense" "$work/err"

# Sharing (step 3): set.go's composition of --advertise-routes and --advertise-exit-node
routes() { "$TS" debug prefs | awk '/^  "AdvertiseRoutes": null/ { print ""; exit } /^  "AdvertiseRoutes": \[/ { on = 1; next } on && /^  \]/ { print list; exit } on { gsub(/[ ",]/, ""); list = list (list == "" ? "" : ",") $0 }'; }
"$TS" set --advertise-routes=192.168.1.0/24,10.0.0.0/8
check "sharing: routes set, sorted by prefix length" test "$(routes)" = "10.0.0.0/8,192.168.1.0/24"
"$TS" set --advertise-exit-node
check "sharing: --advertise-exit-node alone keeps the routes" test "$(routes)" = "0.0.0.0/0,::/0,10.0.0.0/8,192.168.1.0/24"
"$TS" set --advertise-routes=192.168.2.0/24
check "sharing: --advertise-routes alone keeps the exit node" test "$(routes)" = "0.0.0.0/0,::/0,192.168.2.0/24"
"$TS" set --advertise-routes=
check "sharing: an empty --advertise-routes keeps the exit node" test "$(routes)" = "0.0.0.0/0,::/0"
run "$work/out" "$work/err" "$TS" set --exit-node=peer4
check "sharing: using an exit node while offering one is refused with the daemon's text" grep -qx "Cannot advertise an exit node and use an exit node at the same time." "$work/err"
"$TS" set --advertise-exit-node=false
check "sharing: --advertise-exit-node=false drops only the pair" test "$(routes)" = ""
"$TS" set --exit-node=peer4
run "$work/out" "$work/err" "$TS" set --advertise-exit-node
check "sharing: offering an exit node while using one is refused" test "$status" = 1 -a "$(routes)" = ""
"$TS" set --exit-node=
run "$work/out" "$work/err" "$TS" set --advertise-routes=192.168.1.5/24
check "sharing: host bits refused as the CLI does" grep -qx "192.168.1.5/24 has non-address bits set; expected 192.168.1.0/24" "$work/err"
run "$work/out" "$work/err" "$TS" set --advertise-routes=10.1.2.3
check "sharing: an address without a prefix refused" grep -qx '"10.1.2.3" is not a valid IP address or CIDR prefix' "$work/err"
run "$work/out" "$work/err" "$TS" set --advertise-tags=tag:x
check "sharing: --advertise-tags is not a flag of set (up only)" grep -qx "flag provided but not defined: -advertise-tags" "$work/err"
"$TS" set --advertise-routes=192.168.2.0/24 --advertise-exit-node
printf '192.168.2.0/24\n' > "$work/state/approved"
check "sharing: an approved route shows in Self's AllowedIPs and PrimaryRoutes" test "$("$TS" status --json | grep -c '"192.168.2.0/24"')" = 2
check "sharing: the exit node not approved: ExitNodeOption false" grep -q '^    "ExitNodeOption": false' <("$TS" status --json)
run "$work/out" "$work/err" "$TS" set --auto-update
check "sharing: auto-update refused as on NixOS" grep -qx "Auto-updates are not supported on this platform." "$work/err"
"$TS" set --relay-server-port=40000 --snat-subnet-routes=false --report-posture
check "sharing: relay port, SNAT, posture in prefs" test "$(pref RelayServerPort)|$(pref NoSNAT)|$(pref PostureChecking)" = "40000|true|true"
run "$work/out" "$work/err" env SSH_CLIENT="100.64.0.9 50000 22" "$TS" set --ssh
check "sharing: --ssh inside an SSH session over Tailscale aborts without a terminal" grep -qx "aborted, no changes made" "$work/err"
check "… nothing changed" test "$(pref RunSSH)" = false
run "$work/out" "$work/err" "$TS" set --ssh=maybe
check "operator: a bad boolean is refused" test "$status" = 2
run "$work/out" "$work/err" "$TS" down
check "operator: down → Stopped, WantRunning false" test "$(backend)" = Stopped -a "$(pref WantRunning)" = false
run "$work/out" "$work/err" "$TS" up
check "operator: bare up → Running again" test "$status" = 0 -a "$(backend)" = Running -a "$(pref WantRunning)" = true
run "$work/out" "$work/err" "$TS" up --accept-routes
check "up with a flag → the revert error" test "$status" = 1
check "up with a flag: the real revert text" cmp -s "$work/err" "$FIXTURES/stderr-up-accidental-revert.txt"
run "$work/out" "$work/err" "$TS" up --timeout=5s
check "up with any flag (even --timeout) → the revert error" grep -q "requires mentioning all" "$work/err"
check "switch --list --json replays its fixture" cmp -s <("$TS" switch --list --json) "$FIXTURES/switch-list.json"
check "switch --list replays the table" cmp -s <("$TS" switch --list) "$FIXTURES/switch-list.txt"
check "switch to another account: says so" grep -q "^Switching to account \"user1@example.org\"$" <("$TS" switch c3d4)
check "… and the list marks it" grep -q "user1@example.org\*$" <("$TS" switch --list)
check "… its own status (the work tailnet)" grep -q "example-org.ts.net" <("$TS" status --json)
check "… its login in the prefs" grep -q "\"LoginName\": \"user1@example.org\"" <("$TS" debug prefs)
"$TS" set --nickname=office --hostname=box > /dev/null
check "set --nickname names the account in use" grep -q "\"nickname\": \"office\"" <("$TS" switch --list --json)
check "set --hostname renames this computer in status" grep -q "\"HostName\": \"box\"" <("$TS" status --json)
"$TS" login > /dev/null 2>&1
check "login while logged in adds an account (e5f6), in use" grep -q "^e5f6 .*user2@example.net\*$" <("$TS" switch --list)
"$TS" switch remove c3d4
check "switch remove drops an account" test "$("$TS" switch --list | grep -c c3d4)" = 0
printf "a1b2\n" > "$work/state/current"; printf "running\n" > "$work/state/scenario"
TS_FAKE_LOGIN_SAME=1 "$TS" login > /dev/null 2>&1
check "login with the same account: back on its own profile" grep -q "user1@example.com\*$" <("$TS" switch --list)
check "… with login's defaults (accept routes off): the old prefs lost" grep -q "\"RouteAll\": false" <("$TS" debug prefs)
run "$work/out" "$work/err" "$TS" switch zz99
check "switch to an unknown account fails with the source's text" grep -q 'No profile named "zz99"' "$work/err"

# Logging out, logging in: the URL first, then success after the delay
run "$work/out" "$work/err" "$TS" logout
check "logout → NeedsLogin, LoggedOut" test "$(backend)" = NeedsLogin -a "$(pref LoggedOut)" = true
TS_FAKE_LOGIN_DELAY=1 "$TS" login > "$work/out" 2> "$work/err" &
login_pid=$!
sleep 0.4
check "login: the auth URL is printed before success" grep -q "https://login.tailscale.com/a/REDACTED" "$work/err"
check "login: meanwhile status says NeedsLogin with an AuthURL" grep -q '"AuthURL": "https://' <("$TS" status --json)
wait "$login_pid"
check "login: then Success." grep -q "^Success.$" "$work/err"
check "login: then Running, logged in" test "$(backend)" = Running -a "$(pref LoggedOut)" = false
run "$work/out" "$work/err" "$TS" logout
run "$work/out" "$work/err" env TS_FAKE_LOGIN_RESULT=fail "$TS" login
check "a failing login ends in an error, still logged out" test "$status" = 1 -a "$(backend)" = NeedsLogin
run "$work/out" "$work/err" "$TS" login --force-reauth
check "login with a flag is refused by the stand-in" test "$status" = 2

# Becoming the operator: allowed after `set --operator=<the user>` (done as root)
fresh
run "$work/out" "$work/err" env TS_FAKE_ROOT=1 "$TS" set --operator=tester
check "set --operator as root succeeds" test "$status" = 0
check "prefs show the operator" test "$(pref OperatorUser)" = '"tester"'
run "$work/out" "$work/err" "$TS" set --shields-up
check "as the operator, set needs no root" test "$status" = 0
run "$work/out" "$work/err" env TS_FAKE_USER=someone "$TS" set --shields-up
check "another user is still denied" test "$status" = 1

# Daemon down
fresh
run "$work/out" "$work/err" env TS_FAKE_DAEMON=down "$TS" status --json
check "daemon down: status fails with the real text" test "$status" = 1
check "daemon down: the text" cmp -s "$work/err" "$FIXTURES/stderr-not-running.txt"
check "daemon down: version still works" env TS_FAKE_DAEMON=down "$TS" version > /dev/null

# Scenarios
for scenario in stopped starting needs-login needs-machine-auth exit-node exit-node-offline key-expiring key-expired health-warnings update-available rich; do
    check "scenario $scenario replays its fixture" cmp -s <(TS_FAKE_STATE=$scenario "$TS" status --json) "$FIXTURES/status-$scenario.json"
done
check "scenario rich: prefs-rich" cmp -s <(TS_FAKE_STATE=rich "$TS" debug prefs) "$FIXTURES/prefs-rich.json"

# Others the module runs
check "ping replays pongs" grep -q "^pong from" <("$TS" ping --c=3 --timeout=5s laptop)
run "$work/out" "$work/err" env TS_FAKE_PING=timeout "$TS" ping --c=3 old-desktop
check "ping timeout: exit 1, no reply" test "$status" = 1
check "netcheck replays the real shape (a comment, then JSON)" cmp -s <("$TS" netcheck --format=json 2> /dev/null) "$FIXTURES/netcheck-real.json"
check "dns status --json replays its fixture" cmp -s <("$TS" dns status --json) "$FIXTURES/dns-status.json"
check "debug derp-map replays its fixture" cmp -s <("$TS" debug derp-map) "$FIXTURES/derp-map.json"
check "version --json replays its fixture" cmp -s <("$TS" version --json) "$FIXTURES/version.json"
printf 'a' > "$work/a"; printf 'bb' > "$work/with space"
run "$work/out" "$work/err" "$TS" file cp -- "$work/a" "$work/with space" 100.64.0.4:
check "file cp as a non-operator: the LocalAPI's denial" grep -q "^Access denied: file access denied$" "$work/err"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 TS_FAKE_BUS_FILE="$work/bus-out" "$TS" file cp -- "$work/a" "$work/with space" 100.64.0.4:
check "file cp as the operator: ok, both files at the stand-in daemon" test "$status" = 0 -a -f "$TS_FAKE_STATE_DIR/sent/with space"
check "file cp: paths arrive as separate arguments (after --)" grep -qF "file cp -- $work/a $work/with space 100.64.0.4:" "$work/log"
check "file cp: OutgoingFiles on the bus, finished and succeeded" grep -q '"PeerID":"nPEER4CNTRL","Name":"with space".*"Finished":true,"Succeeded":true' "$work/bus-out"
# TS_FAKE_SEND_STALL: that file holds after its first bus line, until killed or released
waitfor() { # waitfor <command…>: up to 10 s, looking every 0.1 s
    local i
    for i in $(seq 100); do
        "$@" && return 0
        sleep 0.1
    done
    return 1
}
rm -rf "$TS_FAKE_STATE_DIR/sent"
env TS_FAKE_OPERATOR=1 TS_FAKE_SEND_STALL=a TS_FAKE_BUS_FILE="$work/bus-stall" "$TS" file cp -- "$work/a" 100.64.0.10: > /dev/null 2>&1 &
stalled=$!
check "file cp, the stalled file: its first bus line, for its own peer" waitfor grep -qs '"PeerID":"nPEER10CNTRL","Name":"a",.*"Sent":0,"Finished":false' "$work/bus-stall"
check "… still running, nothing finished" test -d "/proc/$stalled" -a ! -f "$TS_FAKE_STATE_DIR/sent/a"
touch "$TS_FAKE_STATE_DIR/send-release"
wait "$stalled"
status=$?
check "… released: goes on and finishes" test "$status" = 0 -a -f "$TS_FAKE_STATE_DIR/sent/a"
check "… its last line finished and succeeded" grep -q '"Name":"a",.*"Finished":true,"Succeeded":true' "$work/bus-stall"
rm -f "$TS_FAKE_STATE_DIR/send-release" "$TS_FAKE_STATE_DIR/sent/a"
# A held send whose state dir goes (a test removed its directory) ends by itself
mkdir -p "$work/state-gone"
: > "$work/bus-gone"
env TS_FAKE_OPERATOR=1 TS_FAKE_STATE_DIR="$work/state-gone" TS_FAKE_SEND_STALL=a TS_FAKE_BUS_FILE="$work/bus-gone" "$TS" file cp -- "$work/a" 100.64.0.4: > /dev/null 2>&1 &
stalled=$!
check "a held send, its state dir removed …" waitfor grep -qs '"Finished":false' "$work/bus-gone"
rm -rf "$work/state-gone"
gone() { ! kill -0 "$1" 2> /dev/null; }
check "… ends by itself, nothing finished" waitfor gone "$stalled"
wait "$stalled" 2> /dev/null
check "… no finished line" test "$(grep -c '"Finished":true' "$work/bus-gone")" = 0
# One file to many devices at once, again and again (the module sends a file to several
# devices side by side): every copy arrives, none fails on another's ("File exists")
head -c 2000000 /dev/zero > "$work/big"
side_by_side_failed=0
for round in $(seq 200); do
    rm -rf "$TS_FAKE_STATE_DIR/sent"
    pids=()
    for peer in $(seq 16); do
        env TS_FAKE_OPERATOR=1 "$TS" file cp -- "$work/big" "100.64.0.$peer:" > /dev/null 2>> "$work/err-side" &
        pids+=($!)
    done
    for pid in "${pids[@]}"; do wait "$pid" || side_by_side_failed=$((side_by_side_failed + 1)); done
done
check "one file to 16 devices at once, 200 times: every send ok ($side_by_side_failed failed)" test "$side_by_side_failed" = 0
check "… the file arrived whole, nothing left aside in sent/" test "$(ls -A "$TS_FAKE_STATE_DIR/sent")" = big -a "$(wc -c < "$TS_FAKE_STATE_DIR/sent/big")" = 2000000
rm -rf "$TS_FAKE_STATE_DIR/sent" "$work/big"
: > "$work/bus-stall"
env TS_FAKE_OPERATOR=1 TS_FAKE_SEND_STALL=a TS_FAKE_BUS_FILE="$work/bus-stall" "$TS" file cp -- "$work/a" 100.64.0.4: > /dev/null 2>&1 &
stalled=$!
check "a stalled file cp: its first line" waitfor grep -qs '"Name":"a",.*"Finished":false' "$work/bus-stall"
kill -TERM "$stalled"
wait "$stalled"
status=$?
check "… TERM ends it (143), nothing sent, no finished line" test "$status" = 143 -a ! -f "$TS_FAKE_STATE_DIR/sent/a" -a "$(grep -c '"Finished":true' "$work/bus-stall")" = 0
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$TS" file cp -- "$work" 100.64.0.4:
check "file cp of a folder: refused as the CLI does" grep -q "^directories not supported$" "$work/err"
run "$work/out" "$work/err" "$TS" file cp /tmp/a laptop
check "file cp without the colon fails" test "$status" = 1
run "$work/out" "$work/err" "$TS" file get /tmp/inbox
check "file get denied read-only" grep -q "^Access denied: file access denied$" "$work/err"
check "debug watch-ipn replays the pretty bus" cmp -s <("$TS" debug watch-ipn --initial) "$FIXTURES/bus-pretty.txt"
check "serve status --json" grep -q '{}' <("$TS" serve status --json)
check "lock status" grep -q "NOT enabled" <("$TS" lock status)
check "every call was logged" test "$(wc -l < "$work/log")" -gt 10

echo "=== stand-in tailscale: serve, funnel (step 5) ==="
# Valid JSON (perl's JSON::PP, part of perl; without perl the check passes on a brace)
valid_json() { if command -v perl > /dev/null; then perl -MJSON::PP -e 'local $/; JSON::PP->new->decode(<STDIN>)' 2> /dev/null; else grep -q '^[{[]'; fi; }
serve_json() { "$TS" serve status --json; }
fresh
check "serve status --json with nothing served: {}" test "$(serve_json)" = "{}"
check "serve status (text) with nothing served" grep -qx "No serve config" <("$TS" serve status)
check "funnel status --json: the same config" test "$("$TS" funnel status --json)" = "{}"
run "$work/out" "$work/err" env TS_FAKE_DAEMON=down "$TS" serve status --json
check "serve status: the daemon down → its text" test "$status" = 1 -a "$(head -c 6 "$work/err")" = "Failed"
# Running, but HTTPS not enabled: the CLI prints control's text and link and exits 0, unchanged
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$TS" serve --bg --yes --https=443 3000
check "HTTPS not enabled: exit 0 with the enable link" test "$status" = 0
check "… the enable link on stdout" grep -q "https://login.tailscale.com/f/serve?node=REDACTED" "$work/out"
check "… nothing changed" test "$(serve_json)" = "{}"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$TS" funnel --bg 3000
check "funnel without HTTPS: NodeCanFunnel's text, exit 1" test "$status" = 1 -a "$(cat "$work/err")" = "Funnel not available; HTTPS must be enabled. See https://tailscale.com/s/https."
printf 'https\n' > "$work/state/caps"
check "caps file: added to Self's CapMap" grep -q '^      "https": null,$' <("$TS" status --json)
check "… status still valid JSON" valid_json < <("$TS" status --json)
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$TS" funnel --bg 3000
check "funnel without the funnel attribute: its text" grep -qxF 'Funnel not available; "funnel" node attribute not set. See https://tailscale.com/s/no-funnel.' "$work/err"
printf 'https\nfunnel\nhttps://tailscale.com/cap/funnel-ports?ports=8443,10000-10010\n' > "$work/state/caps"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$TS" funnel --bg --https=8443 3000
check "funnel ports without 443: refused for 443 (whatever port was asked, as the CLI)" grep -qx "port 443 is not allowed for funnel; allowed ports are: 8443,10000-10010" "$work/err"
check "… exit 1, nothing changed" test "$status" = 1 -a "$(serve_json)" = "{}"
rm -f "$work/state/caps"

# The scenario "serve": status-serve.json (HTTPS, Funnel on 443, 8443, 10000; a cert domain)
fresh
printf 'serve\n' > "$work/state/scenario"
check "scenario serve replays status-serve.json" cmp -s <("$TS" status --json) "$FIXTURES/status-serve.json"
check "scenario serve: the running prefs" cmp -s <("$TS" debug prefs) "$FIXTURES/prefs-running.json"
run "$work/out" "$work/err" "$TS" serve --bg --https=443 3000
check "serve as a non-operator: the CLI-wrapped denial" grep -qx "sending serve config: Access denied: serve config denied" "$work/err"
check "… the advice with the command as typed" grep -qF "Use 'sudo tailscale serve --bg --https=443 3000'." "$work/err"
check "… exit 1, nothing changed" test "$status" = 1 -a "$(serve_json)" = "{}"
export TS_FAKE_OPERATOR=1
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=443 3000
check "serve a port: ok" test "$status" = 0
check "… messageForPort's text" cmp -s "$work/out" <(printf 'Available within your tailnet:\n\nhttps://self.example-tailnet.ts.net/\n|-- proxy http://127.0.0.1:3000\n\nServe started and running in the background.\nTo disable the proxy, run: tailscale serve --https=443 off\n')
"$TS" serve --bg --yes --https=443 --set-path=/api http://127.0.0.1:8080 > /dev/null
check "a second mount: serve-proxy.json exactly" cmp -s <(serve_json) "$FIXTURES/serve-proxy.json"
check "serve status (text): the tree" grep -qx '|-- /api proxy http://127.0.0.1:8080' <("$TS" serve status)
run "$work/out" "$work/err" "$TS" funnel --bg --yes --https=8443 text:hello
check "funnel a port: Available on the internet" test "$status" = 0 -a "$(head -n 1 "$work/out")" = "Available on the internet:"
check "… AllowFunnel true for it" grep -q '"self.example-tailnet.ts.net:8443": true' <(serve_json)
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=8443 text:hello
check "serve over a funnelled port: the CLI's odd 'Removing Funnel' line" grep -qx "Removing Funnel for self.example-tailnet.ts.net:self.example-tailnet.ts.net:8443" "$work/err"
check "… AllowFunnel gone (an empty map omitted)" test "$(serve_json | grep -c AllowFunnel)" = 0
check "… valid JSON throughout" valid_json < <(serve_json)
"$TS" serve --bg --yes --tcp=2222 22 > "$work/out"
check "tcp: TCPForward 127.0.0.1:22" grep -q '"TCPForward": "127.0.0.1:22"' <(serve_json)
check "tcp: the message lists the addresses" grep -qxF '|-- tcp://[fd7a:115c:a1e0::1]:2222' "$work/out"
"$TS" serve --bg --yes --tls-terminated-tcp=5432 tcp://127.0.0.1:5432 > /dev/null
check "tls-terminated-tcp: TerminateTLS the host" grep -q '"TerminateTLS": "self.example-tailnet.ts.net"' <(serve_json)
check "TCP ports sorted as Go sorts map keys (as strings)" test "$(serve_json | grep -o '^    "[0-9]*"' | tr -d ' "' | paste -sd ,)" = "2222,443,5432,8443"
run "$work/out" "$work/err" "$TS" serve --bg --yes --tcp=443 22
check "conflict: TCP on a web port" grep -qx "error: failed to apply TCP serve: cannot serve TCP; already serving web on 443 for self.example-tailnet.ts.net" "$work/err"
# shellcheck disable=SC2016 # the CLI's backquotes, literally
check "… the help hint, exit 1" test "$status" = 1 -a "$(tail -n 1 "$work/err")" = 'try `tailscale serve --help` for usage info'
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=2222 3000
check "conflict: web on a TCP port" grep -qx "error: failed apply web serve: cannot serve web; already serving TCP" "$work/err"
run "$work/out" "$work/err" "$TS" serve --bg --yes --tcp=2223 tcp://example.com
check "tcp target without a port" grep -qF 'TCP target "tcp://example.com" must include a port' "$work/err"
run "$work/out" "$work/err" "$TS" serve --bg --yes /nonexistent/x
check "a path that does not exist: invalid path" grep -qx "error: failed apply web serve: invalid path" "$work/err"
before=$(serve_json)
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=9443 "$work"
check "a path, not root: the LocalAPI's 401, nothing saved" test "$status" = 1 -a "$(serve_json)" = "$before"
check "… its text" grep -qx "sending serve config: 401 Unauthorized: must be root, or be an operator and able to run 'sudo tailscale' to serve a path or Unix socket" "$work/err"
run "$work/out" "$work/err" "$PKEXEC" "$TS" serve --bg --yes --https=9443 --set-path=/share "$work"
check "a path as root: a directory mount ends in /" grep -q '"/share/": {' <(serve_json)
"$PKEXEC" "$TS" serve --bg --yes --https=9443 off > /dev/null
run "$work/out" "$work/err" "$TS" serve 3000
check "foreground serve: not replayed (exit 2)" test "$status" = 2
run "$work/out" "$work/err" "$TS" serve 3000 --bg
check "a flag after the target: invalid argument format (Go's flag parsing)" grep -qx "Error: invalid argument format" "$work/err"
run "$work/out" "$work/err" "$TS" serve --bg a b c
check "three arguments: invalid number" grep -qx "Error: invalid number of arguments (3)" "$work/err"
run "$work/out" "$work/err" "$TS" serve --bg --https=443 --tcp=22 3000
check "two listener types refused" grep -qx "error: cannot serve multiple types for a single mount point" "$work/err"
run "$work/out" "$work/err" env TS_FAKE_STATE=stopped "$TS" serve --bg 3000
check "stopped: 'Tailscale is stopped.', exit 1" test "$status" = 1 -a "$(cat "$work/err")" = "Tailscale is stopped."
# Turning off
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=443 --set-path=/nope off
check "off: a mount that does not exist" grep -qx "error: failed to remove web serve: handler does not exist" "$work/err"
"$TS" serve --bg --yes --https=443 --set-path=/api off
check "off with --set-path: only that mount" test "$(serve_json | grep -c '"/api"')|$(serve_json | grep -c '"Proxy": "http://127.0.0.1:3000"')" = "0|1"
"$TS" funnel --bg --yes 3000 > /dev/null
"$TS" serve --bg --https=443 --set-path=/b 3001 > /dev/null 2>&1
"$TS" funnel --bg 3000 > /dev/null
run "$work/out" "$work/err" "$TS" serve --bg --https=443 off
check "off, several mounts, no --yes, no terminal: prompt.YesNo's default (yes) — all gone" test "$status" = 0 -a "$(serve_json | grep -c 'self.example-tailnet.ts.net:443')" = 0
check "… the port's listener and Funnel went with the last mount" test "$(serve_json | grep -c '"443"')" = 0
run "$work/out" "$work/err" "$TS" serve --bg --tcp=9999 off
check "tcp off without a forwarder" grep -qx "error: failed to remove TCP serve: serve config does not exist" "$work/err"
"$TS" serve --bg --tcp=2222 off
check "tcp off: the forwarder gone" test "$(serve_json | grep -c 2222)" = 0
# Shields up: the daemon refuses any config with Funnel on
"$TS" set --shields-up
run "$work/out" "$work/err" "$TS" funnel --bg --yes 3000
check "funnel under shields-up: the daemon's text, exit 1" test "$status" = 1
check "… its text" grep -qx "sending serve config: updating config: Unable to turn on Funnel while shields-up is enabled" "$work/err"
check "… nothing saved" test "$(serve_json | grep -c AllowFunnel)" = 0
"$TS" set --shields-up=false
run "$work/out" "$work/err" env -u TS_FAKE_OPERATOR "$TS" serve reset
check "reset as a non-operator: denied" grep -qx "sending serve config: Access denied: serve config denied" "$work/err"
"$TS" serve reset
check "reset: {}" test "$(serve_json)" = "{}"
# Seeded configs (raw JSON in the state dir)
for fixture in serve-proxy serve-funnel serve-tcp serve-path serve-rich serve-empty; do
    cp "$FIXTURES/$fixture.json" "$work/state/serve.json"
    check "seeded $fixture.json: status --json prints it unchanged" cmp -s <(serve_json) "$FIXTURES/$fixture.json"
    check "… valid JSON" valid_json < "$FIXTURES/$fixture.json"
done
cp "$FIXTURES/serve-funnel.json" "$work/state/serve.json"
"$TS" serve --bg --yes --https=8443 text:bye 2> "$work/err" > /dev/null
check "seeded serve-funnel: a change applies (AllowFunnel false for 8443 → removed, with the line)" grep -qx "Removing Funnel for self.example-tailnet.ts.net:self.example-tailnet.ts.net:8443" "$work/err"
check "… the rest kept" grep -q '"self.example-tailnet.ts.net:443": true' <(serve_json)
cp "$FIXTURES/serve-rich.json" "$work/state/serve.json"
run "$work/out" "$work/err" "$TS" serve --bg --yes --https=443 3000
check "seeded serve-rich (Services, Foreground, Redirect, an unknown field): changes refused, exit 2" test "$status" = 2
check "… says why" grep -q "changes not replayed" "$work/err"
check "… unchanged" cmp -s <(serve_json) "$FIXTURES/serve-rich.json"
"$TS" serve reset
check "… reset still replaces it" test "$(serve_json)" = "{}"
unset TS_FAKE_OPERATOR

echo "=== stand-in tailscale: cert (step 5) ==="
fresh
mkdir -p "$work/certs"
run "$work/out" "$work/err" "$TS" cert --cert-file="$work/certs/c.crt" --key-file="$work/certs/c.key" self.example-tailnet.ts.net
check "cert as a non-operator: cert access denied" test "$status" = 1
check "… its text" grep -qx "Access denied: cert access denied" "$work/err"
export TS_FAKE_OPERATOR=1
run "$work/out" "$work/err" "$TS" cert --cert-file="$work/certs/c.crt" --key-file="$work/certs/c.key" self.example-tailnet.ts.net
check "cert without cert domains: the daemon's 500" grep -qx "500 Internal Server Error: your Tailscale account does not support getting TLS certs" "$work/err"
printf 'self.example-tailnet.ts.net\nalias.example-tailnet.ts.net\n' > "$work/state/cert-domains"
check "cert-domains file: status's CertDomains" test "$("$TS" status --json | grep -A2 '"CertDomains"' | tail -n 1 | tr -d ' ')" = '"alias.example-tailnet.ts.net"'
check "… still valid JSON" valid_json < <("$TS" status --json)
run "$work/out" "$work/err" "$TS" cert --cert-file="$work/certs/c.crt" --key-file="$work/certs/c.key" other.example.com
check "cert for another domain: Go's %q list" grep -qxF '500 Internal Server Error: invalid domain "other.example.com"; must be one of ["self.example-tailnet.ts.net" "alias.example-tailnet.ts.net"]' "$work/err"
check "… nothing written" test ! -e "$work/certs/c.crt"
run "$work/out" "$work/err" env TS_FAKE_CERT_NOT_AFTER="Mar  1 00:00:00 2027 GMT" "$TS" cert --cert-file="$work/certs/c.crt" --key-file="$work/certs/c.key" --min-validity=720h self.example-tailnet.ts.net
check "cert: ok, both written" test "$status" = 0
check "… Wrote public cert" grep -qx "Wrote public cert to $work/certs/c.crt" "$work/out"
check "… Wrote private key" grep -qx "Wrote private key to $work/certs/c.key" "$work/out"
check "… cert 0644, key 0600" test "$(stat -c %a "$work/certs/c.crt")/$(stat -c %a "$work/certs/c.key")" = "644/600"
check "… the stand-in PEM with the expiry" grep -qx "STAND-IN self.example-tailnet.ts.net notAfter=Mar  1 00:00:00 2027 GMT" "$work/certs/c.crt"
check "… no temp file left" test "$(find "$work/certs" -mindepth 1 | wc -l)" = 2
run "$work/out" "$work/err" env TS_FAKE_CERT_NOT_AFTER="Mar  1 00:00:00 2027 GMT" "$TS" cert --cert-file="$work/certs/c.crt" --key-file="$work/certs/c.key" self.example-tailnet.ts.net
check "cert again, the same: unchanged" grep -qx "Public cert unchanged at $work/certs/c.crt" "$work/out"
check "… key unchanged too" grep -qx "Private key unchanged at $work/certs/c.key" "$work/out"
(cd "$work/certs" && "$TS" cert self.example-tailnet.ts.net > /dev/null)
check "cert without file flags: DOMAIN.crt / DOMAIN.key in the working directory" test -f "$work/certs/self.example-tailnet.ts.net.crt" -a -f "$work/certs/self.example-tailnet.ts.net.key"
start=$SECONDS
TS_FAKE_CERT_DELAY=1 "$TS" cert --cert-file="$work/certs/d.crt" --key-file="$work/certs/d.key" self.example-tailnet.ts.net > /dev/null
check "TS_FAKE_CERT_DELAY: it takes its time" test $((SECONDS - start)) -ge 1
printf 'serve\n' > "$work/state/scenario"; rm -f "$work/state/cert-domains"
run "$work/out" "$work/err" "$TS" cert --cert-file="$work/certs/e.crt" --key-file="$work/certs/e.key" self.example-tailnet.ts.net
check "scenario serve: its CertDomains allow the cert" test "$status" = 0 -a -f "$work/certs/e.crt"
unset TS_FAKE_OPERATOR

echo "=== stand-in openssl (step 5) ==="
OPENSSL=$STANDINS/openssl
run "$work/out" "$work/err" "$OPENSSL" x509 -noout -enddate -in "$work/certs/c.crt"
check "openssl x509 -enddate: notAfter from the stand-in cert" test "$status" = 0 -a "$(cat "$work/out")" = "notAfter=Mar  1 00:00:00 2027 GMT"
run "$work/out" "$work/err" "$OPENSSL" x509 -noout -enddate -in "$work/certs/c.key"
check "a file without it: unable to load certificate, exit 1" test "$status" = 1 -a "$(cat "$work/err")" = "unable to load certificate"
run "$work/out" "$work/err" "$OPENSSL" x509 -noout -enddate -in "$work/certs/none"
check "no file: the same" test "$status" = 1
run "$work/out" "$work/err" "$OPENSSL" req -new
check "anything else: not replayed (exit 2)" test "$status" = 2
check "openssl: logged" grep -q "^openssl x509 -noout -enddate -in " "$work/log"

echo "=== stand-in tailscale: lock status (step 5) ==="
fresh
check "lock status --json, lock off: lock-disabled.json" cmp -s <("$TS" lock status --json) "$FIXTURES/lock-disabled.json"
run "$work/out" "$work/err" env TS_FAKE_LOCK_FAIL=2 "$TS" lock status --json
check "TS_FAKE_LOCK_FAIL=2: the first call fails (exit 1, nothing on stdout)" test "$status" = 1 -a ! -s "$work/out"
run "$work/out" "$work/err" env TS_FAKE_LOCK_FAIL=2 "$TS" lock status --json
check "… so does the second" test "$status" = 1
run "$work/out" "$work/err" env TS_FAKE_LOCK_FAIL=2 "$TS" lock status --json
check "… the third answers" test "$status" = 0
check "… with the lock's JSON" cmp -s "$work/out" "$FIXTURES/lock-disabled.json"
rm -f "$work/state/lock-failed"
check "lock status: the real first line" test "$("$TS" lock status | head -n 1)" = "Tailnet Lock is NOT enabled."
cp "$FIXTURES/lock-signed.json" "$work/state/lock.json"
check "lock.json: printed by lock status --json" cmp -s <("$TS" lock status --json) "$FIXTURES/lock-signed.json"
check "lock signed: ENABLED, accessible" test "$("$TS" lock status | head -n 1)" = "Tailnet Lock is ENABLED."
check "… accessible" grep -q "^This node is accessible under Tailnet Lock" <("$TS" lock status)
check "… its own key marked (self)" grep -qP '^\ttlpub:0{63}1\t1\t\(self\)$' <("$TS" lock status)
cp "$FIXTURES/lock-locked-out.json" "$work/state/lock.json"
check "lock locked out: the LOCKED OUT line" grep -q "^This node is LOCKED OUT by Tailnet Lock" <("$TS" lock status)
check "… the filtered peer listed" grep -qP '^\tpeer3.example-tailnet.ts.net.\t100.64.0.3,fd7a:115c:a1e0::3\tnPEER3CNTRL\tnodekey:peer3$' <("$TS" lock status)
for fixture in lock-disabled lock-signed lock-locked-out; do
    check "$fixture.json is valid JSON" valid_json < "$FIXTURES/$fixture.json"
done
run "$work/out" "$work/err" "$TS" lock sign nodekey:x
check "other lock commands: not replayed (exit 2)" test "$status" = 2
run "$work/out" "$work/err" "$TS" lock status extra
check "lock status with an argument: the CLI's error" test "$status" = 1 -a "$(cat "$work/err")" = "tailscale lock status: unexpected argument"

echo "=== stand-in pkexec ==="
fresh
run "$work/out" "$work/err" "$PKEXEC" "$TS" set --shields-up
check "ok: runs the program as root (the change goes through)" test "$status" = 0 -a "$(pref ShieldsUp)" = true
check "ok: logs the argv" grep -qP "^pkexec\t$TS\tset\t--shields-up$" "$work/pkexec.log"
run "$work/out" "$work/err" env TS_FAKE_PKEXEC=dismiss "$PKEXEC" "$TS" down
check "dismiss: exit 126, nothing run" test "$status" = 126 -a "$(backend)" = Running
run "$work/out" "$work/err" env TS_FAKE_PKEXEC=no-agent "$PKEXEC" "$TS" down
check "no-agent: exit 127" test "$status" = 127
run "$work/out" "$work/err" "$PKEXEC" tailscale down
check "a relative program name is refused (127)" test "$status" = 127 -a "$(backend)" = Running
start=$SECONDS
TS_FAKE_PKEXEC=ask "$PKEXEC" "$TS" down > /dev/null 2> "$work/err" &
pk_pid=$!
sleep 0.3
check "ask: still asking after 0.3 s, nothing printed" kill -0 "$pk_pid"
check "… nothing printed" test ! -s "$work/err"
kill -TERM "$pk_pid"
wait "$pk_pid"
check "ask: TERM ends it with 126 at once, nothing run" test $? = 126 -a $((SECONDS - start)) -lt 5 -a "$(backend)" = Running
check "… no sleep left behind" test -z "$(own_processes "sleep 30")"
run "$work/out" "$work/err" env TS_FAKE_PKEXEC=ask TS_FAKE_ASK_SECONDS=1 "$PKEXEC" "$TS" down
check "ask: unanswered, dismissed (126) after TS_FAKE_ASK_SECONDS" test "$status" = 126 -a "$(backend)" = Running

echo "=== the caller's name from the state dir; each call's own path ==="
fresh
printf 'OperatorUser=someone\n' >> "$work/state/prefs"
run "$work/out" "$work/err" "$TS" set --shields-up=true
check "another user is the operator: a change is denied" test "$status" = 1 -a "$(pref ShieldsUp)" != true
run "$work/out" "$work/err" "$CURL" -sS --fail --unix-socket /s "http://local-tailscaled.sock/localapi/v0/files/"
check "… and so is the inbox (403: exit 22)" test "$status" = 22
echo someone > "$work/state/user"
run "$work/out" "$work/err" "$TS" set --shields-up=true
check "the state dir's \"user\" file names the caller (it wins over TS_FAKE_USER): the change goes through" test "$status" = 0 -a "$(pref ShieldsUp)" = true
run "$work/out" "$work/err" "$CURL" -sS --fail --unix-socket /s "http://local-tailscaled.sock/localapi/v0/files/"
check "… the inbox too" test "$status" = 0
run "$work/out" "$work/err" env TS_FAKE_CALLS="$work/calls" "$PKEXEC" "$STANDINS/timeout" 5 "$TS" version
check "TS_FAKE_CALLS: each stand-in adds its own path" test "$(cat "$work/calls" 2> /dev/null | tr '\n' ' ')" = "$PKEXEC $STANDINS/timeout $TS "

echo "=== stand-in curl ==="
fresh
check "the bus lines, as scripted" cmp -s <("$CURL" -sN --unix-socket /var/run/tailscale/tailscaled.sock "http://local-tailscaled.sock/localapi/v0/watch-ipn-bus?mask=11414") "$FIXTURES/bus-lines.jsonl"
run "$work/out" "$work/err" env TS_FAKE_BUS_END=die "$CURL" --unix-socket /s "http://local-tailscaled.sock/localapi/v0/watch-ipn-bus"
check "die: the lines, then exit 56" test "$status" = 56 -a "$(wc -l < "$work/out")" = "$(wc -l < "$FIXTURES/bus-lines.jsonl")"
run "$work/out" "$work/err" env TS_FAKE_DAEMON=down "$CURL" --unix-socket /s "http://local-tailscaled.sock/localapi/v0/watch-ipn-bus"
check "daemon down: exit 7" test "$status" = 7
run "$work/out" "$work/err" "$CURL" "http://local-tailscaled.sock/localapi/v0/watch-ipn-bus"
check "without --unix-socket: exit 7" test "$status" = 7
run "$work/out" "$work/err" "$CURL" --unix-socket /s "http://local-tailscaled.sock/localapi/v0/status"
check "another URL: exit 22" test "$status" = 22
start=$SECONDS
run "$work/out" "$work/err" env TS_FAKE_BUS_DELAY=0.1 TS_FAKE_BUS_END=hold TS_FAKE_BUS_HOLD=1 "$CURL" --unix-socket /s "http://x/localapi/v0/watch-ipn-bus"
check "hold: waits, then ends" test "$status" = 0 -a $((SECONDS - start)) -ge 1
# Taildrop's inbox: GET files/<name> -o, at once, in steps, or holding half
files=http://local-tailscaled.sock/localapi/v0/files
size_is() { [ "$({ wc -c < "$1"; } 2> /dev/null | tr -d ' ')" = "$2" ]; }
ended_with() { [ "$status" = "$1" ] && cmp -s "$work/got" "$work/state/inbox/big file.bin"; }
mkdir -p "$work/state/inbox"
head -c 4000 /dev/urandom > "$work/state/inbox/big file.bin"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin"
check "GET files/<name> -o: the whole file at once" cmp -s "$work/got" "$work/state/inbox/big file.bin"
run "$work/out" "$work/err" "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin"
check "… not the operator: 403 (exit 22)" test "$status" = 22
rm -f "$work/got"
env TS_FAKE_OPERATOR=1 TS_FAKE_FETCH_DELAY=0.5 "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin" 2> /dev/null &
fetching=$!
check "TS_FAKE_FETCH_DELAY: written in steps (a quarter seen first)" waitfor size_is "$work/got" 1000
wait "$fetching"
status=$?
check "… then the whole file, exit 0" ended_with 0
rm -f "$work/got"
env TS_FAKE_OPERATOR=1 TS_FAKE_FETCH_STALL="big file.bin" "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin" 2> /dev/null &
fetching=$!
check "TS_FAKE_FETCH_STALL: half written, then it holds" waitfor size_is "$work/got" 2000
check "… still running" test -d "/proc/$fetching"
touch "$work/state/fetch-release"
wait "$fetching"
status=$?
check "… released: the rest written, exit 0" ended_with 0
rm -f "$work/state/fetch-release" "$work/got"
env TS_FAKE_OPERATOR=1 TS_FAKE_FETCH_STALL="big file.bin" "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin" 2> /dev/null &
fetching=$!
check "a held fetch: half written" waitfor size_is "$work/got" 2000
kill -TERM "$fetching"
wait "$fetching"
status=$?
check "… TERM ends it (143), the rest never written" test "$status" = 143 -a "$(wc -c < "$work/got" | tr -d ' ')" = 2000
check "… the inbox copy kept" test -f "$work/state/inbox/big file.bin"
# A hold whose state dir goes (a test removed its directory) ends by itself
mkdir -p "$work/state-gone/inbox" && cp "$work/state/inbox/big file.bin" "$work/state-gone/inbox/"
env TS_FAKE_OPERATOR=1 TS_FAKE_STATE_DIR="$work/state-gone" TS_FAKE_FETCH_STALL="big file.bin" "$CURL" -sS --fail --unix-socket /s -o "$work/got-gone" "$files/big%20file.bin" 2> /dev/null &
fetching=$!
check "a held fetch, its state dir removed …" waitfor size_is "$work/got-gone" 2000
rm -rf "$work/state-gone"
check "… ends by itself" waitfor gone "$fetching"
wait "$fetching" 2> /dev/null
mkdir -p "$work/state-gone/inbox" && cp "$work/state/inbox/big file.bin" "$work/state-gone/inbox/"
env TS_FAKE_OPERATOR=1 TS_FAKE_STATE_DIR="$work/state-gone" TS_FAKE_DELETE_HANG=1 "$CURL" -sS --fail --unix-socket /s -X DELETE "$files/big%20file.bin" 2> /dev/null &
deleting=$!
# Holding: its `sleep 1` runs (a child of it)
sleeping_under() { grep -qsx "$1" <(for pid in $(own_processes_in "$work/state-gone" "sleep 1"); do awk '/^PPid:/ { print $2 }' "/proc/$pid/status"; done); }
check "a DELETE held without --max-time …" waitfor sleeping_under "$deleting"
rm -rf "$work/state-gone"
check "… its state dir removed: ends by itself" waitfor gone "$deleting"
wait "$deleting" 2> /dev/null
rm -f "$work/got-gone"
start=$SECONDS
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 TS_FAKE_DELETE_HANG=1 "$CURL" -sS --fail --max-time 1 --unix-socket /s -X DELETE "$files/big%20file.bin"
check "TS_FAKE_DELETE_HANG: a DELETE holds for --max-time, then exit 28" test "$status" = 28 -a $((SECONDS - start)) -ge 1
check "… the file left in the inbox" test -f "$work/state/inbox/big file.bin"
env TS_FAKE_OPERATOR=1 TS_FAKE_DELETE_HANG=1 "$CURL" -sS --fail --unix-socket /s -X DELETE "$files/big%20file.bin" 2> /dev/null &
deleting=$!
holding() { [ -n "$(own_processes "sleep 1")" ]; }
check "… without --max-time it holds" waitfor holding
kill -TERM "$deleting"
wait "$deleting"
status=$?
check "… until killed (143), the file left" test "$status" = 143 -a -f "$work/state/inbox/big file.bin"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$CURL" -sS --fail --unix-socket /s -X DELETE "$files/big%20file.bin"
check "DELETE files/<name>: gone from the inbox" test "$status" = 0 -a ! -e "$work/state/inbox/big file.bin"
run "$work/out" "$work/err" env TS_FAKE_OPERATOR=1 "$CURL" -sS --fail --unix-socket /s -o "$work/got" "$files/big%20file.bin"
check "… a GET after it fails (exit 22)" test "$status" = 22

echo "=== stand-in systemctl, xdg-open, nmcli ==="
fresh
SYSTEMCTL=$STANDINS/systemctl
XDG_OPEN=$TOOLS/stand-in/xdg-open
NMCLI=$TOOLS/stand-in/nmcli
run "$work/out" "$work/err" "$SYSTEMCTL" stop tailscaled.service
check "systemctl stop: the daemon down (a file in the state dir)" test "$status" = 0 -a -f "$work/state/daemon-down"
run "$work/out" "$work/err" "$TS" status --json
check "… the stand-in tailscale says not running" grep -q "Failed to connect" "$work/err"
run "$work/out" "$work/err" "$CURL" --unix-socket /s "http://local-tailscaled.sock/localapi/v0/watch-ipn-bus"
check "… the stand-in curl cannot connect (exit 7)" test "$status" = 7
run "$work/out" "$work/err" "$SYSTEMCTL" start tailscaled.service
check "systemctl start: up again" test "$status" = 0 -a ! -e "$work/state/daemon-down" -a "$(backend)" = Running
run "$work/out" "$work/err" env TS_FAKE_SYSTEMCTL=fail "$SYSTEMCTL" start tailscaled.service
check "systemctl fail: exit 1" test "$status" = 1
check "systemctl: logged" grep -q "^systemctl start tailscaled.service$" "$work/log"
run "$work/out" "$work/err" "$XDG_OPEN" "https://login.tailscale.com/a/REDACTED"
check "xdg-open: opens nothing, logs the URL" test "$status" = 0 -a "$(grep -c "^xdg-open https://login.tailscale.com/a/REDACTED$" "$work/log")" = 1
run "$work/out" "$work/err" "$NMCLI" -t device
check "nmcli: answers nothing (exit 8)" test "$status" = 8
run "$work/out" "$work/err" env TS_FAKE_STATE=key-expired "$TS" debug prefs
check "key expired: prefs of a logged-in machine (an expiry is not a logout)" grep -q '"LoggedOut": false' "$work/out"
TS_FAKE_LOGIN_DELAY=5 "$TS" logout > /dev/null 2>&1; TS_FAKE_OPERATOR=1 "$TS" logout > /dev/null 2>&1
TS_FAKE_OPERATOR=1 TS_FAKE_LOGIN_DELAY=5 "$TS" login > /dev/null 2>&1 &
login_pid=$!
# Its own sleep (by this run's state directory, not any `sleep 5` on the machine): there, then gone
start=$SECONDS
until [ -n "$(own_processes "sleep 5")" ] || [ $((SECONDS - start)) -ge 10 ]; do sleep 0.05; done
check "a login waits in a sleep of its own" test -n "$(own_processes "sleep 5")"
kill -TERM "$login_pid"
wait "$login_pid" 2> /dev/null
start=$SECONDS
until [ -z "$(own_processes "sleep 5")" ] || [ $((SECONDS - start)) -ge 3 ]; do sleep 0.05; done
check "a login ended while it waits takes its sleep with it" test -z "$(own_processes "sleep 5")"

echo "=== stand-in timeout, unkillable pkexec, slow up, hung status ==="
fresh
TIMEOUT=$STANDINS/timeout
run "$work/out" "$work/err" "$TIMEOUT" -k 1 5 "$TS" version
check "timeout: runs the program (the real timeout(1) found on PATH)" test "$status" = 0 -a "$(head -n 1 "$work/out")" = 1.104.4
start=$SECONDS
run "$work/out" "$work/err" env TS_FAKE_STATUS_HANG=30 "$TIMEOUT" -k 1 1 "$TS" status --json
check "hung status: under timeout 1 s it is stopped with 124" test "$status" = 124 -a $((SECONDS - start)) -le 4
run "$work/out" "$work/err" env PATH="$STANDINS" "$TIMEOUT" 1 /bin/true
check "timeout: no real timeout(1) on PATH → 125, nothing run" test "$status" = 125
echo 30 > "$work/state/status-hang"
start=$SECONDS
run "$work/out" "$work/err" "$TIMEOUT" -k 1 1 "$TS" status --json
check "hung status by the state file: stopped too" test "$status" = 124 -a $((SECONDS - start)) -le 4
rm -f "$work/state/status-hang"
check "… answering again without it" cmp -s <("$TS" status --json) "$FIXTURES/status-running.json"
: > "$work/state/status-hold"
calls=$(grep -cx "status --json" "$work/log")
"$TS" status --json > "$work/held" &
held=$!
start=$SECONDS
until [ "$(grep -cx "status --json" "$work/log")" -gt "$calls" ] || [ $((SECONDS - start)) -ge 10 ]; do sleep 0.1; done
check "held status: called, waiting" test "$(grep -cx "status --json" "$work/log")" -gt "$calls" -a ! -s "$work/held"
# What status prints is read when it answers: a name set while it is held shows the answer came after
echo "StatusHostname=held" >> "$work/state/prefs"
rm -f "$work/state/status-hold"
wait "$held"
check "… answering only once the file is gone (it has the name set meanwhile)" grep -q '"HostName": "held"' "$work/held"
echo "StatusHostname=" >> "$work/state/prefs"
export TS_FAKE_OPERATOR=1
"$TS" down > /dev/null 2>&1
start=$SECONDS
TS_FAKE_UP_DELAY=30 TS_FAKE_UP_URL=1 "$TIMEOUT" -k 1 1 "$TS" up > "$work/out" 2> "$work/err"
status=$?
check "slow up: still waiting after 1 s, stopped by timeout (124)" test "$status" = 124 -a $((SECONDS - start)) -le 4
check "slow up: the login URL printed first" grep -q "https://login.tailscale.com/a/REDACTED" "$work/err"
check "slow up: meanwhile Starting, WantRunning set" test "$(backend)" = Starting -a "$(pref WantRunning)" = true
"$TS" down > /dev/null 2>&1; TS_FAKE_UP_DELAY=1 "$TS" up > /dev/null 2>&1
check "slow up given the time: Running" test "$(backend)" = Running
"$TS" down > /dev/null 2>&1
TS_FAKE_UP_DELAY=2 "$TS" up > /dev/null 2> "$work/err" &
up_pid=$!
sleep 0.5
"$TS" down > /dev/null 2>&1
wait "$up_pid"
check "slow up, then down meanwhile: up fails, never Running" test $? = 1 -a "$(backend)" = Stopped
# Ended the moment its URL shows, many times over: the wait's sleep is never left behind.
# Counted after each round (a sleep left by an early round would be over by the last one)
"$TS" down > /dev/null 2>&1
orphans=0
for round in $(seq 1 60); do
    : > "$work/err"
    TS_FAKE_UP_DELAY=31 TS_FAKE_UP_URL=1 "$TS" up > /dev/null 2> "$work/err" &
    up_pid=$!
    start=$SECONDS
    until grep -q REDACTED "$work/err" || [ $((SECONDS - start)) -ge 10 ]; do :; done
    kill -TERM "$up_pid"
    wait "$up_pid" 2> /dev/null
    # A sleep that was ended is gone in a moment; one still there after that was left behind
    start=$SECONDS
    until [ -z "$(own_processes "sleep 31")" ] || [ $((SECONDS - start)) -ge 3 ]; do sleep 0.05; done
    for pid in $(own_processes "sleep 31"); do orphans=$((orphans + 1)); kill "$pid" 2> /dev/null; done
    "$TS" down > /dev/null 2>&1
done
check "slow up ended as its URL shows, 60 times: no sleep left behind ($orphans)" test "$orphans" = 0

# Ended between the wait's trap and its sleep (held there by the gate; the stand-in is at the
# gate once it says so, and a TERM that comes while it reads the gate is acted on after the
# read): 143 and no sleep, in a process's first wait and in a later one
gate_waiting() { { wc -l < "$work/state/pause-waiting"; } 2> /dev/null || echo 0; }
gate_wait() { # gate_wait <count>: until that many waits have reached the gate
    local start=$SECONDS
    until [ "$(gate_waiting)" -ge "$1" ] || [ $((SECONDS - start)) -ge 10 ]; do sleep 0.05; done
    [ "$(gate_waiting)" -ge "$1" ]
}
mkfifo "$work/state/pause-gate"
exec 9<> "$work/state/pause-gate" # held open both ways: neither side ever blocks on opening it
"$TS" down > /dev/null 2>&1
TS_FAKE_UP_DELAY=31 "$TS" up > /dev/null 2> "$work/err" &
up_pid=$!
check "gate: a slow up reaches its wait" gate_wait 1
kill -TERM "$up_pid"
echo >&9
wait "$up_pid" 2> /dev/null
check "ended before its first wait's sleep started: 143" test $? = 143
check "… no sleep started" test -z "$(own_processes "sleep 31")"
"$TS" down > /dev/null 2>&1; "$TS" logout > /dev/null 2>&1
rm -f "$work/state/pause-waiting"
TS_FAKE_LOGIN_URL_DELAY=0.1 TS_FAKE_LOGIN_DELAY=31 "$TS" login > /dev/null 2> "$work/err" &
login_pid=$!
check "gate: a login reaches its first wait (before the URL)" gate_wait 1
echo >&9
check "… and, that one over, its second" gate_wait 2
kill -TERM "$login_pid"
echo >&9
wait "$login_pid" 2> /dev/null
check "ended before a later wait's sleep started: 143 (the earlier sleep's pid is not signalled)" test $? = 143
check "… no sleep started" test -z "$(own_processes "sleep 31")"
exec 9>&-
rm -f "$work/state/pause-gate" "$work/state/pause-waiting"
unset TS_FAKE_OPERATOR
"$TS" logout > /dev/null 2>&1; TS_FAKE_ROOT=1 "$TS" logout > /dev/null 2>&1
start=$SECONDS
TS_FAKE_PKEXEC=unkillable TS_FAKE_UNKILLABLE_SECONDS=2 TS_FAKE_LOGIN_DELAY=0 "$PKEXEC" "$TS" login > /dev/null 2>&1 &
pk_pid=$!
sleep 0.3
kill -TERM "$pk_pid" 2> /dev/null
sleep 0.3
check "unkillable pkexec: SIGTERM ignored" kill -0 "$pk_pid"
wait "$pk_pid"
check "… it ends by itself after TS_FAKE_UNKILLABLE_SECONDS, with the program's status" test $? = 0 -a $((SECONDS - start)) -ge 2
check "… logged like any call" grep -qP "^pkexec\t$TS\tlogin$" "$work/pkexec.log"

echo
echo "--- stand-ins: $passed/$((passed + failed)) passed$([ "$failed" -gt 0 ] && echo ", $failed FAILED") ---"
[ "$failed" = 0 ]
