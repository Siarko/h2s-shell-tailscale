# Changelog

Current version: 0.6.0 (`module/module.json`).

## Unreleased

Needs h2s-shell with module API 1.33.

### Added

- Tailscale as one entry among the shell's VPNs, in every state.
- The entry's button for what needs you: log in, key expired, approval, start the service, exit node offline, locked out.
- Connect, disconnect, log in and log out.
- Login link opened in the browser or copied. Setting `mod.tailscale.openLoginInBrowser`.
- Exit node chooser in the network popup and on the page, with Mullvad locations and a filter.
- "Allow the local network", accepted routes, Tailscale DNS and shields up.
- Exit node per Wi-Fi or Ethernet network.
- The exit-node mark also on the network popup's Wi-Fi rows and wired line, for a saved network that has an exit node set.
- VPN card: tailnet, account, this device, exit node, key expiry, warnings.
- Settings page under Settings → System → Network → Tailscale.
- Accounts: show, switch, add, remove, nickname.
- This device: rename, addresses, MagicDNS name, home relay, key expiry.
- Key expiry warning from 14 days, on the entry's status line within 7 days.
- Devices list with ping, traffic, "Send file…" and "Copy ssh command".
- Sharing: exit node and subnet route offers with their approval state.
- IP forwarding check with the NixOS lines to fix it.
- Web interface, app connector, source NAT, stateful filtering, peer relay, posture reports.
- Tailscale's SSH server switch.
- Update checks and automatic updates.
- Taildrop: send files, save received ones by hand or automatically.
- Taildrop sends: one file at a time per device, to several devices at once; a second send to a device waits instead of being refused. Sends have no time limit: a file with no progress shows "No progress for N min" with Skip and "Send now". IPC `cancelTransfer`, `skipFile`, `nowFile`.
- Taildrop saves: each received file on its own, with progress on the page and no time limit; Disconnect and other changes no longer wait for a save. A file with no progress shows "No progress for N min" with Skip (it stays waiting) and "Fetch now". Logging out or switching accounts stops the saves; Save is off while it runs.
- Taildrop on the page: sends and saves in one list of transfers, a title with Cancel or Clear per transfer, a row per file with its bar, its state, Skip and "Send now" / "Fetch now"; files still coming in as rows too. The page's Cancel and Clear for all sends and its lines of saved files are gone.
- Taildrop on the page: several devices at once — the device buttons turn on and off, Send says "Send to laptop" or "Send to 3 devices", one transfer per device with the same files.
- Taildrop in the bar popup: with more than 2 files in its transfers, a second panel beside the first, as the calendar's, with a header per device and a row per file (sends from the page too), and "Received files"; with fewer, the lines under the devices and the received files show a stalled file with Skip and "Send now" / "Fetch now". The saves show "Saving 2 of 5" with a bar. A second send to a device shows on its line, and Cancel stops both; "Send file…" works while a send to the device runs.
- Serve and Funnel: share local ports over HTTPS or TCP, Funnel per share, remove, stop all.
- HTTPS certificate for this device's MagicDNS name.
- Tailnet lock status.
- Diagnostics: version, netcheck, DNS status, health warnings, "Copy diagnostics".
- "Make <user> the operator", with the NixOS line to keep it.
- Bar widget "Tailscale" with a popup and options for text, badge and device count.
- Live updates from tailscaled's event bus, with a 60 s poll and a re-read after sleep.
- Facts `tailscale.connected` and `tailscale.exitNodeInUse`.
- IPC target `tailscale`.
- Tailscale installed or started later is found without a restart. "Check again" and IPC `recheck`.
- A failed Connect, Disconnect, Log in or Start shows its reason on the entry's status line.
- A daemon fresh from the package offers Log in.
- Funnel turned off again when something else landed on its port. A notification says so. When that needs a password after the click is over, "Turn off Funnel" asks for it on the page.
- Exit node by network: an open choice is applied once its node is back or you become the operator.
- Exit node by network: one notification per change. A pick by hand while a choice is open stays.
- IPC `state` fields `failure`, `backendState`, `haveNodeKey`, `wantRunning`, `loggedOut`, `tools`.
- Parsing rules, fixtures and stand-in tools for the tests.

### Changed

- Text from Tailscale shows as plain text. Addresses on the status line and in notifications show as `[address]`.
- Read failures are logged once per change, not on every try.
- Large tailnets are read: an answer up to 32 MB. A longer one counts as a failed read, logged as "The answer was too long."
- Reads while Tailscale is missing or stopped follow a backoff from 5 s to 60 s.
- Funnel is refused on ports of terminal sessions and Tailscale Services.
- The programs it runs (`tailscale`, `timeout`, `curl`, `systemctl`, `openssl`) are the ones the shell finds and judges. Only `tailscale` must be one your user cannot replace: it is the one run as administrator.
- Changes that need an administrator run through the shell: its password prompt says "Module: Tailscale" and what for, for example "Authorization: Connect". A change that is not allowed is told by the shell; for Connect, Disconnect and Log in "Not allowed." also shows on the entry, and for a share or Funnel in the Serve section. A run the shell refuses before asking says why in plain words.
- A login cancelled while it waits for the password says "Login cancelled." Only one already running as administrator says it runs on until its time limit.
- Links and the Taildrop folder open through the shell.
- IP forwarding, the download folder and the data folder come from the shell's system facts.
- The notification of received Taildrop files lists one name per line.
- IPC `state`: `testMode` in place of `toolsMode`; `tools` names `tailscale`, `timeout`, `curl`, `systemctl`.
- Commands run through the shell's command runner, each with its time limit. The card no longer warns when coreutils `timeout` is missing: the shell then keeps the limits itself, but it can stop only the command it started, not what that command started in turn. Getting a certificate and saving Taildrop files keep their own `timeout` where it is found, so those end on time either way.
- The popup shows as many devices as the preset of the bar entry that opened it, as the shell tells it.
- Certificates are kept in the module's data folder (`…/h2s-shell/module-data/tailscale/certs`). Certificates got before stay in `…/h2s-shell/tailscale/certs`; they are not moved.
- A notification for received files lists the names on one line, separated by commas, as plain text.
- "Another VPN is also on" and the card's note about two VPNs count only VPNs that take all traffic (for the exit node) or bring their own DNS (for Tailscale's DNS). A split VPN without its own DNS gets a warning only when its routes overlap the tailnet or the subnet routes Tailscale carries.
- The user, the host name, the local networks and the home folder come from the shell's facts; the module runs no `id`, `ip addr` or read of `/proc` of its own.
- The exit node per network waits until the shell has read the networks whole, not merely until it lists one.
- Tailscale's entry tells the shell what it does with the traffic: a full tunnel through an exit node, its DNS, the networks it carries. What it cannot know whole (the peers not read yet, more than 256 routes, DNS with MagicDNS off) it leaves unknown.
- Log lines through the shell's module log: a changed reason reads "failed: <reason>" again rather than "still failing, now: <reason>".
- Its row in the network popup and its part of the VPN card are the manifest's `anchors` (the places under its row and in its opened card) instead of `slots`; the shell no longer lists them as deprecated.
- Sizes, times ("5 min ago") and addresses use the shell's helpers; the state follows the shell's minute clock, and an exit node's offline grace ends on time.
- "Send file…" in the bar popup stays in the popup: the shell's file chooser, then a row under the device with the files, Send and "×", then the shell's progress bar with Cancel and the result (the bar sliding while no size is known, full in the success colour when sent, in the danger colour when the send failed). Each device keeps its own files. The settings window no longer opens.
- Taildrop's files and its folder for received files are chosen in the shell's file chooser instead of the module's own dialogs.
- Taildrop's sends and saves and the event stream end with the shell: a crashed or restarted shell leaves none running.
- A Taildrop file stopped (Skip, Cancel, logging out) after it was already moved into the folder shows "Saved", not "Skipped".
- The exit node per network is set on the network's own card (Settings → System → Network, a saved Wi-Fi or Ethernet network, opened): "Tailscale exit node". While the network routes through an exit node (a node or "Automatic", not "No exit node"), the card's name line shows the exit-node mark, with the choice in the shell's tooltip. The table on the Tailscale page is gone. Choices made before are kept.
- A choice in the exit node chooser is for now, once Tailscale made the change (not when it failed or the password prompt was dismissed): it wins over the networks' choices until "Default", a wake from sleep or a restart, and the network's choice then applies again; with no network's choice up, no exit node is used. The chooser shows "Default" while a choice is for now, with what it brings back, and its header says "for now" or "for <network>" (only while that network's exit node is still the one in use).
- Exit node names from other devices show on one line: line breaks and invisible direction marks are dropped.
- The views use the shell's public elements instead of its internal ones; the shell lists no deprecations for the module.
- The lock beside an account's "Switch" no longer shows for the operator, who switches without a password.
- "Funnel on" is a warning button, not a danger one: it asks first as before.
- Warning lines on the page, the card and the popup are the shell's notice line.

### Removed

- The test seams `H2S_TAILSCALE_TOOLS`, `H2S_TAILSCALE_FORWARDING_DIR`, `H2S_TAILSCALE_DOWNLOAD_DIR`, `H2S_TAILSCALE_CERT_DIR`. Tests use the shell's module test mode; the stand-ins are in `module/tests/stand-in`.

### Fixed

- A button that asks first ("Log out", "Remove", "Funnel on", "Stop all") no longer keeps its question while hidden or after what it acts on changed: shown again, it asks again instead of acting on one click.
