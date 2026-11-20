# IPC

The module registers the IPC target `tailscale` in `module/Main.qml`.
It exists while the module is enabled.

```bash
h2s-shell ipc call tailscale state
h2s-shell ipc call tailscale advertiseRoute 192.168.1.0/24
```

## Rules

- Read functions return JSON. They hold counts and states only. No names, addresses or URLs.
- The one exception for paths: `state`'s `tools` holds the absolute paths of the programs found.
- No call ever opens a password prompt or a browser.
- `connect` and `disconnect` act like the shell starting a VPN with a network. If they need you, the entry says so.
- Functions marked "operator" do nothing unless your user needs no password.
- If Tailscale still refuses a change, it fails like any other failure.

Calls run as a user's click only in the shell's module test mode, where the programs are
stand-ins and nothing reaches a real pkexec. This lets tests drive the stand-in pkexec. See
[architecture.md](architecture.md#module-test-mode).

## Connection

| Function | Effect |
|---|---|
| `state` | JSON, fields below |
| `connect` | connect; never prompts |
| `disconnect` | disconnect; never prompts |
| `refresh` | read Tailscale's state again |
| `recheck` | look for Tailscale or its service again at once, as the page's "Check again" |

### Fields of `state`

| Field | Content |
|---|---|
| `phase` | the module's phase, for example `running`, `stopped`, `logged-out`, `not-running`, `missing`, `unknown` |
| `state` | the entry's VPN state, for example `activated`, `activating`, empty for off |
| `attention` | kind of the attention the entry shows; empty for none |
| `attentionAction` | that attention's button label |
| `status` | the entry's status line; the exit node's name replaced by `<exit node>` |
| `busy`, `operation` | whether a change runs, and which |
| `failure` | the reason a failed click left on the status line; empty for none |
| `backendState` | the daemon's `BackendState` |
| `haveNodeKey` | from `status --json` |
| `wantRunning`, `loggedOut` | from `debug prefs` |
| `tools` | `{ tailscale, timeout, curl, systemctl }`: absolute paths; empty when not found |
| `testMode` | the shell is in module test mode |
| `cli` | `present`, `missing`, `untrusted` or `unknown` |
| `daemon` | `running`, `not-running` or `unknown` |
| `exitNode`, `exitNodeOnline` | an exit node is in use; it is online |
| `streamUp`, `streamStarts`, `events` | the event stream is up; how often it started; messages received |
| `canChange` | changes need no password |
| `ready` | the client has a first answer: state read, read timed out, Tailscale not found, or the service down |
| `stale` | the last read timed out |
| `curlMissing` | `curl` was not found |
| `elevation` | changes as administrator are possible |
| `loginPending` | a login link is waiting |
| `devices`, `exitNodes`, `warnings` | counts |
| `reads` | `status --json` reads so far |
| `opened` | links opened |
| `registered` | the VPN provider is registered with the shell |

## Accounts and this device

| Function | Effect |
|---|---|
| `profiles` | JSON: whether the list was read, account ids, the selected id, outdated, hostname set here, key state, interrupted login, `namePending`, `nameNote` |
| `readProfiles` | read the account list (operator) |
| `switchProfile <id>` | switch account (operator) |
| `setHostname <name>` | rename this device; empty for the system's name (operator) |

## Sharing and SSH

| Function | Effect |
|---|---|
| `sharing` | JSON: exit node offered and its approval, route count and states, connector, shared settings (`webClient`), SSH, IP forwarding |
| `advertiseRoute <network>` | offer a subnet route (operator) |
| `removeRoute <network>` | stop offering a route (operator) |
| `advertiseExitNode <true\|false>` | offer this computer as an exit node (operator) |
| `setSsh <true\|false>` | Tailscale's SSH server (operator) |
| `readForwarding` | read the two IP forwarding files again |

## Taildrop

| Function | Effect |
|---|---|
| `taildrop` | JSON: counts of targets, available targets and chosen files, `targetSet` (a device picked), the newest send's state (`sendState`: `checking`, `sending`, `done`, `failed`, `cancelled`; `failed` too when the last request was refused) and its files' states, `transfers` (each with `id`, `kind` `send` or `save`, `state` `checking`, `running`, `done`, `failed` or `cancelled`, its files' states, `stalled`: how many have had no progress for 2 minutes), waiting count (`-1` if unknown), `busWaiting` (the event stream says files wait), `incoming` (files still coming in), saves (`saved`: each file's outcome, `saved`, `left` or `failed`), `saveError`, operator, `canSave`, `folderSet`, conflict policy, auto-save, `notices` (arrival notifications made), `enabled` (Taildrop on this computer) |
| `sendFile <device id> <absolute path>` | send one file to a device by its stable id (operator); queued behind a send to the same device; refused while Taildrop is off ("Taildrop is off") |
| `cancelSend` | stop every running send |
| `cancelTransfer <transfer id>` | stop one transfer, a send or a save (its id from `taildrop`); a save's files not saved stay waiting |
| `skipFile <transfer id> <index>` | a file's "×", without asking (its index in that transfer's files): stop that file, the next goes on; a stopped save stays waiting |
| `nowFile <transfer id> <index>` | "Send now" or "Fetch now" on a queued file: it starts at once beside what runs, past the one-at-a-time and the limit of 4; nothing happens while a file of the same name goes to that device, or when the file is not queued |
| `saveReceived` | "Save": save waiting files into the folder from the settings (operator); files a running save does not hold yet join it. "Save in…" is not offered here: it needs the folder chooser |

A file's state is one of `queued`, `starting`, `running`, `sent`, `saved`, `left`, `failed`,
`skipped` or `cancelled`.

## Serve and Funnel

| Function | Effect |
|---|---|
| `serve` | JSON: entries with type, target kind, port and Funnel; link count; what is missing; `message` (the page shows a message) |
| `readServe` | read the serve config again |
| `sharePort <port> <local port>` | serve `http://127.0.0.1:<local port>` over HTTPS on `<port>` (operator) |
| `setFunnel <port> <true\|false>` | Funnel for the HTTPS share at `/` on `<port>` (operator) |

The check after Funnel runs for these calls too. Turning Funnel off again then never prompts.

## Tailnet lock and exit node by network

| Function | Effect |
|---|---|
| `tailnetLock` | JSON: read, enabled, signed, locked out, trusted key count |
| `readTailnetLock` | read the lock status again |
| `networkExit` | JSON: marked rows, networks, active networks, last decision, runs, `override` (a choice made for now lasts), `effect` (`override`, `network` or empty: `network` only while that network's choice is the exit node in use) |
| `setNetworkExit <network id> <choice>` | mark a network: `none`, `auto` or an exit node's stable id; empty removes the mark |

Marking a network needs no privileges. Applying it needs the operator.

`networkExit`'s `decision` is one of:

| Value | Meaning |
|---|---|
| empty | nothing decided yet |
| `applied` | the exit node was set |
| `already` | it was already as wanted |
| `manual` | an exit node changed outside the shell ended an open choice |
| `override` | a choice made for now in the chooser; nothing is applied until it ends |
| `none-marked` | no marked network is up |
| `unavailable`, `needs-operator`, `refused`, `conflict` | the choice is open, for that reason |
| `failed` | the change failed; the choice is open |

## Diagnostics and widget

| Function | Effect |
|---|---|
| `runDiagnostics` | run the diagnostics |
| `diagnostics` | JSON: running, ran, row counts, nearest relay code, errors, health warnings |
| `widget` | JSON: the bar widget's kind, tone, exit node mark, badge |
