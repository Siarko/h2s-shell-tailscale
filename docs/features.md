# Features

What each part of the module does, from the user's side.
Who may do what is in [privileges.md](privileges.md).

## Where it shows up

| Place | Content |
|---|---|
| Network popup, VPN section | the Tailscale entry, its exit node chooser, the login link |
| VPN card (Settings → System → Network → VPN) | tailnet, account, this device, exit node, key expiry, warnings |
| Network popup, Wi-Fi rows and the wired line | the exit-node mark on the name line of a saved network that has one set |
| Saved Wi-Fi and Ethernet cards (Settings → System → Network) | the exit node for that network; a mark on the name line when one is set |
| Settings → System → Network → Tailscale | the module's page with everything below |
| Bar widget "Tailscale" | icon, optional text, badge, popup |

## The VPN entry

The entry is called "Tailscale", or "Tailscale · <tailnet>" for an organisation's tailnet.
It never shows an e-mail address.

Its status line reads "Off", "Starting…", "Tailnet only" or "Via <exit node>".
Within 7 days of key expiry it adds "key expires in N days".

When something needs you, the entry says so and offers one button:

| Situation | Button |
|---|---|
| logged out | Log in |
| a daemon fresh from the package (no node key) | Log in |
| key expired | Log in |
| waiting for an admin's approval | opens the web console |
| `tailscaled` not running | Start |
| `tailscale` not installed | Check again |
| not trusted | Check again |
| exit node offline for over a minute | Use none |
| locked out by tailnet lock (while connected) | Open web console |

The entry also covers "Not answering — state unknown".
"Not trusted" means the `tailscale` the shell found on PATH could be replaced by your user. Then nothing runs.

### Looking again

Tailscale may be installed, fixed or started while the shell runs.
The module finds it without a restart of the shell.

- While Tailscale is not installed, not trusted or its service is not running, the module looks again by itself.
- The first look comes after 5 s. The wait doubles up to 60 s.
- Opening the page, the bar popup, the network popup or the VPN card looks again at once, at most every 2 s. It also starts the wait over.
- "Check again" looks at once. It is the entry's button while Tailscale is not found.
- The page also shows "Check again" while the service is down, the state is not readable, or Tailscale does not answer.
- The IPC call `recheck` does the same.

### When a click fails

A failed Connect, Disconnect, Log in or Start puts its reason on the entry's status line.
The entry's button stays the one its state needs.
A notification says it too, if a notification daemon runs.

- The reason goes when the state changes, a change succeeds, a connect starts, or you press the entry's button again.
- The first read after the failure checks it. If Tailscale is connected by then, the reason goes.
- A time limit or a bare exit status has no words of its own. Then the line shows the daemon's own error, or a health warning that cuts the connection.
- A refused or cancelled Start says "Not started."
- A service that stops within 30 s of Start says "Tailscale stopped right after starting."
- Connect or Disconnect while the state is unknown reads first and then acts. If the state stays unknown, the line says "Couldn't read Tailscale's state."
- Only clicks do this. A connect or disconnect from the shell or the IPC gives a notification only. If it needs a password, the entry shows a button.
- Failures of the exit node by network and of serve changes never use the entry's status line.

Text from Tailscale is shown as plain text: one line, `<`, `>` and `&` as look-alikes.
On the status line and in notifications, IP addresses show as `[address]`.

## Connection

- Connect runs a bare `tailscale up`. Disconnect runs `tailscale down`.
- Log in runs a bare `tailscale login`. The login page opens in the browser. The link can also be copied.
- A login can be cancelled. It gives up after 10 minutes. Cancelled while the password is asked, it says "Login cancelled."
- Log out asks for confirmation first.
- A daemon in NoState with a node key and WantRunning off counts as off. Connect runs `tailscale up`.

## Exit node

- Choose none, the suggested node, one of the tailnet's own, or a Mullvad location.
- Mullvad locations are grouped by country, then city.
- Offline nodes are shown but cannot be chosen.
- A filter appears when the list is long.
- "Allow the local network" keeps the LAN reachable while an exit node is in use.
- A line appears when another VPN that takes all traffic (or may) is up beside the exit node, or one whose routes overlap the tailnet or the subnet routes in use. Any other split VPN does not count.

### By network

Each saved Wi-Fi and Ethernet network's card has "Tailscale exit node" when opened: "Not set",
"No exit node", "Automatic" or one of the tailnet's exit nodes.
While the network routes through an exit node (a node or "Automatic"), the card's name line shows the exit-node mark, open or closed.
The network popup shows the same mark on that network's name line: its Wi-Fi row, or the wired line while its profile is up. A Wi-Fi network that is not saved has no mark.
Its tooltip names the choice, for example "Tailscale: Exit node: home-server".
"No exit node" shows no mark.
Node names are shown on one line: line breaks, control characters and invisible direction marks are dropped.

- When the set of marked networks that are up changes, the module sets the exit node once.
- An exit node changed outside the shell afterwards (the `tailscale` command) stays until the networks change.
- A drop to no marked network shorter than 30 s does not count.
- While Tailscale is off or starting, the module waits. It never turns Tailscale on.
- It runs as an automatic change: never a password prompt. It waits while another change runs or Serve checks a Funnel.

A choice that cannot be applied stays open. It is applied once the reason goes:

| Reason | Shown on the network's card |
|---|---|
| the chosen node is offline or gone | The chosen exit node is not available |
| your user is not the operator | Needs the operator |
| this computer offers itself as an exit node | why using one is refused |
| two marked networks up want different nodes | Two networks want different exit nodes |
| the change failed | Tailscale's error |

- Each open choice gives one notification, "Exit node for this network". The same networks and choice never notify twice.
- A failed change is not tried again for the same networks and choice. It is tried again when the networks change, and once after a restart of the shell.
- An exit node changed outside the shell while a choice is open ends it. The change stays until the networks change, also across a restart.
- The open choice is kept in the store under `exitByNetwork.held`.

### For now

A choice in the exit node chooser (the popup, the network popup, the page) is for now, once Tailscale made the change.
A change that failed, timed out, was refused while another change ran, or whose password prompt was dismissed changes nothing: the networks' choices apply as before.
Only a choice in the shell's chooser is for now; a change with the `tailscale` command is not.
It wins over the networks' choices, whatever networks come and go (joining a network with its own choice keeps it), until one of these:

- "Default" in the chooser. It shows while a choice is for now, with what it brings back: the networks' choice, for example "Café: home-server", or "No exit node".
- The computer wakes from sleep or hibernation.
- The module's main is built again: the shell or the computer restarts, the shell reloads, the module is turned off and on. The choice is kept in memory only.

Then the choice of the networks up applies again, as an automatic change (without the operator: "Needs the operator", no password prompt).
With no network's choice up, no exit node is used: at once after "Default", after a wake once no marked network has been up for 30 s (the network that comes back after a wake applies its own choice instead).
Two marked networks up that want different nodes: nothing is applied.
A choice whose change was still running when the computer woke is for now once it succeeded.
The chooser's header says which one is in effect: "for now", or "for Café" while the network's choice is applied and still the exit node in use (not after a change with the `tailscale` command).

## Network switches

| Switch | Command |
|---|---|
| Use routes from other devices | `set --accept-routes` |
| Use Tailscale's DNS | `set --accept-dns` |
| Block incoming connections | `set --shields-up` |

## Accounts

- The account in use and its tailnet are always shown.
- "Show accounts" reads the list (`switch --list --json`). It is kept in memory only.
- Switch to another account, or remove one that is not in use.
- "Add account" runs a bare `tailscale login`. It disconnects first.
- Set a nickname for the account in use.

`tailscale login` always moves to a new, empty profile first.
Logging in again with the same account resets this device's Tailscale settings.
If a login does not finish, the page offers "Switch back" to the previous account.

## This device

- Name, rename, or go back to the system's host name.
- A name must be one DNS label: letters, digits and inner dashes, at most 63 characters.
- Tailscale addresses and MagicDNS name, copied with a click.
- Online state and home relay.
- Key expiry. A warning starts 14 days before. The page links the web console to renew the key.

A personal tailnet is shown by its MagicDNS suffix, for example `tail1234.ts.net`.

## Devices

Each row shows name, owner, system, online or last seen, direct or relayed, and addresses to copy.
The traffic counters update while the page is open.

| Action | When |
|---|---|
| Ping | always; one ping, "direct, 4 ms" or "relayed (DERP fra), 31 ms" |
| Copy ssh command | the device runs Tailscale SSH |

## Sharing

- Offer this computer as an exit node.
- Offer subnet routes. A route is checked before it is sent.
- Each offer shows its approval: approved, waiting for an admin, standby, or unknown.
- The web console's page for this machine is linked while something waits.
- IP forwarding is read from `/proc`. If it is off, the page shows the NixOS lines to fix it.
- "Share this computer's settings": Tailscale's settings page on port 5252 for the tailnet, with its link.

Under **More**:

- app connector
- source NAT for offered routes
- stateful filtering
- peer relay port
- posture reports
- netfilter mode and tags (read only)

Offering an exit node and using one exclude each other. The page says so and offers "Stop using it".

## SSH

- Turn Tailscale's SSH server on or off.
- Who may log in is set by the tailnet's access rules. The page links them.
- The switch is off with a reason when the tailnet does not allow SSH.
- The system's `sshd` is not touched.

## Taildrop

Needs your user to be Tailscale's operator.

- The switch in the page's "Taildrop" heading turns Taildrop on or off on this computer (setting `mod.tailscale.taildrop`, on by default). Off, the module sends nothing (the panel has no send part, the bar popup no "Send file…", and the IPC `sendFile` is refused with "Taildrop is off"), received files raise no notification and are not saved by themselves (the auto-save switch shows off and cannot be changed), new transfers get no progress notification, and the bar widget shows no badge. Turning it off lets the files being sent or saved at that moment finish, with their "×"; the files of a send not started yet are cancelled ("Stopped: Taildrop off"), and the files chosen on the page and in the bar popup are dropped. Off is this module's only: Tailscale still accepts every file a device of the tailnet sends here and keeps it in its inbox until it is saved. The page shows one muted pill in place of its summary ("⏻ Off · 2 in inbox", or "Off" with none waiting), the panel says "Taildrop is off here. Tailscale still accepts files sent to this computer and keeps them in its inbox until saved." and lists the waiting files with Save, Save in… and Open folder, and the bar popup shows their count with Save and Save in…. Turned on again, one notification names the files that came while it was off, with Save (and Save in… while auto-save is off); auto-save, if it is on, leaves them to you and saves the files that arrive after that. Refusing files altogether is not this computer's choice in Tailscale: the tailnet's admin decides who may send files.

- The page's Taildrop part sums up its transfers in two pills, then "Files…", which opens a panel from the right over the page: everything that sends, receives and lists files. "↑ Sending 2/6" counts the files sent of those in the sends the page still shows; "↓ Receiving 1/3" the files saved of those to save (coming in, in Tailscale's inbox, being saved, saved). After the label each status present shows as its icon and a count in its colour (see "File statuses" below), with a tooltip ("3 queued"). A click on a pill expands it: one status per line under a rule ("⚠ 1 with no progress for 3 min", "✕ 1 failed · Not readable" — the reason when the failed files share one, else "2 failed"); a second click folds it. A pill whose statuses all go away folds and stays folded when new ones come. Finished, a pill reads "✓ Sent 5/5" in the success colour, or "Sent 4/5 ·" followed by what did not go ("✕ 1"); received files likewise ("✓ Saved 3/3"). A pill with no transfers goes; with neither, "No transfers". Files dropped on the row join the files to send and open the panel. Close, a click on the dimmed page, Escape and locking the session close the panel. Under the row the settings: "Save to" with Choose… and Default, "If the name is taken", "Save incoming files automatically" and "Transfer notifications", each control at the right end of its row. They are the module's settings (see settings.md), so the folder, the name choice and automatic saving follow profiles.
- Send files to devices that can receive them. In the page's panel: choose files, paste absolute paths, or drop them, and pick one or more devices (each device's button turns on and off; offline ones cannot be picked). Send says where the files go ("Send to laptop", "Send to 3 devices"): each device gets its own transfer of the same files. A device that goes offline or leaves the tailnet drops out of the choice and is not picked again when it is back; logging in or out and switching accounts clear the choice. This is the settings page's one way to send: its device list has no "Send file…".
- From the bar popup: a device's "Send file…" opens the shell's file chooser, also while a send to it runs. The files chosen show in a row under that device ("2 files" for several, their names on Send's tooltip) with Send and "×" to drop them. A click on "2 files" opens the popup's files panel beside it, which lists each chosen file under the device's name with "Not sent" and its own "×"; a second click closes it, and it closes when the files are sent or dropped. After Send a line under the device shows that device's sends together (those started on the page too) ("3 files" when a second send waits behind the first): the share sent, one progress bar and "Cancel all", which asks "Cancel all?" and then stops all of them; a file with no progress makes the line say "No progress" instead of the share, failed files "1 failed"; then "Sent", why it failed, or "Cancelled", with Clear. The line starts with its status icon (see "File statuses"): a file with no progress puts the line and its bar in the warning colour, a failed one in the error colour. A new Send to the device replaces its last result. Send stays on while other sends run: a second send to the same device waits for the first, sends to other devices run at the same time. The bar slides while the size is not known yet; it ends full in the success colour when sent, in the error colour when the send failed, and goes when cancelled. The settings window does not open. Each device keeps its own files; a device with files, a send or its result stays in the popup's list past its limit until cleared. The popup and the page each clear a result for themselves. Another file chooser open: a note under the device (on the page, under the files or the folder).
- The popup's files: with 2 files or fewer in the transfers it shows (sends from the popup and from the page, and the saves, running or not cleared there; files refused before sending not counted), they stay on the lines under the devices and under the received files: one file shows its name alone with its state and "×" under it; a file with no progress shows its name on a line of its own and under it "No progress for 3 min" in the warning colour with only its "×", which asks "Cancel?" first; a waiting file shows "song.ogg · Queued" with "Send now" ("Fetch now" for a save; greyed while a file of the same name goes to that device). A device's line has "Cancel all", which asks "Cancel all?"; an ended line has Clear. With more, the popup opens a second panel on its right, as the calendar does: a header per device (its name, "Cancel all", which asks "Cancel all?", or Clear for its sends) with a row per file under it in the order they go, as on the page, and "Received files" for the saves; that panel scrolls on its own. The lines under the devices and the received files then show only how they go, without buttons. The popup goes back to one panel when transfers are cleared, and the shell animates the change. A send to a device the popup does not list (gone from the tailnet) opens the second panel too, where it has its header.
- Each file is sent on its own. The chosen files move into the send when you click Send (those that cannot be sent come back to the list).
- The page's panel lists sends and saves under the received files' buttons, as the popup's second panel does: first the files still coming from a peer under a "Receiving" header, as rows without buttons ("Receiving · 40 %"); then the saves under "Saving to Downloads · 2 files" (the folder's last part; "Saving · 3 files" when they go to several folders); then a header per device ("To laptop · 3 files"); a line between them, "Cancel all" while they run (it asks "Cancel all?", then stops all their files) and Clear once they ended; then a capsule per file, in the order they go (a second send's files after the first's): its name, a progress bar, and its status icon before "Sending · 67 %", "Saving · 12 %", "No progress for 3 min", "Sent", "Saved as photo (1).jpg", "Left waiting · name taken", "Cancelled" or why it failed. A file still going has a "×" that asks "Cancel?" and then stops only that file; a waiting file also has "Send now" / "Fetch now", which starts it at once beside what runs, past the limit of 4 at a time (greyed, "A file of this name is going there", while a file of the same name goes to that device). The bar ends full in the success colour when sent or saved, in the error colour when the file failed, and goes when cancelled. A file with no progress shows its text and bar in the warning colour, a failed one in the error colour. While the sends started on the page run and no file is chosen, Send turns into a "×" that asks "Cancel?" and stops them.
- One device gets one file at a time, in the order the sends were made (a send whose files are still being checked keeps its place); up to 4 files run at once across devices.
- Files and the folder for received files are chosen in the shell's file chooser. A chooser closed by the lock screen chooses nothing.
- Sends have no time limit. A file with no progress for 2 minutes says "No progress for N min" (only while the module can see progress: with Tailscale's event stream down, or without `curl`, a file just says "Sending…") on its row, with its "×" (stop that file, the next one goes on); "Send now" on a file behind it starts that one beside it (the stuck one keeps running and may still finish). Nothing stops by itself. Disconnect, logging in or out and switching accounts stop every send ("Stopped: disconnected").
- A file that cannot be sent because the program does not start says "The program could not be started."
- A send or save still running after 3 seconds shows a notification with a progress bar: "Sending 3 files to laptop" or "Saving 2 files", and under it the file being worked on with its place among the transfer's files ("holiday-photos.zip · 2 of 3"). A file with no progress says so there ("video.mp4: No progress for 3 min") with Skip, its only button, which stops that file as its "×" does but at once (a notification cannot ask first). The bar waves while the transfer moves and stands still when it stalls. At the end it says "Sent to laptop", "Saved 2 files" or "1 of 3 not sent · <reason>"; after a "×" that stops the whole transfer it says "Cancelled". Closing the notification leaves the transfer running. A transfer stopped by something else says why ("Stopped: disconnected"). A file that stalls for the first time, the end and such a stop bring the notification back on screen; Skip, a "×" and a file moving or stalling again do not. The result stays in the notification list after the transfer is cleared; turning the module off takes its notifications away. A shorter transfer shows none.
- The setting "Transfer notifications" on the page (`mod.tailscale.taildropNotifications`): "On screen until done" (the default) keeps the notification on screen for the whole transfer; "Briefly, then in the notification list" shows it for the usual time, then it goes on in the notification list. A change applies to transfers that start after it.
- Received files raise a notification ("2 files received", one name per line, as plain text) and show "2 files received" on the entry ("Files received" while the count is not known).
- Save them by hand or automatically (off by default).
- While "Save incoming files automatically" is off (or Taildrop is off on this computer), every place that offers saving — the arrival notification, the bar popup's received files and the panel's waiting files — has "Save" and "Save in…". "Save" saves into the folder from the settings; "Save in…" opens a folder chooser ("Save received files in") and saves the files waiting then into the folder chosen, for that save only: the setting stays as it is. The folder chosen goes through the same checks as the setting's (absolute, not a link, yours, writable) and each file through the same steps (a private staging folder inside it, the rename, then the removal from Tailscale's inbox). Closing the chooser saves nothing; a locked screen saves nothing and says "Screen locked, nothing saved"; a choice made after the account changed is dropped. With automatic saving on, only "Save" is offered, for what it left waiting, and nothing while no file waits.
- Each file is saved on its own, one at a time, with no time limit, while Disconnect and other changes stay free. A file with no progress for 2 minutes says "No progress for N min", with its "×" (stop that file; it stays waiting in Tailscale's inbox — unless it was already moved into the folder, then it shows "Saved" — and automatic saving leaves it until the next file arrives or you press Save); "Fetch now" on a waiting file starts it beside the stuck one, which keeps running and may still finish. Files that arrive while a save runs join it. Logging out or switching accounts stops the saves, and Save is off until it is over; Disconnect does not.
- Sends and saves end with the shell: a shell that crashes or restarts leaves none running.
- The folder defaults to `XDG_DOWNLOAD_DIR`, else `~/Downloads`.
- If the name is taken: Keep both, Replace or Leave waiting. Automatic saving never replaces.
- Received names are made safe: no separators, no hidden or leading-dash names, at most 200 bytes.
- "Open folder" opens the folder, never a file.

### File statuses

Every file is in one status, with one icon and one colour wherever it shows: the page's pills, a file's capsule (the icon before its state), the popup's lines.

| Status | Icon | Colour | On a capsule | In a pill |
|---|---|---|---|---|
| sending | ↑ | accent | "Sending · 40 %" | "1 sending" |
| receiving | ↓ | accent | "Receiving · 40 %" | "1 receiving" |
| saving | download | accent | "Saving · 70 %" | "1 saving to the folder" |
| in the inbox | tray | muted | "Left waiting · name taken" | "2 in Tailscale's inbox" |
| queued | clock | muted | "Queued" | "3 queued" |
| no progress | ⚠ | warning | "No progress for 3 min" | "1 with no progress for 3 min" |
| failed | ✕ | error | the reason ("Not readable") | "1 failed · Not readable" |
| cancelled | ⊘ | muted | "Cancelled" | "1 cancelled" |
| done | ✓ | success | "Sent", "Saved" | "5 done" |

Taildrop off shows ⏻, muted. The accent statuses keep their capsule's text in the secondary text colour; the others take their colour. A bar that moves (sending, receiving, saving) has a band of light passing through its filled part; a stalled, full or empty bar, one of unknown length and reduced motion have none.

## Serve and Funnel

- Lists what this computer serves, with its links. "Public" marks Funnel.
- Share a local port over HTTPS on 443, 8443 or 10000, with an optional path.
- Forward a TCP port.
- Turn Funnel on or off per HTTPS share.
- Remove one share, or stop all (`serve reset`).
- Missing requirements are listed with links: connected, MagicDNS, HTTPS certificates, the Funnel attribute and port, shields up off.

Funnel applies to a whole port.
"Funnel on" asks first and names the other shares on that port.
A port that holds anything the module does not create itself is never made public by the module.
Files, folders, sockets and redirects are such things.
So are the ports of terminal sessions (`serve` without `--bg`) and of Tailscale Services.
The page says "Change this one in a terminal".

- A new share on a terminal session's port is refused: "Port N is in use".
- A Funnel turned on in a terminal session counts as public.

### The check after Funnel

`tailscale serve` reads and writes the config itself, after the module planned the change.
Through pkexec, that happens after the password dialog.
So after Funnel goes on, the module reads the config again.
If the port then holds something the module would not make public, it turns Funnel off at once.

| Outcome | Message |
|---|---|
| turned off | Funnel off. Something else is on port N. |
| turning off failed | Couldn't turn Funnel off on port N. |
| turning off needs a password, and the click is over | Port N is public with something else on it. Turn Funnel off on Tailscale's page. |
| the config could not be read | Couldn't check port N. Funnel may still be on. |
| nothing the module can send turns it off | Port N is public. Turn Funnel off in a terminal. |

- The message shows on the page and as a notification titled "Funnel".
- Right after the click, turning Funnel off uses the click's origin. A click may ask for the password again.
- No other serve change starts during the check.
- If another change holds the lock, the check waits for it and tries again. After 5 tries it gives up with "Couldn't turn Funnel off".
- A check that waited never asks for a password. When turning Funnel off needs one, it says so.
- While Funnel is still on, the Serve section shows "Turn off Funnel". The password is asked at that click.
- A dismissed password prompt shows nothing; the button stays.

## Certificates

Needs the operator.

- "Get certificate" for this device's MagicDNS name.
- Files go to `${XDG_DATA_HOME:-~/.local/share}/h2s-shell/module-data/tailscale/certs`, in the module's data folder.
- The folder is 700. The key is 600, the certificate 644.
- The page shows the paths and, with `openssl`, the end date.
- Certificates are not renewed automatically.

## Tailnet lock

Status only: off, on and signed, or locked out.
The page shows the keys to copy and the number of trusted keys.
A status that could not be read is read again after 2 s, then 4 s, doubling up to a minute, while Tailscale runs.

## Diagnostics

Run only on "Check the network".

- client version
- `netcheck`: UDP, IPv4 and IPv6, NAT, port mapping, nearest relays, captive portal
- `dns status`: MagicDNS, resolvers, split DNS, search domains
- every health warning
- an available update (shown, never installed)

"Copy diagnostics" copies it all without keys, links or addresses.

## About

- Update checks (`--update-check`).
- Automatic updates (`--auto-update`). Off with a reason where the system updates Tailscale, as on NixOS.

## Bar widget and popup

The icon is Tailscale's VPN glyph. Its colour shows the state:

| Colour | State |
|---|---|
| dim | nothing to use: not installed, service stopped, state unknown |
| plain | off |
| accent, dimmed | connecting or disconnecting |
| accent | connected |
| warning | needs you |

A small globe shows while an exit node is in use.
A badge counts received files. It shows a dot when the count is unknown.

The popup holds:

- the state with Connect, Disconnect or the button the state needs
- account and tailnet
- the exit node chooser
- this device's addresses and name
- devices, online first, with "Send file…" for the operator (not while Taildrop is off) and "All devices…" past the limit; under a device, the files chosen for it with Send, then its sends' progress and result
- received files with Save (and Save in… while nothing saves by itself), then the saves' progress ("Saving 2 of 5") and result
- with more than 2 files in its transfers, a second panel with every file (see [Taildrop](#taildrop))
- "Settings…" and "Web console"

The widget and popup start no timers or processes of their own.
Widget options are in [settings.md](settings.md#bar-widget).
