# Architecture

## The split

Each feature has up to three files:

| Part | Role |
|---|---|
| `*Rules.qml` | pure functions: parse output, decide state, build every command's argv. Singletons. |
| `*Client.qml` | I/O only: runs processes, reads files, holds live state |
| `*Section.qml`, `*Table.qml` | UI on the settings page |

The rules hold every decision, so the suites test them with plain objects.

## Views

The views are built from the shell's public elements (`qs.api`: `SmallButton`, `InputField`,
`Dropdown`, `Pill`, `Checkbox`, `ToggleSwitch`, `PrivilegedMark`, `Notice`, `HoverTip`, `ProgressBar`, the settings blocks, the bar's base types).
The module needs module API 1.42. The page's section titles are `SectionTitle`s: Connection, the
first under the page's heading, without the line above it (`divider: false`); Serve, Certificates
and Diagnostics with their Show/Hide button inside the title. Taildrop's part of the page uses a `SectionTitle` with its
switch at the right end of the title's line, `SettingsRow`s with their controls at the right
end, the `SidePanel` that "Files…" opens over the page (`TaildropPanel.qml` inside it), and
two `StatusPill`s for its summary (`TaildropTransferRules.statusPills`; a pill whose parts
go away is folded, `pillExpanded`). Its progress bars are `ProgressBar`s with `wave` on while
the file moves (the rows' `wave`: sending, receiving, saving; never stalled).
On them the module picks a meaning (`kind`, `size`), never a colour or a size in pixels. A
button that asks first is a `ConfirmButton` (`ConfirmButton.qml`: the public button with
`confirm`), which takes its question back when it hides and when what it acts on, its
`subject`, changes. "Remove", "Log out", "Stop all", Taildrop's "×" (which asks "Cancel?")
and "Cancel all" are `danger`; "Funnel on" is `warning` (it goes on, but makes the share
public). On a capsule of the surface's colour (a Taildrop file's card, a device's row) a
secondary button's face does not show: `ConfirmButton`'s `outlined` draws its edge in the
theme's outline ("Send now", "Fetch now"). A warning line is a `Notice`, except
three that stand in one line: the "Public" mark on a share, the problem on a network's card
and the note in the popup's send row, each cut to one line. `PrivilegedMark` decides by itself whether it shows: a view that wants no
lock somewhere gives it an empty `need`, never its own `visible`.

What no public element fits is the module's own, from QtQuick items on `Api.theme`'s tokens:
the copy chips (`CopyChips.qml`), the device rows, the popup's device capsules, Taildrop's
file capsules (`TaildropFileCard.qml`) and the rules between its groups, the exit node list's
rows, the bar widget's glyph, mark and badge.

No view imports the shell's own elements (`qs.components`), so the module's status lists no
deprecations. The preset pane's pills (`TailscaleWidgetSettings.qml`) are public pills with
`textSize: "body"`.

## File map

```
module/
  module.json                  manifest: main, widget, two VPN anchors, four network card anchors, two network popup row anchors, page, settings, facts, programs, tests
  qmldir                       types and singletons
  Main.qml                     created by the shell's module host: client, VPN provider, IPC, facts
  TailscaleRules.qml           state, entry, devices, exit nodes, event bus, errors, commands
  TailscaleClient.qml          event stream, reads, actions, programs, runs as administrator
  TailscaleRow.qml             at popup.network.connections.vpn.row: exit node chooser, login link
  TailscaleCard.qml            at settings.network_vpn.vpns.card.settings: tailnet, account, device, warnings
  TailscalePage.qml            settings page "tailscale"
  ExitNodeChooser.qml          exit node list (row, page, popup)
  DeviceRow.qml                one device on the page
  CopyChips.qml                addresses and names to copy with a click
  ConfirmButton.qml            a button that asks first, its question taken back when it hides
  SharingSection.qml           exit node and route offers, forwarding, shared settings, More
  SshSection.qml               SSH server
  Taildrop{Rules,Client,Section}.qml     Taildrop
  TaildropPanel.qml            in the page's side panel: devices, files to send, Send, received files, the file list
  TaildropSendRow.qml          the popup's row under a device: files chosen, Send, its sends' line
  TaildropPopupState.qml       the popup's one line for a device's sends or the saves
  TaildropFilesPanel.qml       the popup's second panel: the file list, scrolling
  TaildropFileList.qml         the one file list: a header per device, its files' capsules
  TaildropFileCard.qml         a file's capsule: its name, status icon, state, buttons and bar
  TaildropStatusIcon.qml       a file's status icon in its status's colour (capsules, popup lines)
  TaildropTransferRules.qml    transfers: file states, the nine statuses, the summary pills, stalls, scheduling, offers, notifications, a file's save
  Serve{Rules,Client,Section}.qml        serve and Funnel
  Cert{Rules,Client,Section}.qml         certificates
  Lock{Rules,Client,Section}.qml         tailnet lock status
  NetworkExit{Rules,Client}.qml          exit node by network
  NetworkExitCard.qml          at the saved networks' card.settings: the network's exit node
  NetworkExitMark.qml          at their card.title and the network popup's row.title (Wi-Fi rows,
                               the wired line): the mark while one routes through an exit node
  TailscaleWidget.qml          bar widget "tailscale"
  TailscalePopup.qml           its popup
  TailscaleWidgetSettings.qml  its preset pane
  TailscaleWidgetRules.qml     icon state, text, badge, popup devices
  tests/                       QML suites; ScenarioHandle.qml, a handle for a suite's own client
  tests/stand-in/              fake tailscale, pkexec, curl, timeout, systemctl, openssl: the
                               manifest's testPrograms
fixtures/                      outputs of the tailscale CLI and local API
tools/stand-in/                fake xdg-open and nmcli, for the shell itself in the lock bed
tools/test.sh                  checks the stand-ins
tools/redact-status.jq         turns a real `status --json` into a fixture
tests/run.sh                   runs the QML suites
tests/lock-bed/                runs the real shell with the module and the stand-ins
```

## Lifetime

`Main.qml` owns one `TailscaleClient`. The client runs only while `module.active` is true.
Turning the module off destroys `Main`, which ends the stream, the timers and every command.
The feature clients (`TaildropClient`, `ServeClient`, …) hang off the main client.

The views (the widget, its popup, the page, the VPN row and card) reach the client through
the module's handle: `module.main?.client` (module API 1.15). It is null while the module is
off, and the views show nothing then.

The popup's device cap is the preset of the bar entry that opened it: the shell hands the
popup that entry as `opener` (`opener.preset`). The popup takes at most `availableHeight`,
which the shell keeps current, and scrolls past it.

## Running commands

- Every command goes through the shell's command runner (`CommandRunner`, module API 1.8):
  the reads, the changes, the stream, the scripts. `TailscaleClient._run` starts each.
- Each runs by its program's absolute path (`TailscaleRules.commandLine`), with the client's
  environment and a time limit (`TailscaleRules.runLimits`, the table in
  [privileges.md](privileges.md)). The stream, Taildrop's sends and its saves have none;
  they run with the runner's `endWithShell` (module API 1.33), so a crashed or restarted
  shell leaves none of them running.
- A run the client stops waiting for is cancelled: when the client stops, or an operation is
  given up. Its answer never reaches the code that started it.
- The runner's result is read by `TailscaleRules.runError`: timed out, not run, or the
  command's own error (`errorKind`).

## How state is read

- One `curl` reads the daemon's event bus at `/localapi/v0/watch-ipn-bus`.
- The socket is `/var/run/tailscale/tailscaled.sock`, else `/run/tailscale/tailscaled.sock`.
- The watch mask is 11414: state, prefs, health, suggested exit node, version. No private keys, no network map.
- State, login URL, errors and prefs are taken from each message at once.
- Most messages also trigger a re-read of `status --json` and `debug prefs`
  (`TailscaleRules.readsAfter`). Taildrop's progress, health, the suggested exit node and
  error messages trigger none. Re-reads are debounced and never overlap.
- When the stream ends, it restarts with a backoff from 1 s to 30 s.
  The client reads once only if the stream had been up: a message came, or it lived 10 s.
- A 60 s poll runs at all times, except while the look-again backoff runs.
- After the computer wakes (`module.resumed()`), the client reads again and restarts the stream, and a choice of exit node made for now ends (`NetworkExitClient.dropOverride(true)`); with no marked network up, the exit node is turned off once that lasted (`NetworkExitRules.decide`'s `clearUnmarked`).
- Device traffic is read every 3 s (`status --json` only), only while the page shows the devices.
- A read that times out marks the state stale. It is retried with a backoff from 2 s to 60 s.

Without `curl` there is no stream, only the poll.

### Looking again

`TailscaleRules.recheckPlan` says what to do while something is missing:

| Situation | Plan |
|---|---|
| `tailscale` not found or not trusted | `probe`: resolve the programs again |
| service not running, state not readable, or `status --json` failing | `read`: read again and start the stream |
| anything else | `none` |

- `TailscaleClient` runs the plan on a backoff: `recheckMinMs` (5 s) doubling up to `pollMs` (60 s).
- `wake()` runs it at once and starts the backoff over. The page, the popup, the VPN row and the VPN card call it when they appear.
- `recheck()` runs it at once whatever the state. It backs "Check again" and the IPC call `recheck`.
- When the programs are found, the reads, the stream and every feature client start as at the start.

### Logging

The client logs through the shell's `module.log` (module API 1.12), keyed by what it logs,
so the same line is written once (`TailscaleRules.logLine` says the line):

- "`<what>` failed: `<reason>`" on a failure, again when the reason changes
- "`<what>` answers again" on recovery

`<what>` is `status --json`, `debug prefs`, `the event stream` or `looking for tailscale`.
Addresses in the reason show as `[address]` (`Api.address.redact`).

### The time

The state is derived at `now`: the moment of the last read, moved on by the shell's minute
clock (`Api.minuteNow`, module API 1.12) for "last seen" and the key's expiry. When an exit
node goes offline, a one-shot timer ends its grace (`exitNodeOfflineGraceMs`, 60 s); the
module has no clock of its own.

## Actions

- Actions run one at a time (`busy`, `operation`). A second change while one runs is refused.
- A Taildrop send runs outside this lock, so Disconnect stays free. Each file is its own
  `file cp` run without a time limit; `TaildropTransferRules.schedule` decides which file
  starts (one per device, at most 4 across devices; "Send now" on a queued file starts it at
  once past both, never beside a file of its name to that device). Progress comes
  from the bus's OutgoingFiles, each entry given to one file by peer, name and the order of
  the runs (`TaildropTransferRules.assignBus`); a file that does not move is shown as
  stalled, never stopped by time — and only while the event stream is up, since without it
  there is no progress to read. Disconnect, logging in or out and an account switch stop
  every send.
- Saving received files runs outside the lock too. Each waiting file is its own run of
  `TaildropTransferRules.saveFileScript` (as you, without a time limit), scheduled in the
  saves' own pool (one at a time; "Fetch now" starts a waiting file at once). The script's steps:
  1. The folder must be a real directory (not a link) that you own and may write.
  2. The file is fetched from the local API (`GET files/<name>`) into a private staging
     folder inside it (`mktemp -d`, `.tailscale-receiving.XXXXXX`). Meanwhile the script
     prints `progress<TAB><bytes>` when the staging copy grows (looked at once a second).
  3. It is moved into place by rename (`mv -T`; `-n` unless the policy is "overwrite";
     "rename" tries `name (1).ext` up to `name (99).ext`; "skip" leaves a taken name
     waiting). A stop that comes during the rename waits for it.
  4. Only then is it removed from Tailscale's inbox (`DELETE files/<name>`), the one step
     with a limit (`curl --max-time`, `deleteLimitSeconds`, 30 s). A removal that fails, runs
     out of time or is stopped leaves the inbox copy; the file still counts as saved.
  5. One outcome line (`parseSaveLine`): saved, left, failed, or the folder's problem.

  A file's "×" stops the run. Before the rename, the script's trap removes the staging folder and
  the file stays in Tailscale's inbox. A stop after the rename still gets the outcome line
  (the runner's `outputAfterCancel`): the file counts as saved
  (`TaildropTransferRules.answerCounts`). Logout and an account switch stop the saves,
  Disconnect does not. While an account, login or logout operation runs no save starts
  (`TaildropTransferRules.saveOffer`) and the waiting list is forgotten; it is read again when
  the operation ends, and a listing started before is dropped. The save buttons come from
  `TaildropTransferRules.saveOffers` (notification, popup, panel alike); "Save in…"
  (`TaildropClient.saveIn`) asks the module API's chooser for a folder and queues the files
  with that folder (each queued file carries its own `folder`, which `saveFileArgv` checks as
  the setting's); `TaildropRules.saveInChoice` tells a choice, a close and a lock apart, and an
  answer after the account changed (`_accountEpoch`) or the client stopped is dropped.
- Taildrop off on this computer (the setting `mod.tailscale.taildrop`, `TaildropClient.enabled`)
  is the module's own: `TaildropRules.offState` says what each view does (the page's line,
  the panel's note, no sending, no arrival notification, no auto-save). Turning it off cancels
  the send files not started (`TaildropTransferRules.offStop`; running ones finish) and drops
  the files chosen; turning it on again announces once what came meanwhile and keeps those
  files from auto-save. Tailscale itself still accepts files: no pref or flag refuses them.
- Every command is an argv array built by `commandFor()` or a feature's rules. No shell line.
- `tailscale up` and `tailscale login` never get flags. Settings go through `tailscale set`.
- The exit node flag and the route flag are never sent together. Each keeps the other's half of the shared preference.
- A route edit is built from prefs read again just before it runs.
  If the account changed meanwhile, it is aborted.
- Serve changes are built from the serve config read just before they run.
- After Funnel goes on, `ServeClient` reads the config again and checks it with `ServeRules.publicCheck`. Meanwhile `serve.checking` holds back other serve changes and the exit node by network.
- A failed click on Connect, Disconnect, Log in or Start sets `failure` (`TailscaleRules.failureText`, `failureAfter`). Changes run by other clients (operation `serve`, `exit-node`) never set it.

## Programs

The manifest names the programs the module runs (`optionalPrograms`: `tailscale`, `timeout`,
`curl`, `systemctl`, `openssl`, `pkexec`). The shell looks each up on PATH and judges it;
the module takes them from its handle, `module.programs` (module API 1.9), and runs each by
that absolute path (`TailscaleRules.programsFound`).

- `tailscale` must be trusted: owned by root and writable by root alone, or in the Nix store.
  It is the one program handed to pkexec. Otherwise the module counts as "not trusted" and
  runs nothing.
- `timeout`, `curl`, `systemctl` and `openssl` run as you only and are not judged. `timeout`
  limits `tailscale cert` inside the certificate script: where the shell keeps a run's limit
  with its own timer, it stops only the script, not what the script started. Without
  `timeout` the script's overall limit still holds.
  Without `curl` there is no event stream; without `openssl` a certificate's end date is not
  shown.
- `pkexec` is named only for module test mode. Outside it the shell uses its own.
- "Check again", a view coming on screen and the backoff ask the shell to look again
  (`module.recheckPrograms()`); the shell also does after the machine wakes.

Links open through `Api.openUrl`. Taildrop's files and folder are chosen through the handle's
`module.chooseFiles` (module API 1.17: the shell's one chooser). While the client's own
chooser is open a new ask does not replace it; an answer after the client stopped is dropped.
"busy" or an error is said where the chooser was asked for (`TaildropRules.chooserNote`). Runs as administrator go through the handle's
`module.privileged.start`, with the command's `what` and its time limit
(`TailscaleRules.privilegedRun`); the result is read by `TailscaleRules.privilegedOutcome`.
See [privileges.md](privileges.md).

The system's facts come from `Api.system` (module API 1.13): the user's name and uid (who may
change Tailscale without a password), the host name (this device's name when none is set in
Tailscale), the home and download folders (where Taildrop's choosers start, its default folder), IP
forwarding (`readIpForwarding()`). The networks this computer is on are
`Api.listLocalNetworks()` (module API 1.16: "an accepted route covers the local network"); the
saved networks `Api.listNetworks()`, and `Api.networksReady` says they are read whole (the exit
node per network waits until then); the VPNs up `Api.listVpnsUp()`, with what each does with the
traffic (`fullTunnel`, `setsDns`, `routes`: "another VPN is also on" only beside one that
may take all traffic, or whose routes overlap the tailnet or the subnet routes Tailscale
carries). Each list is read through its function (module API 1.42), which hands the module a
copy of its own, never the list other modules read. The module's own VPN reports the same on its entry
(`TailscaleRules.traffic`). Sizes, "ago" and addresses use `Api.format` and `Api.address`.

Certificates are kept in `<module.dataDirectory>/certs` (module API 1.13).

### Module test mode

Under the shell's module test runner and in the lock bed the shell is in module test mode
(`Api.testMode`). There every program comes from `module/tests/stand-in` (the manifest's
`testPrograms`), runs as administrator go through the stand-in `pkexec`, `Api.openUrl` only
records the link, and `Api.system` gives made-up facts. IPC calls count as a click there
(the stand-in pkexec asks nobody). A suite's own client gets a `ScenarioHandle` as its handle:
the stand-ins as its programs (or a scenario's: one missing, an untrusted one, one found
later), and the runs as administrator recorded and handed to the module's real handle; the
client gives them its scenario's environment (module API 1.14, module test mode only).

Small helpers (`sh`, `find`, `stat`, `cat`, `mv`) are found through PATH.
