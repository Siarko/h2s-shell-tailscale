# Settings and stored data

## Settings

Six settings, declared in `module/module.json`; the first two are global, the others per profile:

| Key | Type | Default | Meaning |
|---|---|---|---|
| `mod.tailscale.openLoginInBrowser` | bool | `true` | open Tailscale's login page in the browser; off: the link is only shown, to copy |
| `mod.tailscale.taildrop` | bool | `true` | Taildrop on this computer; off: nothing is sent, received files raise no notification and are not saved by themselves (Tailscale still accepts them) |
| `mod.tailscale.taildropNotifications` | enum | `"stay"` | how a Taildrop transfer's progress notification shows: `"stay"` on screen until done, `"brief"` briefly, then in the notification list |
| `mod.tailscale.taildropFolder` | string | `""` | the folder received files are saved to, an absolute path; empty: the download folder. A path that is not usable: the download folder, a note under "Save to" ("Save to: not an absolute path — saving to Downloads"), and automatic saving held until it is fixed |
| `mod.tailscale.taildropConflict` | enum | `"rename"` | a received file whose name is taken in the folder: `"rename"` keeps both, `"overwrite"` replaces it, `"skip"` leaves it waiting in Tailscale's inbox |
| `mod.tailscale.taildropAutoSave` | bool | `false` | save received files as they arrive; only for Tailscale's operator with `curl` (set for anyone else, nothing saves by itself and "Save in…" stays offered); it never replaces a file: with `"overwrite"` it keeps both |

The first is on the module's page, next to the login link; the second is the switch in the "Taildrop" heading; the others under Taildrop ("Save to" with Choose… and Default, "If the name is taken", "Save incoming files automatically", "Transfer notifications"). Changed there, a setting is written where the shell writes from outside a settings page: its global value if it is pinned, else the profile it comes from now.

## Bar widget

The widget type is `tailscale`. Its options live in the widget's preset.
They appear in the bar's section editor once the entry has a preset ("Customize").

| Key | Values | Default | Meaning |
|---|---|---|---|
| `text` | `none`, `state`, `exitNode` | `none` | text beside the icon |
| `badge` | bool | `true` | count of received Taildrop files on the icon |
| `devices` | 3, 5, 10, 20 | 5 | how many devices the popup lists |

The defaults are the manifest's `presetDefaults`.
The popup mode (click or hover) is the shell's, as for every popup widget.

## Stored data

The module keeps a few values in its store, `~/.config/h2s_shell/modules/tailscale.json`.
The shell's module host owns that file.

| Key | Content | Set by |
|---|---|---|
| `lastTailnet` | the last organisation tailnet's name, for the entry's name; never an e-mail address | `TailscaleClient.qml` |
| `exitByNetwork` | `{ <network id>: { choice, label, name } }` | `NetworkExitClient.qml` |
| `exitByNetwork.lastKey` | the set of marked networks last acted on; empty while a choice made for now lasts | `NetworkExitClient.qml` |
| `exitByNetwork.held` | the open choice: `{ key, choice, kind, seen }`; absent when none | `NetworkExitClient.qml` |

`choice` is `none`, `auto` or an exit node's stable id. A network id is NetworkManager's profile UUID.

In `exitByNetwork.held`:

- `key` is the set of marked networks up.
- `kind` is why the choice is open: `unavailable`, `needs-operator`, `refused`, `conflict` or `failed`.
- `seen` is the exit node in use when it opened, as `<id>|<address>`. Another one in use later means a pick by hand.
- A `failed` choice is tried once more after a restart of the shell.

Certificates are written to `${XDG_DATA_HOME:-~/.local/share}/h2s-shell/module-data/tailscale/certs`,
the module's data folder the shell makes.

The account list holds e-mail addresses. It is kept in memory only.

## Facts

Facts the shell's profile conditions can use:

| Fact | Type | True when |
|---|---|---|
| `tailscale.connected` | bool | Tailscale is connected |
| `tailscale.exitNodeInUse` | bool | connected and an exit node is in use |

Facts never say which exit node.
