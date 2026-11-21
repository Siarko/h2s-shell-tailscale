# shellcheck shell=bash
# Tailscale's module in the real shell (sourced by the shell's tests/lock/run.sh after its
# lib.sh, through LOCKTEST_EXTRA_TESTS — see tests/lock-bed/run.sh): the launcher starts the
# shell with this repository's module/ (H2S_SHELL_MODULE_PATH). The bed's shell is in module
# test mode, so every program the module runs is its own stand-in (module/tests/stand-in, the
# manifest's testPrograms) and its runs as administrator go through the shell's queue to the
# stand-in pkexec; tools/stand-in (xdg-open, nmcli) is first on the shell's PATH, for the
# shell's own use. The stand-ins take this test's private state and logs from the TS_FAKE_*
# variables exported below (the shell's environment, which its commands inherit).
#
# Checked: the module loads; the Tailscale entry appears among the VPNs (its IPC state) and in
# the network popup's VPN section (screenshot); connecting as a user who is not Tailscale's
# operator runs bare `up`, is denied and runs again through the shell's queue and (the stand-in)
# pkexec, with the shell's timeout inside it; the
# exit-node chooser under the row lists the fixture's nodes; the VPN settings page opens, and
# its card's "Settings…" goes to the module's settings page (settings currentPage); step 2 on
# that page: the accounts read (through pkexec) and listed, a switch to the other account that
# the page and the entry follow, renaming this device, a key about to expire (a warning, the web console), a
# netcheck run and the diagnostics section opened by a click; step 3: a rename while disconnected
# (shown as set, "the tailnet shows it after connecting"), a route and the exit node offered through
# pkexec (waiting for approval, the route kept beside the exit node, approved by the stand-in's
# admin), the forwarding warning from the system's facts (module test mode's: forwarding off), SSH on,
# screenshots of This device, Sharing and SSH; step 4: as a user who is not the operator a send
# refused (nothing run) and an arrival noticed ("Files received" on the entry, no inbox access),
# then as the operator a file sent to peer4 as the user (never pkexec) and two waiting files saved
# into the download folder of the system's facts (module test mode's: below the shell's private
# temporary home) — ".bashrc" as
# "bashrc", owned by the user, nothing left over, never as root —, screenshots of each; an
# arrival while locked (noticed, not saved, nothing of the module on the lock screen); step 6: the
# module's bar widget on the bed's bar (connected, the Taildrop badge), its popup opened by a click
# (screenshots), a waiting file saved and the exit node chosen and cleared from it, left open over
# the lock (the lock screen covers it); and the lock still locks and unlocks with the module loaded.

module_repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P) || abort "no module repository"
[ -f "$module_repo/module/module.json" ] || abort "no module at $module_repo/module"
standins=$module_repo/module/tests/stand-in
tools=$WORK/ts-tools
mkdir -p "$tools/state"
printf 'stopped\n' > "$tools/state/scenario"
# Who the stand-ins take the caller for (their operator checks); changed below
printf 'tester\n' > "$tools/state/user"
echo '{"Health":{"Warnings":{}}}' > "$tools/bus.jsonl"
: > "$tools/log"
: > "$tools/pkexec.log"
: > "$tools/calls"
# The fixtures, copied: the key-expiring one gets a key that expires in 3 days from now (the
# fixture's own date is fixed; the shell reads the real clock)
cp -r "$module_repo/fixtures" "$tools/fixtures"
for file in status-key-expiring.json status-key-expiring-work.json; do
    sed -i "0,/\"KeyExpiry\": \"[^\"]*\"/s//\"KeyExpiry\": \"$(date -u -d '+3 days' +%Y-%m-%dT%H:%M:%SZ)\"/" "$tools/fixtures/$file"
done
# Every stand-in's call logged by its own path (TS_FAKE_CALLS), its state and logs this test's
export TS_FAKE_STATE_DIR="$tools/state" TS_FAKE_LOG="$tools/log" TS_FAKE_PKEXEC_LOG="$tools/pkexec.log" TS_FAKE_CALLS="$tools/calls" \
    TS_FAKE_LOGIN_DELAY=1 TS_FAKE_FIXTURES="$tools/fixtures" TS_FAKE_BUS_FILE="$tools/bus.jsonl" \
    TS_FAKE_BUS_END=hold TS_FAKE_BUS_HOLD=240 TS_FAKE_BUS_FOLLOW=1
unset TS_FAKE_USER

stack_start --modules "$module_repo/module" --shell-path "$module_repo/tools/stand-in" \
    --settings '{"bar.left": [{"type": "network", "preset": ""}, {"type": "clock", "preset": ""}, {"type": "tailscale", "preset": ""}]}'

ts_state() { shell_ipc tailscale state 2> /dev/null; }
ts_field() { ts_state | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(str(v).lower() if isinstance(v,bool) else v)' "$1" 2> /dev/null; }
ts_is() { [ "$(ts_field "$1")" = "$2" ]; }
module_state() {
    shell_ipc modules list | python3 -I -c '
import json, sys
modules = [m for m in json.load(sys.stdin)["modules"] if m["id"] == "tailscale"]
print(modules[0]["state"] if modules else "absent")'
}
module_errors() {
    shell_ipc modules list | python3 -I -c '
import json, sys
modules = [m for m in json.load(sys.stdin)["modules"] if m["id"] == "tailscale"]
print(json.dumps(modules[0]["errors"] + modules[0].get("warnings", []) if modules else ["absent"]))'
}

# The module comes after the bar's first frame (the host checks its files first)
# (a function: check_within re-runs its command, but arguments are expanded only once)
module_loaded() { [ "$(module_state)" = loaded ]; }
check_within 20 "the module is loaded" module_loaded
check_within 15 "its IPC answers, its provider registered" ts_is registered true
# Taildrop's default folder: the system's download folder, in module test mode below the
# shell's private temporary home (mktemp -d in the runtime directory); made here, as a user's is
test_home() { ls -d "$XDG_RUNTIME_DIR"/h2s-module-data.* 2> /dev/null | head -n 1; }
has_test_home() { [ -n "$(test_home)" ]; }
check_within 10 "the shell's private temporary home is there (module test mode)" has_test_home
downloads=$(test_home)/Downloads
mkdir -p "$downloads"
ts_tool() { ts_state | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["tools"][sys.argv[1]])' "$1" 2> /dev/null; }
check "module test mode in the bed's shell" ts_is testMode true
check "… its programs are its stand-ins (testPrograms): tailscale, timeout, curl, systemctl" \
    test "$(ts_tool tailscale)|$(ts_tool timeout)|$(ts_tool curl)|$(ts_tool systemctl)" = "$standins/tailscale|$standins/timeout|$standins/curl|$standins/systemctl"
module_deprecations() {
    shell_ipc modules list | python3 -I -c '
import json, sys
modules = [m for m in json.load(sys.stdin)["modules"] if m["id"] == "tailscale"]
print(json.dumps(modules[0].get("deprecations", []) if modules else ["absent"]))'
}
not_in_test_gate() { ! module_deprecations | grep -qiE 'pkexec|stand-in|PrivilegedAction'; }
check "… and it is not in the transitional test-mode gate (no stand-in pkexec outside testPrograms)" not_in_test_gate
log "deprecations: $(module_deprecations)"
no_slot_deprecations() { ! module_deprecations | grep -qiE 'slots|network\.vpn\.(row|card)'; }
check "… its row and card through anchors: no slot among its deprecations" no_slot_deprecations
check_within 15 "the entry: off (the stand-in is stopped)" ts_is phase stopped
check "… not busy, no attention" test "$(ts_field state)|$(ts_field attention)|$(ts_field busy)" = "||false"
check "… changes ask for a password (not the operator)" ts_is canChange false
check_within 10 "the stream of the bus is up (the stand-in curl)" ts_is streamUp true
log "tailscale state: $(ts_state)"

# The network popup, opened by a click on the network cell: the VPN section with Tailscale
cell_rect() { shell_ipc shelltest cellRect network; }
cell_shown() { python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); sys.exit(0 if r.get("width",0) > 0 else 1)' "$(cell_rect)"; }
check_within 10 "the network widget is in the bar" cell_shown
rect=$(cell_rect)
move_pointer "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["x"] + r["width"] // 2)' "$rect")" \
    "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["y"] + r["height"] // 2)' "$rect")"
send_input "click left"
popup_open() { shell_ipc shelltest popupState | python3 -I -c 'import json,sys; sys.exit(0 if json.load(sys.stdin)["open"] else 1)'; }
check_within 5 "a click on it opens the network popup" popup_open
log "popup: $(shell_ipc shelltest popupState)"
sleep 1
screenshot popup-tailscale-off

# Connect, as the core does (VpnManager → the provider's connect, origin "user"); the shell has
# no IPC for VpnManager, so the module's test IPC calls the provider's own connect
shell_ipc tailscale connect > /dev/null
check_within 15 "connect: the entry is connected" ts_is state activated
check "… not busy any more" ts_is busy false
check "bare \`up\`, run plainly, denied, then as root" test "$(grep -cx 'up' "$tools/log")" = 2
check "… through pkexec: the shell's timeout (60 s) around the stand-in tailscale, by absolute paths" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t60\t$standins/tailscale\tup\$" "$tools/pkexec.log"
check "no \`up\` with a flag, ever" test "$(grep -c '^up ' "$tools/log")" = 0
check "… the run as administrator said what for: \"Connect\" (the shell's log)" grep -qF '[Privileged] tailscale runs "Connect"' "$WORK/shell.log"

# The exit-node chooser under Tailscale's row: its header, then the list
item_rect() { shell_ipc shelltest popupItemRect "$1"; }
item_shown() { python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); sys.exit(0 if r.get("width",0) > 0 and r.get("height",0) > 0 else 1)' "$(item_rect "$1")"; }
if ! popup_open; then
    move_pointer "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["x"] + r["width"] // 2)' "$rect")" \
        "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["y"] + r["height"] // 2)' "$rect")"
    send_input "click left"
    check_within 5 "the network popup open again" popup_open
fi
check_within 10 "the exit-node chooser shows under Tailscale's row (anchor popup.network.connections.vpn.row)" item_shown tailscaleExitNodeHeader
header=$(item_rect tailscaleExitNodeHeader)
log "chooser header: $header"
screenshot popup-tailscale-on
move_pointer "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["x"] + r["width"] // 2)' "$header")" \
    "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["y"] + r["height"] // 2)' "$header")"
send_input "click left"
check_within 5 "a click opens the list: \"None\" first" item_shown tailscaleExitNode-0
check "… the fixture's two exit nodes listed (a heading, then peer4 and peer10)" item_shown tailscaleExitNode-3
item_absent() { ! item_shown "$1"; }
check "… and no more (no location nodes in this fixture)" item_absent tailscaleExitNode-4
check "the IPC agrees: 2 exit nodes" ts_is exitNodes 2
screenshot popup-exit-nodes
# Closed again by a click on its cell
move_pointer "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["x"] + r["width"] // 2)' "$rect")" \
    "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["y"] + r["height"] // 2)' "$rect")"
send_input "click left"
popup_closed() { ! popup_open; }
check_within 5 "a second click closes the popup" popup_closed

# The VPN settings page (the card with its extras), then the module's own page
check "settings openPage network_vpn" test -z "$(shell_ipc settings openPage network_vpn)"
sleep 1
screenshot settings-vpn
# Its card opened (a click on its title row, where the page lays it out first): the extras
move_pointer 700 175
send_input "click left"
sleep 1
screenshot settings-vpn-card
# The card's "Settings…" (the core's button, after Disconnect on the name line): it goes to the module's settings
# page "tailscale" (the provider's settingsPage) — the list selects it; no framed copy
check "… the card's extras built without an error" test "$(module_errors)" = "[]"
check "before: the VPN page is the open one" test "$(shell_ipc settings currentPage)" = network_vpn
# Found where it is, not at fixed coordinates: the shell's `settings itemRect` (in the window)
# plus the window's place from the compositor
settings_rect() { shell_ipc settings itemRect "$1"; }
settings_window_at() { hyprctl -j clients | python3 -I -c '
import json, sys
windows = [c for c in json.load(sys.stdin) if c.get("title") == "Settings"]
print(json.dumps(windows[0]["at"] if windows else None))'; }
item_on_screen() { python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); sys.exit(0 if r.get("width",0) > 0 else 1)' "$(settings_rect "$1")"; }
check_within 5 "the card's \"Settings…\" is shown (profileSettings)" item_on_screen profileSettings
settings_button=$(settings_rect profileSettings)
primary_button=$(settings_rect profilePrimary)
window_at=$(settings_window_at)
log "Settings… $settings_button, Disconnect $primary_button, window at $window_at"
# After the primary button (Disconnect), on its line: the same vertical centre, to its right
check "… after Disconnect, on its line, to its right" python3 -I -c '
import json, sys
settings, primary = json.loads(sys.argv[1]), json.loads(sys.argv[2])
centre = lambda rect: rect["y"] + rect["height"] / 2
sys.exit(0 if abs(centre(settings) - centre(primary)) <= 1
         and settings["x"] >= primary["x"] + primary["width"] else 1)' "$settings_button" "$primary_button"
read -r click_x click_y < <(python3 -I -c '
import json, sys
rect, at = json.loads(sys.argv[1]), json.loads(sys.argv[2])
print(at[0] + rect["x"] + rect["width"] // 2, at[1] + rect["y"] + rect["height"] // 2)' "$settings_button" "$window_at")
move_pointer "$click_x" "$click_y"
sleep 0.3
screenshot settings-vpn-card-hover
send_input "click left"
settings_on_tailscale() { [ "$(shell_ipc settings currentPage)" = tailscale ]; }
check_within 5 "\"Settings…\" on the card opens the settings page \"tailscale\" (the list's selected page)" settings_on_tailscale
sleep 1.5
screenshot settings-tailscale
check "… built without an error or a warning" test "$(module_errors)" = "[]"

# ---- Step 2 on the page: accounts, this device's name, the key, diagnostics ----
ts_profiles() { shell_ipc tailscale profiles 2> /dev/null; }
profiles_field() { ts_profiles | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(",".join(v) if isinstance(v,list) else (str(v).lower() if isinstance(v,bool) else v))' "$1" 2> /dev/null; }
profiles_is() { [ "$(profiles_field "$1")" = "$2" ]; }
ts_diagnostics_field() { shell_ipc tailscale diagnostics 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(str(v).lower() if isinstance(v,bool) else v)' "$1" 2> /dev/null; }
ts_diagnostics_is() { [ "$(ts_diagnostics_field "$1")" = "$2" ]; }

check "the accounts are not read by themselves (the list needs a password)" profiles_is read false
shell_ipc tailscale readProfiles > /dev/null
check_within 10 "Show accounts (IPC, as the button): two accounts, a1b2 in use" profiles_is ids "a1b2,c3d4"
check "… a1b2 in use" profiles_is selected a1b2
check "… read through pkexec (switch --list --json under the read limit)" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t15\t$standins/tailscale\tswitch\t--list\t--json\$" "$tools/pkexec.log"
check "… saying \"List accounts\"" grep -qF '[Privileged] tailscale runs "List accounts"' "$WORK/shell.log"
check_within 5 "the page lists them (a row per account)" item_on_screen tailscaleAccount-c3d4
sleep 1
screenshot settings-tailscale-accounts

shell_ipc tailscale switchProfile c3d4 > /dev/null
check_within 10 "switch to c3d4: the list marks it" profiles_is selected c3d4
check "… through pkexec: switch c3d4" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t60\t$standins/tailscale\tswitch\tc3d4\$" "$tools/pkexec.log"
entry_named_org() { shell_ipc tailscale state | grep -q '"status":"Tailnet only"' && ! profiles_is outdated true; }
check_within 10 "… the state follows (connected, the list matching the account in use)" entry_named_org
sleep 1
screenshot settings-tailscale-switched

shell_ipc tailscale setHostname box > /dev/null
check_within 10 "rename this device to box: prefs say so" profiles_is hostname box
check "… through pkexec: set --hostname=box" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t60\t$standins/tailscale\tset\t--hostname=box\$" "$tools/pkexec.log"

# The key about to expire (3 days): no attention (nothing renews it without harm) — the status
# line and the page say it, with the web console's link
printf 'key-expiring\n' > "$tools/state/scenario"
shell_ipc tailscale refresh > /dev/null
key_in_status() { shell_ipc tailscale state | grep -q '"status":"Tailnet only · key expires in 3 days"'; }
check_within 10 "a key expiring in 3 days: the entry's status line says it" key_in_status
check "… no attention, no action" test "$(ts_field attention)|$(ts_field attentionAction)" = "|"
check_within 5 "… the page offers the web console" item_on_screen tailscaleAdminConsole
check "… the key's state: soon" profiles_is keyState soon
check "… still connected" ts_is state activated
sleep 1
screenshot settings-tailscale-key-expiring

check "diagnostics: nothing run by itself" ts_diagnostics_is ran false
shell_ipc tailscale runDiagnostics > /dev/null
check_within 15 "a netcheck run (IPC, as the button): done" ts_diagnostics_is ran true
check "… the nearest relay named from the relay map (ams)" ts_diagnostics_is nearest ams
check "… netcheck and DNS rows, no errors" test "$(ts_diagnostics_field netcheckRows)" -ge 6 -a "$(ts_diagnostics_field dnsRows)" -ge 4 -a "$(ts_diagnostics_field errors)" = 0
check "… netcheck ran plainly, never through pkexec" test "$(grep -c '^netcheck --format=json$' "$tools/log")" = 1 -a "$(grep -c netcheck "$tools/pkexec.log")" = 0
# Its section opened by a click on "Show", found where it is: the window first made floating,
# taller than the screen and moved up (Hyprland's Lua dispatchers), so that the end of the page
# is on screen
hyprctl dispatch 'hl.dsp.focus({ window = "title:^(Settings)$" })' > /dev/null 2>&1
for expression in 'hl.dsp.window.float({ action = "enable" })' 'hl.dsp.window.resize({ x = 1300, y = 2400 })' 'hl.dsp.window.move({ x = 300, y = -1340 })'; do
    answer=$(hyprctl dispatch "$expression" 2>&1 | head -n 1)
    [ "$answer" = ok ] || log "hyprctl dispatch $expression: $answer"
done
log "settings window: $(hyprctl -j activewindow | python3 -I -c 'import json,sys; w=json.load(sys.stdin); print(w.get("title"), w.get("at"), w.get("size"), w.get("floating"))')"
sleep 1
toggle=$(settings_rect tailscaleDiagnosticsToggle)
window_at=$(settings_window_at)
log "diagnostics toggle $toggle, window at $window_at"
read -r click_x click_y < <(python3 -I -c '
import json, sys
rect, at = json.loads(sys.argv[1]), json.loads(sys.argv[2])
print(at[0] + rect.get("x", 0) + rect.get("width", 0) // 2, at[1] + rect.get("y", 0) + rect.get("height", 0) // 2)' "$toggle" "$window_at")
if [ "$click_y" -lt "$OUTPUT_HEIGHT" ]; then
    move_pointer "$click_x" "$click_y"
    send_input "click left"
    check_within 5 "\"Show\" opens the diagnostics section" item_on_screen tailscaleDiagnostics
else
    log "the diagnostics toggle is below the screen (y $click_y): opened state not checked by a click"
fi
sleep 1
screenshot settings-tailscale-diagnostics
check "… the page built without an error or a warning" test "$(module_errors)" = "[]"

# ---- Step 3 ----
# The (floating, tall) settings window moved so that a page item is near the top of the screen
show_item() {
    local rect
    rect=$(settings_rect "$1")
    local y
    y=$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(80 - r.get("y", 0))' "$rect")
    answer=$(hyprctl dispatch "hl.dsp.window.move({ x = 300, y = $y })" 2>&1 | head -n 1)
    [ "$answer" = ok ] || log "hyprctl move to $y: $answer"
    sleep 1
}
ts_sharing_field() { shell_ipc tailscale sharing 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(",".join(map(str,v)) if isinstance(v,list) else (str(v).lower() if isinstance(v,bool) else v))' "$1" 2> /dev/null; }
sharing_is() { [ "$(ts_sharing_field "$1")" = "$2" ]; }

# The coordinator's bug 1: a name set while disconnected is the name shown, with what the
# tailnet still has said beside it; connecting brings the tailnet along
shell_ipc tailscale disconnect > /dev/null
check_within 10 "disconnected (for a rename while off)" ts_is phase stopped
shell_ipc tailscale setHostname framework > /dev/null
check_within 10 "rename while off: prefs say framework" profiles_is hostname framework
check_within 5 "… the tailnet does not have it yet: said so" profiles_is nameNote "the tailnet shows it after connecting"
show_item tailscaleDeviceName
screenshot settings-tailscale-renamed-off
shell_ipc tailscale connect > /dev/null
check_within 15 "connected again" ts_is state activated
check_within 10 "… the tailnet has the new name now: nothing pending" profiles_is namePending false

# Sharing: a route offered (IPC, as the page's "Offer"), through pkexec; waiting for approval
check "sharing: nothing offered at first" sharing_is routes 0
check_within 10 "… prefs read since the last change (a route edit is accepted only then)" sharing_is prefsCurrent true
shell_ipc tailscale advertiseRoute 192.168.7.0/24 > /dev/null
check_within 10 "offer 192.168.7.0/24: listed, waiting for approval" sharing_is routeStates pending
check "… through pkexec: set --advertise-routes=192.168.7.0/24" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t60\t$standins/tailscale\tset\t--advertise-routes=192\.168\.7\.0/24\$" "$tools/pkexec.log"
check_within 5 "… IP forwarding read from the system's facts (module test mode's: off): IPv4 off" sharing_is ipv4Forwarding false
check "… the forwarding warning shown" sharing_is forwardingWarning true
shell_ipc tailscale advertiseExitNode true > /dev/null
check_within 10 "offer the exit node: waiting for approval" sharing_is exitNodeState pending
check "… the route kept (set --advertise-exit-node alone)" sharing_is routes 1
check "… never both flags in one command" test "$(grep -c 'advertise-routes.*advertise-exit-node\|advertise-exit-node.*advertise-routes' "$tools/log")" = 0
printf '192.168.7.0/24\n' > "$tools/state/approved"
shell_ipc tailscale refresh > /dev/null
check_within 10 "an admin approved the route: approved" sharing_is routeStates approved
check "… the exit node still waiting" sharing_is exitNodeState pending
shell_ipc tailscale setSsh true > /dev/null
check_within 10 "Tailscale SSH on" sharing_is ssh true
check "… set --ssh=true through pkexec, no --accept-risk" grep -qP "^pkexec\t\S+/timeout\t-k\t3\t60\t$standins/tailscale\tset\t--ssh=true\$" "$tools/pkexec.log"
item_on_screen tailscaleForwardingWarning || log "the forwarding warning has no size"
show_item tailscaleOfferExitNode
screenshot settings-tailscale-sharing
show_item tailscaleSshServer
screenshot settings-tailscale-ssh
check "… the page built without an error or a warning" test "$(module_errors)" = "[]"

# ---- Step 4: Taildrop ----
ts_drop_field() { shell_ipc tailscale taildrop 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(",".join(map(str,v)) if isinstance(v,list) else (str(v).lower() if isinstance(v,bool) else v))' "$1" 2> /dev/null; }
drop_is() { [ "$(ts_drop_field "$1")" = "$2" ]; }
arrive() { # arrive <name> <content>: a file in the stand-in's inbox, announced on the bus as the daemon does
    mkdir -p "$tools/state/inbox"
    printf '%s' "$2" > "$tools/state/inbox/$1"
    printf '{"IncomingFiles":[{"Name":"%s","Started":"%s","DeclaredSize":%s,"Received":%s,"Done":true}],"FilesWaiting":{}}\n' \
        "$1" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${#2}" "${#2}" >> "$tools/bus.jsonl"
}
drop_has_targets() { [ "$(ts_drop_field available)" -ge 1 ] 2> /dev/null; }
check_within 10 "Taildrop: the devices that can receive listed (peer4 online)" drop_has_targets
printf 'hello from the bed\n' > "$WORK/send-me.txt"
shell_ipc tailscale sendFile nPEER4CNTRL "$WORK/send-me.txt" > /dev/null
check_within 5 "not the operator: the send is refused" drop_is sendState failed
check "… nothing run, nothing through pkexec" test "$(grep -c '^file cp' "$tools/log")|$(grep -c 'file' "$tools/pkexec.log")" = "0|0"
show_item taildropNeedsOperator
screenshot settings-tailscale-taildrop-not-operator

# A file arrives for a user who is not the operator: told, nothing offered that needs root
arrive "holiday.jpg" "jpeg data"
check_within 10 "an arrival: noticed (a notification)" drop_is notices 1
check "… files waiting (the bus's FilesWaiting), the count unknown (files/ needs write access)" test "$(ts_drop_field busWaiting)|$(ts_drop_field waitingCount)" = "true|-1"
entry_says_received() { shell_ipc tailscale state | grep -q '"status":"Tailnet only[^"]*Files received'; }
check_within 5 "… the entry's status line says so" entry_says_received
check "… no attention" test "$(ts_field attention)" = ""
check "… no inbox access tried" test "$(grep -c 'localapi/v0/files/' "$tools/log")" = 0
show_item taildropSummary
screenshot settings-tailscale-taildrop-waiting

# This user becomes the operator (as `set --operator=<user>` would leave it: the prefs name the
# user, and the stand-ins grant the operator's access) — then saving needs no password. The
# user is the one the shell's system facts name (module API 1.13, Api.system.userName): in
# module test mode the test kit's made-up one, "tester"
user_name=tester
printf 'OperatorUser=%s\n' "$user_name" >> "$tools/state/prefs"
printf '%s\n' "$user_name" > "$tools/state/user"
# … and announced on the bus as the daemon does after any change of its prefs (an arrival alone
# reads nothing again): the stand-in's own prefs, on one line, its call kept out of the logs
prefs_now=$(TS_FAKE_LOG=/dev/null TS_FAKE_CALLS=/dev/null "$standins/tailscale" debug prefs | tr -d '\n')
printf '{"Prefs":%s}\n' "$prefs_now" >> "$tools/bus.jsonl"
arrive ".bashrc" "echo pwned"
check_within 10 "the operator: both waiting files listed" drop_is waitingCount 2
# Sending as the operator: as the user, never through pkexec, holding no change lock
shell_ipc tailscale sendFile nPEER4CNTRL "$WORK/send-me.txt" > /dev/null
check_within 15 "send a file to peer4: sent" drop_is sendState done
check "… the file's outcome: sent" drop_is sendOutcomes sent
check "… \`file cp -- <path> 100.64.0.4:\` as the user" grep -qxF "file cp -- $WORK/send-me.txt 100.64.0.4:" "$tools/log"
check "… never through pkexec" test "$(grep -c 'file' "$tools/pkexec.log")" = 0
check "… the stand-in daemon got the very file" test "$(cat "$WORK/send-me.txt")" = "$(cat "$tools/state/sent/send-me.txt" 2> /dev/null)"
show_item taildropSummary
screenshot settings-tailscale-taildrop-sent
check "… saving offered" drop_is canSave true
shell_ipc tailscale saveReceived > /dev/null
check_within 10 "save: both saved" drop_is saved "saved,saved"
check "… into the bed's download folder, the hidden name made visible" test -f "$downloads/holiday.jpg" -a -f "$downloads/bashrc" -a ! -e "$downloads/.bashrc"
check "… owned by this user" test "$(stat -c %u "$downloads/holiday.jpg")|$(stat -c %u "$downloads/bashrc")" = "$(id -u)|$(id -u)"
check "… the contents as sent" test "$(cat "$downloads/holiday.jpg")" = "jpeg data"
check "… nothing else in the folder (no staging left)" test "$(ls -A "$downloads" | wc -l)" = 2
check_within 5 "… Tailscale's inbox emptied" drop_is waitingCount 0
check "… never through pkexec, never \`file get\`" test "$(grep -c 'file.get\|localapi' "$tools/pkexec.log")|$(grep -c '^file get' "$tools/log")" = "0|0"
show_item taildropSummary
screenshot settings-tailscale-taildrop-saved
check "… the page built without an error or a warning" test "$(module_errors)" = "[]"

# ---- Step 5: serve and Funnel, tailnet lock ----
ts_serve_field() { shell_ipc tailscale serve 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(",".join(map(lambda x: str(x).lower() if isinstance(x,bool) else str(x),v)) if isinstance(v,list) else (str(v).lower() if isinstance(v,bool) else v))' "$1" 2> /dev/null; }
serve_is() { [ "$(ts_serve_field "$1")" = "$2" ]; }
click_item() { # click_item <objectName>: a click in the middle of a page item
    local rect at x y
    rect=$(settings_rect "$1")
    at=$(settings_window_at)
    read -r x y < <(python3 -I -c 'import json,sys; r, a = json.loads(sys.argv[1]), json.loads(sys.argv[2]); print(a[0] + r["x"] + r["width"] // 2, a[1] + r["y"] + r["height"] // 2)' "$rect" "$at")
    move_pointer "$x" "$y"
    sleep 0.3
    send_input "click left"
}
# The tailnet allows HTTPS and Funnel (the stand-in adds these to Self's CapMap), this node's name
printf 'https\nfunnel\nhttps://tailscale.com/cap/funnel-ports?ports=443,8443,10000\n' > "$tools/state/caps"
printf 'self.example-tailnet.ts.net\n' > "$tools/state/cert-domains"
shell_ipc tailscale refresh > /dev/null
check_within 10 "serve: HTTPS and Funnel allowed (status's capabilities)" serve_is canFunnel true
show_item tailscaleServeToggle
click_item tailscaleServeToggle
check_within 10 "the Serve section opened on screen reads what is shared: nothing" serve_is read true
check "… nothing shared" serve_is entries 0
shell_ipc tailscale sharePort 443 3000 > /dev/null
check_within 15 "share port 3000: listed" serve_is entries 1
check "… HTTPS on 443, a local proxy, with its link" test "$(ts_serve_field types)|$(ts_serve_field ports)|$(ts_serve_field whats)|$(ts_serve_field urls)" = "https|443|proxy|1"
check "… as the operator (since Taildrop above), plainly: the module's own argv" grep -qx "serve --bg --yes --https=443 http://127.0.0.1:3000" "$tools/log"
check "… no pkexec for it" test "$(grep -cP "\t(serve|funnel)\t" "$tools/pkexec.log")" = 0
check "… not public" serve_is funnel false
sleep 1
show_item tailscaleServeToggle
screenshot settings-tailscale-serve
shell_ipc tailscale setFunnel 443 true > /dev/null
check_within 15 "Funnel on: the public mark" serve_is funnel true
check "… funnel --bg --yes --https=443 with the same target" grep -qx "funnel --bg --yes --https=443 http://127.0.0.1:3000" "$tools/log"
check_within 5 "… the \"Public\" mark on the page" item_on_screen tailscaleServePublic
sleep 1
screenshot settings-tailscale-funnel
check "… the page built without an error or a warning" test "$(module_errors)" = "[]"
# Tailnet lock: this node locked out → the entry asks for the user
ts_lock_field() { shell_ipc tailscale tailnetLock 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(str(v).lower() if isinstance(v,bool) else v)' "$1" 2> /dev/null; }
check_within 10 "tailnet lock read: off" test "$(ts_lock_field read)|$(ts_lock_field enabled)" = "true|false"
cp "$tools/fixtures/lock-locked-out.json" "$tools/state/lock.json"
shell_ipc tailscale readTailnetLock > /dev/null
check_within 10 "locked out by tailnet lock: read" test "$(ts_lock_field lockedOut)" = true
check_within 5 "… the entry needs the user: Open web console" ts_is attentionAction "Open web console"
show_item tailscaleLockState
screenshot settings-tailscale-locked-out
rm -f "$tools/state/lock.json"
shell_ipc tailscale readTailnetLock > /dev/null
check_within 10 "… signed again (lock.json gone): no attention" ts_is attentionAction ""
shell_ipc settings close > /dev/null

# ---- Step 6: the module's own bar widget and its popup ----
# On the bed's bar through its settings (bar.left above); found where it is by the shell's
# `shelltest cellRect`, its popup's items by `shelltest popupItemRect`
ts_widget_field() { shell_ipc tailscale widget 2> /dev/null | python3 -I -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(str(v).lower() if isinstance(v,bool) else v)' "$1" 2> /dev/null; }
widget_is() { [ "$(ts_widget_field "$1")" = "$2" ]; }
click_rect() { # click_rect <rect JSON>: a click at its centre
    move_pointer "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["x"] + r["width"] // 2)' "$1")" \
        "$(python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); print(r["y"] + r["height"] // 2)' "$1")"
    send_input "click left"
}
popup_content_is() { shell_ipc shelltest popupState | python3 -I -c 'import json,sys; s=json.load(sys.stdin); sys.exit(0 if s["open"] and s["content"] == sys.argv[1] else 1)' "$1"; }
widget_cell() { shell_ipc shelltest cellRect tailscale; }
widget_shown() { python3 -I -c 'import json,sys; r=json.loads(sys.argv[1]); sys.exit(0 if r.get("width",0) > 0 else 1)' "$(widget_cell)"; }
# This computer stops offering itself as an exit node: the daemon refuses to use one meanwhile
shell_ipc tailscale advertiseExitNode false > /dev/null
check_within 10 "widget: this computer no longer offers an exit node" sharing_is exitNode false
arrive "notes.txt" "notes"
check_within 10 "widget: a file waits (for the badge)" drop_is waitingCount 1
check_within 10 "the Tailscale widget is on the bar" widget_shown
check "… it shows connected" widget_is kind connected
check "… in the accent" widget_is tone accent
check "… with the badge: one file waiting" widget_is badge 1
widget_rect=$(widget_cell)
log "tailscale widget: $widget_rect"
click_rect "$widget_rect"
check_within 5 "a click on it opens its popup" popup_content_is tailscale
check_within 5 "… Disconnect offered" item_shown tailscalePopupDisconnect
check "… this device's addresses" item_shown tailscalePopupSelf
check "… the devices" item_shown tailscalePopupDevice
check "… Save for the waiting file (the operator)" item_shown tailscalePopupSave
check "… Settings…" item_shown tailscalePopupSettings
sleep 1
screenshot widget-popup
click_rect "$(item_rect tailscalePopupSave)"
check_within 10 "Save in the popup: the file saved" test -f "$downloads/notes.txt"
check_within 5 "… the badge gone" widget_is badge ""
# The exit node from the popup's chooser: the header opens the list, the first node chosen
check_within 5 "the popup's exit-node chooser" item_shown tailscaleExitNodeHeader
click_rect "$(item_rect tailscaleExitNodeHeader)"
check_within 5 "… its list open" item_shown tailscaleExitNode-2
pkexec_before=$(grep -c . "$tools/pkexec.log")
click_rect "$(item_rect tailscaleExitNode-2)"
check_within 10 "an exit node chosen in the popup: in use" ts_is exitNode true
check "… set --exit-node=<its address>, run plainly" grep -qx "set --exit-node=100\.64\.0\.[0-9]*" "$tools/log"
check_within 5 "… the widget shows it (its mark)" widget_is kind exit-node
check "… run as the operator, never through pkexec" test "$(grep -c . "$tools/pkexec.log")" = "$pkexec_before"
sleep 1
screenshot widget-popup-exit-node
check_within 5 "the popup still open" popup_content_is tailscale
click_rect "$(item_rect tailscaleExitNodeHeader)"
check_within 5 "… the list open again" item_shown tailscaleExitNode-0
click_rect "$(item_rect tailscaleExitNode-0)"
check_within 10 "\"None\" in the popup: no exit node" ts_is exitNode false
check_within 5 "… the widget back to connected" widget_is kind connected
check "… the popup built without an error or a warning" test "$(module_errors)" = "[]"
# Left open for the lock below: the lock screen must cover it


check "the stand-ins were called (their log)" test "$(grep -c . "$tools/log")" -gt 3
outside_calls() { grep -cv "^$standins/[a-z-]*\$" "$tools/calls"; }
check "every program the module ran was one of its stand-ins: each call's path under $standins" test "$(grep -c . "$tools/calls")" -gt 3 -a "$(outside_calls)" = 0
# pkexec's words: the shell's own timeout (any trusted one), then only the stand-ins' paths
outside_pkexec() { awk -F '\t' -v dir="$standins/" '$2 !~ /\/timeout$/ { bad++ } { for (i = 3; i <= NF; i++) if ($i ~ /^\// && index($i, dir) != 1) bad++ } END { print bad + 0 }' "$tools/pkexec.log"; }
check "… and every path handed to pkexec too (the shell's timeout first)" test "$(grep -c . "$tools/pkexec.log")" -gt 0 -a "$(outside_pkexec)" = 0
check "… and as many calls of the stand-in tailscale as its log has lines (none bypassed it)" \
    test "$(grep -cx "$standins/tailscale" "$tools/calls")" -ge "$(grep -cvE '^(curl|xdg-open|systemctl|nmcli|openssl) |^$' "$tools/log")"

# The lock, with the module loaded and streaming
lock_by_ipc
check_within 5 "lock by IPC locks the compositor" compositor_locked
check_within 5 "the compositor confirmed it" state_is secure true
# A file arriving while locked: the module adds nothing to the lock screen (no slot there); its
# notification is the shell's, shown as the lock screen's privacy setting allows; nothing saved
log "popup while locked: $(shell_ipc shelltest popupState) (under the lock surface: the screenshot shows only the lock screen)"
notices_before=$(ts_drop_field notices)
arrive "while-locked.txt" "x"
check_within 10 "an arrival while locked: noticed (the shell's notification)" drop_is notices "$((notices_before + 1))"
sleep 1
screenshot locked-after-arrival
check "… not saved by itself (auto-save is off)" test ! -e "$downloads/while-locked.txt"
wake_prompt || fail "the prompt did not wake"
check_within 5 "the methods are known" state_is armed true
type_text "$LOCKTEST_PASSWORD"
press_key Return
check_within 10 "the password unlocks" compositor_unlocked
check "the same shell throughout (nothing crashed it)" test "$(_find_shell_pid)" = "$SHELL_PID"
check "Tailscale still connected after the lock" ts_is state activated
check "no protocol error" no_protocol_errors
