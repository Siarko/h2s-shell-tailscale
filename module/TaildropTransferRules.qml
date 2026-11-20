pragma Singleton

import QtQuick
import Quickshell

// Taildrop's transfers as pure rules: a transfer is one batch (a send of chosen files to one
// device, or a save of waiting files), each of its files one process. Here: the files'
// states, when a file counts as stalled, which queued files start (per-device pools, extra
// slots, a limit across pools), what a file and a transfer offer and say, a transfer's
// totals, what the bar popup shows of them (a device's line, the received part, whether it
// splits into two panels, its files panel), a transfer's progress notification, the per-file
// save script, its argv and its output lines. No I/O: TaildropClient.qml runs what these
// decide; suite tests/TaildropTransferTest.qml.
//
// Nothing here stops a file because of time: a file that does not move is shown as stalled
// and the user decides (Skip, or start the next file beside it).
//
// A transfer: { id, kind: "send" | "save", targetId, targetName (sends), files, popupCleared }.
// A file: { name, path (sends), size (-1 unknown), bytes, state, progressAt (the last time
// bytes grew, or its start), token (its run), extraSlot, reason (failed), savedAs (saved);
// sends also busId (the bus entry it took), runStartedAt, endedAt }.
Singleton {
    id: root

    // queued → starting → running → one of the ended states. Stalled is derived (stalledFor),
    // not a state: a file that moves again stops being stalled by itself.
    //   left       a save whose name was taken under "Leave waiting": it stays in the inbox
    //   skipped    the user's Skip: its process stopped, or a queued file never started
    //   cancelled  Cancel on the transfer, Disconnect (sends), logout or an account switch,
    //              the module going away
    readonly property var fileStates: ["queued", "starting", "running", "sent", "saved", "left", "failed", "skipped", "cancelled"]
    readonly property var endedStates: ["sent", "saved", "left", "failed", "skipped", "cancelled"]
    // No bytes for this long while running: stalled (the client keeps its own copy, which the
    // live suites shorten)
    readonly property int stallMs: 120000
    // Files running at once across all send pools; the saves' pool has its own limit of the
    // same size
    readonly property int maxParallel: 4
    // Ended transfers kept in the list
    readonly property int maxEndedKept: 20
    // The sentence for a run whose program could not be started, sends and saves alike
    readonly property string notStarted: "The program could not be started."
    // How long the save script waits for Tailscale to remove a saved file from its inbox (the
    // DELETE only, never the transfer); past it the file is reported saved, its copy kept
    readonly property int deleteLimitSeconds: 30
    // The client's operations that change whose inbox Tailscale serves: no save starts while
    // one runs, and the waiting list is read again after it
    readonly property var accountOperations: ["account", "login", "logout", "addAccount"]

    // Whether Save is offered, and why not → { available, reason }: not while the account
    // changes (`operation`, the client's), nor with nothing waiting. Save's button, IPC and
    // auto-save all ask this
    function saveOffer(waitingCount, operation) {
        if (accountOperations.includes(operation))
            return { available: false, reason: "Account is changing" };
        return { available: _number(waitingCount, 0) > 0, reason: "" };
    }

    // ---- Small helpers ----

    function _isObject(value) {
        return value !== null && typeof value === "object" && !Array.isArray(value);
    }

    function _number(value, fallback) {
        return typeof value === "number" && isFinite(value) ? value : fallback;
    }

    function _files(transfer) {
        return _isObject(transfer) && Array.isArray(transfer.files) ? transfer.files : [];
    }

    function _list(transfers) {
        return Array.isArray(transfers) ? transfers.filter(transfer => _isObject(transfer)) : [];
    }

    function _filesWord(count) {
        return count === 1 ? "1 file" : count + " files";
    }

    // ---- States ----

    function isEnded(state) {
        return endedStates.includes(state);
    }

    // A process runs for the file (or is being started)
    function isActive(state) {
        return state === "starting" || state === "running";
    }

    // A row's key in a view's ScriptModel: "<transfer id>/<file index>"
    function fileKey(transferId, index) {
        return String(transferId) + "/" + index;
    }

    // "<transfer id>/<file index>" → { transferId, index }, null when it is not a key
    function parseKey(key) {
        const text = String(key ?? "");
        const slash = text.lastIndexOf("/");
        const index = slash > 0 ? Number(text.slice(slash + 1)) : NaN;
        if (!Number.isInteger(index) || index < 0 || text.slice(slash + 1) !== String(index))
            return null;
        return { transferId: text.slice(0, slash), index: index };
    }

    // Whether an answer from a file's run still counts: the run's token is the file's current
    // one and the file has not ended (a Skip or Cancel already decided it). Late answers lose.
    // One exception: `answer` "saved" after a Skip or Cancel of the same run — the file was
    // already in the folder when the stop came (the script reports a rename it made even when
    // stopped), and calling it skipped would hide it and let the next save copy it again.
    function answerCounts(file, token, answer) {
        if (!_isObject(file) || token === undefined || token === null || file.token !== token)
            return false;
        return !isEnded(file.state) || (answer === "saved" && (file.state === "skipped" || file.state === "cancelled"));
    }

    // A new byte count for a running file → { bytes, progressAt }: progressAt moves only when
    // the count grew, so a file whose count stays put (or a read that goes back) stalls
    function progressed(file, bytes, now) {
        const previous = Math.max(0, _number(file?.bytes, 0));
        const progressAt = _number(file?.progressAt, now);
        const count = _number(bytes, -1);
        if (count < 0)
            return { bytes: previous, progressAt: progressAt };
        return { bytes: count, progressAt: count > previous ? now : progressAt };
    }

    // Whether a transfer's progress can be read now. A send's comes from the event stream
    // (`known`: the client's progressKnown); a save's from its own script's progress lines,
    // so it is there while the run is
    function progressReadable(transfer, known) {
        return transfer?.kind === "save" || known !== false;
    }

    // ---- Stalled ----

    // Whole minutes without progress for a running file, 0 while it is not stalled (moving,
    // queued, ended, or its start unknown). From `stall` (stallMs unless given) on, at least 1:
    // a shortened stall time still reads as stalled. `known` false: its progress cannot be
    // read now (a send while the event stream is down, or without curl) — an unknown read is
    // never "no progress", so 0.
    function stalledFor(file, now, stall, known) {
        if (!_isObject(file) || !isActive(file.state) || known === false)
            return 0;
        const since = _number(file.progressAt, 0);
        if (since <= 0)
            return 0;
        const idle = _number(now, 0) - since;
        if (idle < _number(stall, stallMs))
            return 0;
        return Math.max(1, Math.floor(idle / 60000));
    }

    // ---- Scheduling ----

    // The pool a transfer's files run in: one per target device for sends, one for saves
    function pool(transfer) {
        return transfer?.kind === "save" ? "save" : "send:" + String(transfer?.targetId ?? "");
    }

    // Which queued files start now → their keys, in the order they start. `transfers` in the
    // client's order, newest first; the oldest transfer's files go first.
    //   - a pool's slots: 1 + its running files with extraSlot ("Send now" / "Fetch now")
    //   - queued files start in order while fewer than the pool's slots run
    //   - across all send pools at most `limit` (maxParallel unless given) run; the saves'
    //     pool has a limit of its own
    //   - never two files of the same name to one device at once: Tailscale's bus tells sends
    //     apart by peer and name only. A file held back by that waits for the name to free;
    //     the files behind it are not held back with it.
    function schedule(transfers, limit) {
        const most = Math.max(1, Math.floor(_number(limit, maxParallel)));
        const list = _list(transfers).slice().reverse();
        const running = {};
        const slots = {};
        const names = {};
        const across = { send: 0, save: 0 };
        const side = name => name === "save" ? "save" : "send";
        const note = (name, file) => {
            running[name] = (running[name] ?? 0) + 1;
            across[side(name)]++;
            if (file.extraSlot === true)
                slots[name] = (slots[name] ?? 1) + 1;
            (names[name] = names[name] ?? []).push(String(file.name ?? ""));
        };
        for (const transfer of list)
            for (const file of _files(transfer))
                if (_isObject(file) && isActive(file.state))
                    note(pool(transfer), file);
        const starts = [];
        for (const transfer of list) {
            const name = pool(transfer);
            const files = _files(transfer);
            for (let i = 0; i < files.length; i++) {
                const file = files[i];
                if (!_isObject(file) || file.state !== "queued")
                    continue;
                if ((running[name] ?? 0) >= (slots[name] ?? 1) || across[side(name)] >= most)
                    break;
                if (side(name) === "send" && (names[name] ?? []).includes(String(file.name ?? "")))
                    continue;
                starts.push(fileKey(transfer.id, i));
                note(name, { name: file.name, extraSlot: false });
            }
        }
        return starts;
    }

    // ---- What a file offers ----

    // The word on a stalled file's second button: "Send now" on a send, "Fetch now" on a save
    function nowLabel(kind) {
        return kind === "save" ? "Fetch now" : "Send now";
    }

    // A file's buttons, each label with its action → [{ action: "skip" | "now", label }]:
    //   Skip        a queued, starting or running file
    //   Send now /  a stalled file without an extra slot yet, when that slot would start a
    //   Fetch now   file of its pool that waits behind it (schedule decides)
    // `options` { now, stallMs, maxParallel, progressKnown (false: a send has no stall, so no
    // "now"; progressReadable) }
    function fileOffers(transfers, key, options) {
        const place = parseKey(key);
        const list = _list(transfers);
        const transfer = place ? list.find(item => String(item.id) === place.transferId) : null;
        const file = transfer ? _files(transfer)[place.index] : null;
        if (!_isObject(file))
            return [];
        const offers = [];
        if (file.state === "queued" || isActive(file.state))
            offers.push({ action: "skip", label: "Skip" });
        // Offered when the extra slot would start something now that nothing starts without it
        // — the scheduler itself decides, so a file it would hold back (the same name already
        // going to that device, the limit across pools) never makes the button appear
        if (file.extraSlot !== true && stalledFor(file, options?.now, options?.stallMs, progressReadable(transfer, options?.progressKnown)) > 0) {
            const limit = options?.maxParallel;
            const before = schedule(list, limit);
            const withSlot = list.map(item => item !== transfer ? item
                : Object.assign({}, item, { files: _files(item).map((other, index) => index === place.index ? Object.assign({}, other, { extraSlot: true }) : other) }));
            if (schedule(withSlot, limit).some(started => !before.includes(started)))
                offers.push({ action: "now", label: nowLabel(transfer.kind) });
        }
        return offers;
    }

    // ---- What a file says ----

    // A file's row → { name (plain, for the screen), text, bar }. `bar`: null (none), or
    // { kind, value } for the public ProgressBar: "normal" while running (-1 while its size is
    // unknown), "success" full when sent or saved, "danger" full when failed; none when
    // queued, skipped, cancelled or left.
    // `known` false: a send's progress cannot be read now (progressReadable) — "Sending…" and
    // a bar of unknown length, never a percent from before or the stall line
    function fileRow(transfer, file, now, stall, known) {
        if (!_isObject(file))
            return { name: "", text: "", bar: null };
        const name = TaildropRules.displayName(file.name);
        const size = _number(file.size, -1);
        const bytes = Math.max(0, _number(file.bytes, 0));
        const state = String(file.state ?? "");
        if (isActive(state) && !progressReadable(transfer, known))
            return { name: name, text: transfer?.kind === "save" ? "Saving…" : "Sending…", bar: { kind: "normal", value: -1 } };
        if (isActive(state)) {
            const minutes = stalledFor(file, now, stall);
            const percent = TaildropRules.percent(bytes, size);
            const text = minutes > 0 ? "No progress for " + minutes + " min"
                : percent >= 0 ? percent + " %" : transfer?.kind === "save" ? "Saving…" : "Sending…";
            return { name: name, text: text, bar: { kind: "normal", value: size > 0 ? Math.min(1, bytes / size) : -1 } };
        }
        if (state === "sent")
            return { name: name, text: "Sent", bar: { kind: "success", value: 1 } };
        if (state === "saved") {
            const savedAs = TaildropRules.displayName(file.savedAs ?? "");
            return { name: name, text: savedAs !== "" && savedAs !== name ? "Saved as " + savedAs : "Saved", bar: { kind: "success", value: 1 } };
        }
        if (state === "failed")
            return { name: name, text: TaildropRules.displayName(file.reason ?? "") || "Failed", bar: { kind: "danger", value: 1 } };
        const words = { queued: "Queued", skipped: "Skipped", cancelled: "Cancelled", left: "Left waiting · name taken" };
        return { name: name, text: words[state] ?? "", bar: null };
    }

    // A file still coming from a peer into Tailscale's inbox (the bus's incoming entry
    // { name, size, received }) → a row as fileRow's, without buttons: "Receiving · 40 %", or
    // "Receiving…" while its size is unknown
    function incomingRow(item) {
        if (!_isObject(item))
            return { name: "", text: "", bar: null };
        const size = _number(item.size, -1);
        const received = Math.max(0, _number(item.received, 0));
        const percent = TaildropRules.percent(received, size);
        return { name: TaildropRules.displayName(item.name), text: percent >= 0 ? "Receiving · " + percent + " %" : "Receiving…",
                 bar: { kind: "normal", value: size > 0 ? Math.min(1, received / size) : -1 } };
    }

    // ---- A transfer ----

    // A transfer's counts and bytes → { count, queued, running, ended, sent, saved, left,
    // failed, skipped, cancelled, position (the file being worked on, 1-based, as in "Saving
    // 2 of 5"), bytes, size, fraction }. Bytes count the files that can still arrive or have:
    // queued, running, sent, saved (a done file counts whole); fraction is -1 while one of
    // them has no known size.
    function totals(transfer) {
        const result = { count: 0, queued: 0, running: 0, ended: 0, sent: 0, saved: 0, left: 0, failed: 0, skipped: 0, cancelled: 0,
                         position: 0, bytes: 0, size: 0, fraction: -1 };
        let unknown = false;
        let counted = 0;
        for (const file of _files(transfer)) {
            if (!_isObject(file))
                continue;
            result.count++;
            const state = String(file.state ?? "");
            if (state === "queued")
                result.queued++;
            else if (isActive(state))
                result.running++;
            else if (Object.prototype.hasOwnProperty.call(result, state) && isEnded(state))
                result[state]++;
            if (isEnded(state))
                result.ended++;
            if (!(state === "queued" || isActive(state) || state === "sent" || state === "saved"))
                continue;
            counted++;
            const size = _number(file.size, -1);
            if (size < 0) {
                unknown = true;
                continue;
            }
            result.size += size;
            result.bytes += state === "sent" || state === "saved" ? size : Math.min(size, Math.max(0, _number(file.bytes, 0)));
        }
        result.position = result.count === 0 ? 0 : Math.min(result.count, result.ended + 1);
        if (!unknown && counted > 0)
            result.fraction = result.size > 0 ? Math.max(0, Math.min(1, result.bytes / result.size))
                : (result.sent + result.saved === counted ? 1 : 0);
        return result;
    }

    // running (a file queued or running) | cancelled | failed (a file failed) | done
    function transferState(transfer) {
        const count = totals(transfer);
        if (count.queued + count.running > 0)
            return "running";
        if (count.cancelled > 0)
            return "cancelled";
        return count.failed > 0 ? "failed" : "done";
    }

    // A transfer's title line: "To laptop · 3 files", "Saving 2 files"
    function transferTitle(transfer) {
        const count = _files(transfer).length;
        if (transfer?.kind === "save")
            return "Saving " + _filesWord(count);
        return "To " + TaildropRules.displayName(transfer?.targetName ?? "") + " · " + _filesWord(count);
    }

    // A transfer's state line beside its title: "Checking…" while a send's files are checked;
    // after Cancel or a stop, the stop's words ("Cancelled", "Stopped: disconnected"); a send
    // whose files all failed the check, why ("Nothing to send"); else "" (its files say the rest)
    function transferText(transfer) {
        if (!_isObject(transfer))
            return "";
        if (transfer.checking === true)
            return "Checking…";
        const state = transferState(transfer);
        const message = TaildropRules.displayName(transfer.message ?? "");
        if (state === "cancelled")
            return message || "Cancelled";
        return state === "failed" ? message : "";
    }

    // A transfer's buttons → [{ action: "cancel" | "clear", label }]: Cancel while running,
    // Clear once it ended
    function transferOffers(transfer) {
        if (!_isObject(transfer))
            return [];
        return transferState(transfer) === "running" ? [{ action: "cancel", label: "Cancel" }] : [{ action: "clear", label: "Clear" }];
    }

    // The list as kept: every running transfer, and the newest maxEndedKept that ended
    // (`transfers` newest first)
    function kept(transfers) {
        let ended = 0;
        return _list(transfers).filter(transfer => transferState(transfer) === "running" || ++ended <= maxEndedKept);
    }

    // ---- Sending ----

    // How far a send's start time on the bus may lie before the file's own start: the
    // daemon's clock is this machine's, and Started may be cut to whole seconds
    readonly property int busSlackMs: 1000

    // Which bus entry belongs to which send file → { <file key>: entry id }, for files that
    // hold none yet (`busId` ""). The bus tells sends apart only by peer and name, and a
    // file's start time on the bus may be cut to whole seconds, so entries are given out in
    // order: each entry not held yet (oldest Started first) goes to the oldest file of that
    // peer and name, without one, whose run started at most busSlackMs after it — a running
    // file only for an entry not finished (a finished entry it never saw run is an earlier
    // run's; its own exit says how it ended), an ended file (`endedAt`) only for an entry
    // that started before it ended. So a short run that ended before its entry was seen
    // still takes its own entry, and the next run of that name never takes it.
    function assignBus(outgoing, transfers) {
        const files = [];
        const held = [];
        for (const transfer of _list(transfers)) {
            if (transfer.kind !== "send")
                continue;
            _files(transfer).forEach((file, index) => {
                if (!_isObject(file))
                    return;
                if (String(file.busId ?? "") !== "")
                    held.push(String(file.busId));
                else if (_number(file.runStartedAt, 0) > 0 && (isActive(file.state) || _number(file.endedAt, 0) > 0))
                    files.push({ key: fileKey(transfer.id, index), peerId: String(transfer.targetId ?? ""), file: file });
            });
        }
        files.sort((left, right) => _number(left.file.runStartedAt, 0) - _number(right.file.runStartedAt, 0));
        const entries = (Array.isArray(outgoing) ? outgoing : []).filter(entry => _isObject(entry) && !held.includes(entry.id))
            .map((entry, order) => ({ entry: entry, order: order }))
            .sort((left, right) => (_number(left.entry.started, 0) - _number(right.entry.started, 0)) || (left.order - right.order));
        const result = {};
        for (const item of entries) {
            const entry = item.entry;
            const started = _number(entry.started, 0);
            const owner = files.find(candidate => !Object.prototype.hasOwnProperty.call(result, candidate.key)
                && candidate.peerId === entry.peerId && candidate.file.name === entry.name
                && _number(candidate.file.runStartedAt, 0) - busSlackMs <= started
                && (isActive(candidate.file.state) ? entry.finished !== true : started <= _number(candidate.file.endedAt, 0)));
            if (owner)
                result[owner.key] = entry.id;
        }
        return result;
    }

    // The page's choice of devices: the ids picked (`pickedIds`) that are still among
    // `targets` (TaildropRules.targets) and available, in the targets' order — a device gone
    // from the tailnet or unavailable drops out of it
    function pickedTargets(targets, pickedIds) {
        const ids = (Array.isArray(pickedIds) ? pickedIds : []).map(id => String(id ?? ""));
        return _list(targets).filter(target => target.available === true && ids.includes(String(target.id ?? "")));
    }

    // The choice the client keeps (`targetIds`), each time the targets, the choice or the
    // client's operation change → ids: only the picked devices still there and available —
    // one offline or gone drops out and does not come back by itself — and none while the
    // account changes (another account's devices)
    function keptTargets(targets, pickedIds, operation) {
        if (accountOperations.includes(operation))
            return [];
        return pickedTargets(targets, pickedIds).map(target => String(target.id));
    }

    // A pill's click → the new choice: the device added or taken out (an unavailable or
    // unknown one never added); what dropped out of the choice stays out
    function toggleTarget(targets, pickedIds, id) {
        const key = String(id ?? "");
        const picked = pickedTargets(targets, pickedIds).map(target => String(target.id));
        if (picked.includes(key))
            return picked.filter(item => item !== key);
        return pickedTargets(targets, picked.concat([key])).map(target => String(target.id));
    }

    // The page's Send, its label with its action → { label, available, targetIds }: "Send to
    // laptop" for one device, "Send to 3 devices" for several, "Send" for none; on with a
    // device and files chosen; `targetIds` the devices a click sends to (pickedTargets). The
    // chosen files move into the transfers at the click, so a second click has nothing to
    // send again
    function sendButton(targets, pickedIds, chosenCount) {
        const picked = pickedTargets(targets, pickedIds);
        const label = picked.length === 0 ? "Send"
            : picked.length === 1 ? "Send to " + TaildropRules.displayName(picked[0].name ?? "")
            : "Send to " + picked.length + " devices";
        return { label: label, available: picked.length > 0 && _number(chosenCount, 0) > 0, targetIds: picked.map(target => String(target.id)) };
    }

    // The bus's entries kept by the client: `fresh` (one Notify's OutgoingFiles) over `known`,
    // by id — a message may carry only some of the files being sent — newest last, at most 512
    function mergeOutgoing(known, fresh) {
        const list = (Array.isArray(known) ? known : []).filter(entry => _isObject(entry));
        const incoming = (Array.isArray(fresh) ? fresh : []).filter(entry => _isObject(entry));
        const ids = incoming.map(entry => entry.id);
        return list.filter(entry => !ids.includes(entry.id)).concat(incoming).slice(-512);
    }

    // Why a send file's run failed, in one short sentence: the program not started (or not
    // run at all) → notStarted; else what the CLI said (TaildropRules.sendError)
    function sendReason(result) {
        if (!_isObject(result) || result.failedToStart === true || String(result.error ?? "") !== "")
            return notStarted;
        return TaildropRules.sendError(result.code, result.stderr).message;
    }

    // Whether a view still shows a transfer: running, or ended and not cleared in it ("page"
    // or "popup"). Both views show every transfer, wherever it was started (the full list in
    // the popup too); each clears for itself
    function shownIn(transfer, view) {
        if (!_isObject(transfer))
            return false;
        if (transfer.checking === true || transferState(transfer) === "running")
            return true;
        return view === "popup" ? transfer.popupCleared !== true : transfer.pageCleared !== true;
    }

    // An ended transfer no view shows any more: dropped from the list
    function cleared(transfer) {
        return !shownIn(transfer, "page") && !shownIn(transfer, "popup");
    }

    // ---- The bar popup ----

    function _runningTransfer(transfer) {
        return transfer.checking === true || transferState(transfer) === "running";
    }

    // The first stalled file among `group`'s transfers (oldest transfer first) → { key, name,
    // text ("No progress for 3 min"), offers (fileOffers: Skip, "Send now" / "Fetch now") },
    // null none. `options` as fileOffers' ({ now, stallMs, maxParallel, progressKnown })
    function _firstStall(group, transfers, options) {
        const ready = _list(transfers).filter(transfer => transfer.checking !== true);
        for (const transfer of group.slice().reverse()) {
            if (transfer.checking === true)
                continue;
            const known = progressReadable(transfer, options?.progressKnown);
            const files = _files(transfer);
            for (let i = 0; i < files.length; i++) {
                if (stalledFor(files[i], options?.now, options?.stallMs, known) <= 0)
                    continue;
                const key = fileKey(transfer.id, i);
                const row = fileRow(transfer, files[i], options?.now, options?.stallMs, known);
                return { key: key, name: row.name, text: row.text, offers: fileOffers(ready, key, options) };
            }
        }
        return null;
    }

    // The ids of the devices with a send the popup shows (TaildropRules.popupKept keeps them
    // in its list past its cap), each once
    function popupTargets(transfers) {
        const ids = [];
        for (const transfer of _list(transfers))
            if (transfer.kind === "send" && shownIn(transfer, "popup") && !ids.includes(String(transfer.targetId ?? "")))
                ids.push(String(transfer.targetId ?? ""));
        return ids.filter(id => id !== "");
    }

    // The sends to one device the popup shows (from the popup or the page) read as one (TaildropRules.popupRow makes its line of
    // it): those running — a second send to the device queued behind the first counts with
    // it — or, when none runs, those ended and not cleared there. → null none, or { targetId,
    // state: checking | sending | done | failed | cancelled, message, known (false: a send's
    // progress cannot be read now), files [{ path, name, ok, size, sent, outcome: sending |
    // sent | failed | refused | not sent, problem }], cancelIds (what its Cancel stops: every
    // running one), clearIds (what its "×" clears: every ended one shown), stall (_firstStall,
    // while sending) }. Files the check refused (`problem`) do not count against "done".
    function popupDevice(transfers, deviceId, options) {
        const id = String(deviceId ?? "");
        if (id === "")
            return null;
        const shown = _list(transfers).filter(transfer => transfer.kind === "send" && String(transfer.targetId ?? "") === id && shownIn(transfer, "popup"));
        if (shown.length === 0)
            return null;
        const running = shown.filter(transfer => _runningTransfer(transfer));
        const group = running.length > 0 ? running : shown;
        const files = [];
        for (const transfer of group.slice().reverse())
            for (const file of _files(transfer).filter(item => _isObject(item))) {
                const problem = String(file.problem ?? "");
                const state = String(file.state ?? "");
                const outcome = problem !== "" ? "refused" : state === "sent" ? "sent" : state === "failed" ? "failed"
                    : state === "queued" || isActive(state) ? "sending" : "not sent";
                files.push({ path: String(file.path ?? ""), name: TaildropRules.displayName(file.name), ok: problem === "",
                             size: Math.max(0, _number(file.size, 0)), sent: Math.max(0, _number(file.bytes, 0)), outcome: outcome, problem: problem });
            }
        // How one ended send went: cancelled, done (every file that passed the check sent), failed
        const ended = transfer => {
            if (transferState(transfer) === "cancelled")
                return "cancelled";
            const good = _files(transfer).filter(file => _isObject(file) && String(file.problem ?? "") === "");
            return good.length > 0 && good.every(file => file.state === "sent") ? "done" : "failed";
        };
        let state;
        if (running.length > 0)
            state = running.every(transfer => transfer.checking === true) ? "checking" : "sending";
        else
            state = group.some(transfer => ended(transfer) === "failed") ? "failed" : group.some(transfer => ended(transfer) === "cancelled") ? "cancelled" : "done";
        let message = "";
        if (state === "cancelled") {
            message = String(group.find(transfer => ended(transfer) === "cancelled")?.message ?? "") || "Cancelled";
        } else if (state === "failed") {
            const failed = group.find(transfer => ended(transfer) === "failed");
            const failedFile = _files(failed).find(file => _isObject(file) && file.state === "failed" && String(file.problem ?? "") === "");
            message = String(failed?.message ?? "") || String(failedFile?.reason ?? "") || "Not sent";
        }
        return { targetId: id, state: state, message: message, known: options?.progressKnown !== false, files: files,
                 cancelIds: running.map(transfer => String(transfer.id)),
                 clearIds: shown.filter(transfer => !_runningTransfer(transfer)).map(transfer => String(transfer.id)),
                 stall: state === "sending" ? _firstStall(running, transfers, options) : null };
    }

    // The popup's received part: its saves read as one line — those running, or, when none
    // runs, those ended and not cleared there. → null none, or { kind: "saving" | "result",
    // text ("Saving 2 of 5"; "Saved photo.jpg", "Saved 3 files", "Saved 2 of 3", why not),
    // tone (normal | success | warning | muted), bar (null, or { kind, value } for the
    // ProgressBar: the bytes so far while saving, -1 unknown; full in success when every file
    // was saved, in danger when one failed), canCancel, cancelIds, canClear, clearIds, stall
    // (_firstStall, while saving and the popup is one panel: not `options.split`) }
    function popupSave(transfers, options) {
        const shown = _list(transfers).filter(transfer => transfer.kind === "save" && shownIn(transfer, "popup"));
        if (shown.length === 0)
            return null;
        const running = shown.filter(transfer => _runningTransfer(transfer));
        const group = running.length > 0 ? running : shown;
        const sum = { count: 0, ended: 0, saved: 0, failed: 0, cancelled: 0, skipped: 0, left: 0, bytes: 0, size: 0 };
        let unknown = false;
        for (const transfer of group) {
            const count = totals(transfer);
            for (const name of Object.keys(sum))
                sum[name] += count[name];
            unknown = unknown || count.fraction < 0;
        }
        const files = [];
        for (const transfer of group.slice().reverse())
            files.push(..._files(transfer).filter(file => _isObject(file)));
        const clearIds = shown.filter(transfer => !_runningTransfer(transfer)).map(transfer => String(transfer.id));
        if (running.length > 0) {
            const fraction = unknown ? -1 : sum.size > 0 ? Math.max(0, Math.min(1, sum.bytes / sum.size)) : 0;
            return { kind: "saving", text: sum.count === 1 ? "Saving 1 file" : "Saving " + Math.min(sum.count, sum.ended + 1) + " of " + sum.count,
                     tone: "normal", bar: { kind: "normal", value: fraction }, canCancel: true, cancelIds: running.map(transfer => String(transfer.id)),
                     canClear: false, clearIds: [], stall: options?.split === true ? null : _firstStall(running, transfers, options) };
        }
        let text;
        let tone;
        if (sum.count > 0 && sum.saved === sum.count) {
            const only = files[0];
            text = sum.count === 1 ? "Saved " + (TaildropRules.displayName(only.savedAs ?? "") || TaildropRules.displayName(only.name)) : "Saved " + sum.count + " files";
            tone = "success";
        } else if (sum.saved > 0) {
            text = "Saved " + sum.saved + " of " + sum.count;
            tone = sum.failed > 0 ? "warning" : "muted";
        } else if (sum.failed > 0) {
            const failed = files.find(file => file.state === "failed");
            text = TaildropRules.displayName(failed?.reason ?? "") || TaildropRules.displayName(group[0].message ?? "") || "Not saved";
            tone = "warning";
        } else if (sum.cancelled + sum.skipped > 0) {
            text = TaildropRules.displayName(group.find(transfer => String(transfer.message ?? "") !== "")?.message ?? "") || "Cancelled";
            tone = "muted";
        } else {
            text = sum.left > 0 ? "Left waiting · name taken" : "Not saved";
            tone = "muted";
        }
        return { kind: "result", text: text, tone: tone,
                 bar: sum.failed > 0 ? { kind: "danger", value: 1 } : tone === "success" ? { kind: "success", value: 1 } : null,
                 canCancel: false, cancelIds: [], canClear: true, clearIds: clearIds, stall: null };
    }

    // Whether the bar popup shows its files in a second panel: more than 2 files in all in the
    // transfers it shows (shownIn "popup": running, or ended and not cleared there) — sends
    // to every device and saves together; files the check refused (`problem`) not counted.
    // `listedIds` given (the devices the popup lists): also when a send it shows goes to a
    // device not among them (gone from the tailnet, logged out) — only the files panel has a
    // place for it, with its Cancel or Clear
    function popupSplit(transfers, listedIds) {
        let count = 0;
        const listed = Array.isArray(listedIds) ? listedIds.map(id => String(id ?? "")) : null;
        for (const transfer of _list(transfers)) {
            if (!shownIn(transfer, "popup"))
                continue;
            if (listed !== null && transfer.kind === "send" && !listed.includes(String(transfer.targetId ?? "")))
                return true;
            count += _files(transfer).filter(file => _isObject(file) && String(file.problem ?? "") === "").length;
        }
        return count > 2;
    }

    // The popup's files panel, keyed for its Repeater → { keys, byKey }: a header per device
    // the popup sends to ("send:<device id>") and one "Received files" ("save") for the saves,
    // each followed by its transfers' file keys (fileKey; newest transfer first, as the page).
    // byKey[header] = { kind: "header", title (plain), offers [{ action: "cancel" | "clear",
    // label, ids }] — Cancel stops every running transfer under it, Clear clears every ended
    // one from the popup }; byKey[file] = { kind: "file", transferId, index }
    function popupPanel(transfers) {
        const groups = [];
        const byGroup = {};
        for (const transfer of _list(transfers)) {
            if (!shownIn(transfer, "popup"))
                continue;
            const key = transfer.kind === "save" ? "save" : "send:" + String(transfer.targetId ?? "");
            if (!byGroup[key]) {
                byGroup[key] = { key: key, title: transfer.kind === "save" ? "Received files" : TaildropRules.displayName(transfer.targetName ?? ""), transfers: [] };
                groups.push(byGroup[key]);
            }
            byGroup[key].transfers.push(transfer);
        }
        // The received files last, under the devices
        const keys = [];
        const byKey = {};
        for (const group of groups.filter(item => item.key !== "save").concat(groups.filter(item => item.key === "save"))) {
            const running = group.transfers.filter(transfer => _runningTransfer(transfer)).map(transfer => String(transfer.id));
            const ended = group.transfers.filter(transfer => !_runningTransfer(transfer)).map(transfer => String(transfer.id));
            keys.push(group.key);
            byKey[group.key] = { kind: "header", title: group.title,
                                 offers: running.length > 0 ? [{ action: "cancel", label: "Cancel", ids: running }] : [{ action: "clear", label: "Clear", ids: ended }] };
            for (const transfer of group.transfers)
                _files(transfer).forEach((file, index) => {
                    if (!_isObject(file))
                        return;
                    const key = fileKey(transfer.id, index);
                    keys.push(key);
                    byKey[key] = { kind: "file", transferId: String(transfer.id), index: index };
                });
        }
        return { keys: keys, byKey: byKey };
    }

    // ---- Progress notifications ----

    // A transfer still running this long after it started gets a progress notification (the
    // client keeps its own copy, which the live suites may shorten)
    readonly property int notifyAfterMs: 3000
    // The setting mod.tailscale.taildropNotifications: how the notification shows (the
    // manifest's options, in its order; the first is the default)
    readonly property var notificationModes: [
        { value: "stay", label: "On screen until done" },
        { value: "brief", label: "Briefly, then in the notification list" }
    ]
    readonly property string defaultNotificationMode: "stay"

    // A setting's value as a mode: one of notificationModes, else the default
    function notificationMode(value) {
        return notificationModes.some(mode => mode.value === value) ? value : defaultNotificationMode;
    }

    // The notification's toast for a mode: "stay" keeps it on screen while the transfer runs
    function notificationToast(mode) {
        return notificationMode(mode) === "brief" ? "brief" : "whileRunning";
    }

    // A transfer's progress notification → { wanted, summary, body, progress, state, actions,
    // toast, announce, stallKey, stalled }:
    //   wanted     the transfer runs and started at least notifyAfterMs ago, or it has a
    //              notification already (`previous`, this rule's last answer for it: its end is
    //              shown there too); a transfer that ends sooner makes none
    //   summary    "Sending 3 files to laptop" / "Saving 2 files"; at the end "Sent to laptop",
    //              "Saved 2 files", "1 of 3 not sent · <reason>" ("not saved" for a save); a
    //              cancelled one keeps its running summary
    //   body       the current file's name (plain); a stalled file "photo.jpg: No progress for
    //              3 min"; cancelled: why ("Cancelled", "Stopped: disconnected"); else ""
    //   progress   the share of bytes in percent (whole), -1 while unknown; 100 when done
    //   state      "running" | "done" | "failed" | "cancelled"
    //   actions    on the first stalled file, fileOffers' Skip and "Send now" / "Fetch now":
    //              [{ action, label, key }] (the file's key); else []
    //   toast      "whileRunning" for the mode "stay", "brief" for "brief"
    //   announce   a change of status the user should see: a file of the transfer stalls for
    //              the first time, the transfer is done or failed, or something other than the
    //              user's Cancel stopped it (a message such as "Stopped: disconnected"). Never on
    //              the first answer (the first toast is the start itself), a file moving again
    //              or stalling again, a Skip or a Cancel
    //   stallKey   the first stalled file's key (the one its actions are for), "" none
    //   stalled    the keys of every file that has stalled since the notification was made
    //              (what the next call compares with: one in it is not announced again)
    // `options` { previous, transfers (all of them, for fileOffers), stallMs, maxParallel,
    // progressKnown, notifyAfterMs }. A transfer: also `startedAt` (ms).
    function notification(transfer, now, mode, options) {
        const none = { wanted: false, summary: "", body: "", progress: -1, state: "running", actions: [], toast: "brief", announce: false, stallKey: "", stalled: [] };
        if (!_isObject(transfer))
            return none;
        const previous = _isObject(options?.previous) ? options.previous : null;
        const running = transfer.checking === true || transferState(transfer) === "running";
        const state = running ? "running" : transferState(transfer);
        const startedAt = _number(transfer.startedAt, _number(now, 0));
        const wanted = previous?.wanted === true || (running && _number(now, 0) - startedAt >= _number(options?.notifyAfterMs, notifyAfterMs));
        if (!wanted)
            return none;
        const save = transfer.kind === "save";
        const files = _files(transfer).filter(file => _isObject(file));
        const good = files.filter(file => String(file.problem ?? "") === "");
        const count = transfer.checking === true ? files.length : good.length;
        const device = TaildropRules.displayName(transfer.targetName ?? "");
        const runningSummary = save ? "Saving " + _filesWord(count) : "Sending " + _filesWord(count) + " to " + device;
        const total = totals(transfer);
        const known = progressReadable(transfer, options?.progressKnown);
        let summary = runningSummary;
        let body = "";
        let actions = [];
        let stallKey = "";
        const stalledNow = [];
        let progress = known && total.fraction >= 0 ? Math.floor(100 * total.fraction) : -1;
        if (state === "running") {
            const ready = _list(options?.transfers).filter(item => item.checking !== true);
            for (let i = 0; i < files.length && transfer.checking !== true; i++) {
                const minutes = stalledFor(files[i], now, options?.stallMs, known);
                if (minutes <= 0)
                    continue;
                stalledNow.push(fileKey(transfer.id, i));
                if (stallKey !== "")
                    continue;
                stallKey = fileKey(transfer.id, i);
                body = TaildropRules.displayName(files[i].name) + ": No progress for " + minutes + " min";
                const list = ready.some(item => item.id === transfer.id) ? ready : ready.concat([transfer]);
                actions = fileOffers(list, stallKey, Object.assign({}, options, { now: now })).map(offer => ({ action: offer.action, label: offer.label, key: stallKey }));
            }
            if (stallKey === "") {
                const current = files.find(file => isActive(file.state)) ?? files.find(file => file.state === "queued") ?? null;
                body = current ? TaildropRules.displayName(current.name) : "";
            }
        } else if (state === "done") {
            summary = save ? "Saved " + _filesWord(total.saved) : "Sent to " + device;
            progress = 100;
        } else if (state === "failed") {
            const failed = files.find(file => file.state === "failed") ?? null;
            const reason = TaildropRules.displayName(failed?.reason ?? "") || TaildropRules.displayName(transfer.message ?? "");
            summary = total.failed + " of " + total.count + (save ? " not saved" : " not sent") + (reason !== "" ? " · " + reason : "");
        } else {
            body = transferText(transfer);
        }
        const before = Array.isArray(previous?.stalled) ? previous.stalled.map(key => String(key)) : [];
        const stalled = before.concat(stalledNow.filter(key => !before.includes(key)));
        const stopped = state === "cancelled" && String(transfer.message ?? "") !== "";
        const announce = previous !== null && previous.wanted === true
            && (stalled.length > before.length
                || ((state === "done" || state === "failed" || stopped) && previous.state === "running"));
        return { wanted: true, summary: summary, body: body, progress: progress, state: state, actions: actions,
                 toast: notificationToast(mode), announce: announce, stallKey: stallKey, stalled: stalled };
    }

    // ---- Saving one file ----

    // The save script for ONE file, run AS THE USER (never through pkexec) with sh -c and its
    // values as arguments (never in the script's text): $1 curl, $2 the LocalAPI socket, $3 the
    // conflict policy, $4 the folder, $5 the escaped name, $6 the name to save as, $7 the
    // seconds the inbox removal may take (curl's --max-time on the DELETE alone). The folder
    // must be a real directory (not a link) that this user owns and may write. The file is
    // fetched from the LocalAPI (GET files/<name>, operator only) into a private staging
    // directory inside the folder (mktemp, 700), then moved into place by rename — `mv -T` never
    // into a directory, `-n` never over an existing file unless the policy is "overwrite" (a
    // rename replaces a link itself, never what it points to) — and only then deleted from
    // Tailscale's inbox (DELETE files/<name>), as `tailscale file get` does. "skip" leaves a
    // file whose name is taken waiting. No time limit on the fetch: the user stops a file that
    // does not move; only the inbox removal has one ($7).
    // While the fetch runs, "progress\t<bytes>" each time the staging copy's size changed,
    // looked at once a second; then one line: saved, saved-kept (saved, the inbox copy not
    // deleted), left, failed; "error" for the folder.
    readonly property string saveFileScript: [
        "set -u",
        "curl=$1; socket=$2; policy=$3; dir=$4; escaped=$5; name=$6; removal=$7",
        "child=''; watcher=''",
        "case $dir in /*) ;; *) printf 'error\\tnot-absolute\\n'; exit 3 ;; esac",
        "if [ -L \"$dir\" ] || [ ! -d \"$dir\" ]; then printf 'error\\tnot-a-folder\\n'; exit 3; fi",
        "[ -O \"$dir\" ] || { printf 'error\\tnot-yours\\n'; exit 3; }",
        "[ -w \"$dir\" ] || { printf 'error\\tnot-writable\\n'; exit 3; }",
        // A TERM (Skip, Cancel, the module ending it) first stops the fetch and the watcher,
        // then removes the staging directory: nothing can recreate a file in it afterwards. Set
        // before mktemp, so a stop right after it removes the directory too; only a directory
        // of the expected shape is ever removed
        "staging=''",
        "stop() { if [ -n \"$1\" ]; then kill \"$1\" 2> /dev/null; wait \"$1\" 2> /dev/null; fi; }",
        "cleanup() { stop \"$watcher\"; stop \"$child\"; case $staging in \"$dir\"/.tailscale-receiving.??????) rm -rf -- \"$staging\" ;; esac; }",
        "trap cleanup EXIT",
        "trap 'exit 143' TERM INT HUP",
        "staging=$(mktemp -d -p \"$dir\" .tailscale-receiving.XXXXXX) || { printf 'error\\tno-staging\\n'; exit 3; }",
        "case $staging in \"$dir\"/.tailscale-receiving.??????) ;; *) printf 'error\\tno-staging\\n'; exit 3 ;; esac",
        "base=http://local-tailscaled.sock/localapi/v0/files/",
        "case $name in '' | .* | -* | */*) printf 'failed\\t%s\\tbad-name\\n' \"$name\"; exit 0 ;; esac",
        "if [ \"$policy\" = skip ] && { [ -e \"$dir/$name\" ] || [ -L \"$dir/$name\" ]; }; then printf 'left\\t%s\\n' \"$name\"; exit 0; fi",
        "\"$curl\" -sS --fail --unix-socket \"$socket\" -o \"$staging/part\" \"$base$escaped\" > /dev/null 2>&1 &",
        "child=$!",
        // The watcher sleeps in the background and waits for it, so that its TERM is taken at
        // once and takes the sleep with it. A script killed outright (KILL: no trap runs) is
        // seen within a second: the watcher then ends the fetch, waits up to 5 s for it to go,
        // removes the staging directory with its partial file, and ends itself
        "( tick=''; last=''",
        "  trap 'if [ -n \"$tick\" ]; then kill \"$tick\" 2> /dev/null; fi; exit 0' TERM",
        "  orphaned() { kill \"$child\" 2> /dev/null; n=0; while kill -0 \"$child\" 2> /dev/null && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done;",
        "    case $staging in \"$dir\"/.tailscale-receiving.??????) rm -rf -- \"$staging\" ;; esac; exit 0; }",
        "  while :; do",
        "    kill -0 \"$$\" 2> /dev/null || orphaned",
        "    size=$(wc -c 2> /dev/null < \"$staging/part\" | tr -d ' \\t')",
        "    case $size in '' | *[!0-9]*) ;; *) if [ \"$size\" != \"$last\" ]; then printf 'progress\\t%s\\n' \"$size\"; last=$size; fi ;; esac",
        "    sleep 1 & tick=$!; wait \"$tick\"; tick=''",
        "  done ) &",
        "watcher=$!",
        "wait \"$child\"; status=$?; child=''",
        "stop \"$watcher\"; watcher=''",
        "if [ \"$status\" -ne 0 ]; then printf 'failed\\t%s\\tfetch\\n' \"$name\"; exit 0; fi",
        // From here a stop is noted, not taken mid-rename: a file moved into place is always
        // reported, so the shell never calls a saved file skipped (nor saves it twice)
        "stopped=''",
        "trap 'stopped=1' TERM INT HUP",
        "final=''",
        "case $policy in",
        "  overwrite) mv -f -T -- \"$staging/part\" \"$dir/$name\" 2> /dev/null && final=$name ;;",
        "  skip) mv -n -T -- \"$staging/part\" \"$dir/$name\" 2> /dev/null; [ -e \"$staging/part\" ] || final=$name ;;",
        "  *) case $name in ?*.*) stem=${name%.*}; ext=.${name##*.} ;; *) stem=$name; ext='' ;; esac",
        "     i=0; candidate=$name",
        "     while [ $i -lt 100 ]; do",
        "       [ $i -gt 0 ] && candidate=\"$stem ($i)$ext\"",
        "       if [ ! -e \"$dir/$candidate\" ] && [ ! -L \"$dir/$candidate\" ]; then",
        "         mv -n -T -- \"$staging/part\" \"$dir/$candidate\" 2> /dev/null",
        "         [ -e \"$staging/part\" ] || { final=$candidate; break; }",
        "       fi",
        "       i=$((i + 1))",
        "     done ;;",
        "esac",
        "if [ -z \"$final\" ]; then",
        "  [ -z \"$stopped\" ] || exit 143",
        "  rm -f -- \"$staging/part\"",
        "  if [ \"$policy\" = skip ]; then printf 'left\\t%s\\n' \"$name\"; else printf 'failed\\t%s\\tnot-placed\\n' \"$name\"; fi",
        "  exit 0",
        "fi",
        // The inbox copy is deleted even after a stop during the rename (else the next save
        // copies it again); a stop while the DELETE runs ends it and reports the file saved,
        // its inbox copy kept
        "trap 'printf \"saved-kept\\t%s\\t%s\\n\" \"$name\" \"$final\"; exit 143' TERM INT HUP",
        "\"$curl\" -sS --fail --max-time \"$removal\" --unix-socket \"$socket\" -X DELETE \"$base$escaped\" > /dev/null 2>&1 &",
        "child=$!",
        "wait \"$child\"; status=$?; child=''",
        "trap '' TERM INT HUP",
        "if [ \"$status\" -eq 0 ]; then printf 'saved\\t%s\\t%s\\n' \"$name\" \"$final\"",
        "else printf 'saved-kept\\t%s\\t%s\\n' \"$name\" \"$final\"; fi",
        "exit 0"
    ].join("\n")

    // Why a save file's run ended without its outcome line, in one short sentence: the
    // program not started (or not run at all) → notStarted; else "Not saved" (the file stays
    // waiting in the inbox)
    function saveReason(result) {
        if (!_isObject(result) || result.failedToStart === true || String(result.error ?? "") !== "")
            return notStarted;
        return "Not saved";
    }

    // One file's save argv. `options` { curl, socket, policy, folder, file: { escaped, saveAs }
    // (an entry of TaildropRules.parseWaiting), deleteSeconds (deleteLimitSeconds unless
    // given; whole seconds, 1 to 3600) } → { ok, error, argv }
    function saveFileArgv(options) {
        const curl = typeof options?.curl === "string" ? options.curl : "";
        const socket = typeof options?.socket === "string" ? options.socket : "";
        const policy = options?.policy;
        const folder = TaildropRules.cleanFolder(options?.folder);
        const file = options?.file;
        if (!curl.startsWith("/") || !socket.startsWith("/") || curl.length > 1024 || socket.length > 1024)
            return { ok: false, error: "Needs curl", argv: [] };
        if (!TaildropRules.conflictPolicies.includes(policy))
            return { ok: false, error: "Bad setting", argv: [] };
        if (TaildropRules.folderProblem(folder) !== "")
            return { ok: false, error: "Folder not usable", argv: [] };
        if (!_isObject(file))
            return { ok: false, error: "Nothing waiting", argv: [] };
        if (typeof file.escaped !== "string" || file.escaped === "" || file.escaped === "." || file.escaped === ".." || /[\/\u0000-\u001f]/.test(file.escaped)
                || typeof file.saveAs !== "string" || TaildropRules.safeReceivedName(file.saveAs) !== file.saveAs)
            return { ok: false, error: "Bad file name", argv: [] };
        const removal = Math.min(3600, Math.max(1, Math.round(_number(options?.deleteSeconds, deleteLimitSeconds))));
        return { ok: true, error: "", argv: ["sh", "-c", saveFileScript, "sh", curl, socket, policy, folder, file.escaped, file.saveAs, String(removal)] };
    }

    // One line of the save's output → null (not one of its lines), or
    //   { kind: "progress", bytes }
    //   { kind: "error", error }  the folder's problem
    //   { kind: "outcome", state: saved | left | failed, rawName, name, savedAs, path, kept
    //     (the inbox copy not deleted), reason }
    function parseSaveLine(line, folder) {
        const folderErrors = {
            "not-absolute": "Folder not usable", "not-a-folder": "Folder not found", "not-yours": "Not your folder",
            "not-writable": "Folder not writable", "no-staging": "Can't write here"
        };
        const reasons = { "bad-name": "Bad name", fetch: "Not fetched", "not-placed": "No free name" };
        const parts = String(line ?? "").replace(/\r?\n$/, "").split("\t");
        const outcome = (state, fields) => Object.assign({ kind: "outcome", state: state, rawName: parts[1], name: TaildropRules.displayName(parts[1]),
                                                           savedAs: "", path: "", kept: true, reason: "" }, fields);
        switch (parts[0]) {
        case "progress":
            return parts.length === 2 && /^[0-9]{1,15}$/.test(parts[1]) ? { kind: "progress", bytes: Number(parts[1]) } : null;
        case "error":
            return parts.length >= 2 ? { kind: "error", error: folderErrors[parts[1]] ?? "Folder not usable" } : null;
        case "saved":
        case "saved-kept":
            if (parts.length < 3 || parts[2] === "")
                return null;
            return outcome("saved", { savedAs: TaildropRules.displayName(parts[2]), path: TaildropRules.cleanFolder(folder) + "/" + parts[2],
                                      kept: parts[0] === "saved-kept" });
        case "left":
            return parts.length >= 2 ? outcome("left", { reason: "name taken" }) : null;
        case "failed":
            return parts.length >= 2 ? outcome("failed", { reason: reasons[parts[2]] ?? "Failed" }) : null;
        }
        return null;
    }
}
