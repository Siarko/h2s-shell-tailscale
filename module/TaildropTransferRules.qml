pragma Singleton

import QtQuick
import Quickshell

// Taildrop's transfers as pure rules: a transfer is one batch (a send of chosen files to one
// device, or a save of waiting files), each of its files one process. Here: the files'
// states, when a file counts as stalled, which queued files start (per-device pools, files
// the user started at once, a limit across pools), what a file and a transfer offer and say,
// a transfer's totals, each file's status (one of nine) and the page's status pills, what the bar popup shows of them (a device's line,
// the received part, whether it splits into two panels), the file list, a transfer's
// progress notification, the per-file save script, its argv and its output lines. No I/O: TaildropClient.qml runs what these
// decide; suite tests/TaildropTransferTest.qml.
//
// Nothing here stops a file because of time: a file that does not move is shown as stalled
// and the user decides (its "×", or "Send now" on a file waiting behind it).
//
// A transfer: { id, kind: "send" | "save", targetId, targetName (sends), files, popupCleared }.
// A file: { name, path (sends), size (-1 unknown), bytes, state, progressAt (the last time
// bytes grew, or its start), token (its run), forced (the user's "Send now" / "Fetch now":
// starts at once), reason (failed), savedAs (saved);
// sends also busId (the bus entry it took), runStartedAt, endedAt }.
Singleton {
    id: root

    // queued → starting → running → one of the ended states. Stalled is derived (stalledFor),
    // not a state: a file that moves again stops being stalled by itself.
    //   left       a save whose name was taken under "Leave waiting": it stays in the inbox
    //   skipped    the file's own "×": its process stopped, or a queued file never started
    //              (shown as "Cancelled")
    //   cancelled  the transfer's "×", Disconnect (sends), logout or an account switch,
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

    // The buttons that save received files, for the arrival notification, the popup and the
    // panel alike → [{ action: "save" | "saveIn", label, available, reason }]: "Save" (into the
    // settings' folder), and "Save in…" (a folder chosen for this one save) while nothing saves
    // by itself — auto-save off (`autoSave`), or Taildrop off on this computer
    // (`enabled` false). Both available as saveOffer says. While files save by themselves
    // and none waits (or the count is unknown), neither: a greyed Save would only stand there
    function saveOffers(autoSave, waitingCount, operation, enabled) {
        const offer = saveOffer(waitingCount, operation);
        const automatic = autoSave === true && enabled !== false;
        if (automatic && _number(waitingCount, 0) <= 0)
            return [];
        const offers = [{ action: "save", label: "Save", available: offer.available, reason: offer.reason }];
        if (!automatic)
            offers.push({ action: "saveIn", label: "Save in…", available: offer.available, reason: offer.reason });
        return offers;
    }

    // Whether a press of "Save in…" acts → { available, reason }. `offered` true: the button
    // was offered when its place was built (a notification posted before auto-save was turned
    // on keeps its "Save in…"); else it acts only while saveOffers offers it now, and says why
    // not. The account changing stops it either way
    function saveInOffer(autoSave, operation, enabled, offered) {
        const offer = saveOffer(1, operation);
        if (!offer.available)
            return offer;
        if (offered !== true && !saveOffers(autoSave, 1, operation, enabled).some(item => item.action === "saveIn"))
            return { available: false, reason: "Saved automatically" };
        return { available: true, reason: "" };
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
    // one and the file has not ended (a "×" already decided it). Late answers lose.
    // One exception: `answer` "saved" after a "×" on the file or its transfer in the same run — the file was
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
    //   - a file the user started at once (`forced`: "Send now" / "Fetch now") starts now,
    //     whatever its pool's slot and the limit across pools
    //   - else a pool runs one file at a time: a queued file starts while none of its pool
    //     runs, and while fewer than `limit` (maxParallel unless given) run across all send
    //     pools (the saves' pool has a limit of its own). Forced files that run count for both.
    //   - never two files of the same name to one device at once, forced or not: Tailscale's
    //     bus tells sends apart by peer and name only. A file held back by that waits for the
    //     name to free; the files behind it are not held back with it.
    //   - a send still being checked (`checking`) starts nothing, and holds its pool for the
    //     transfers after it: the checks may answer in any order, the sends go in the order
    //     they were asked for.
    function schedule(transfers, limit) {
        const most = Math.max(1, Math.floor(_number(limit, maxParallel)));
        const list = _list(transfers).slice().reverse();
        const running = {};
        const names = {};
        const across = { send: 0, save: 0 };
        const side = name => name === "save" ? "save" : "send";
        const note = (name, file) => {
            running[name] = (running[name] ?? 0) + 1;
            across[side(name)]++;
            (names[name] = names[name] ?? []).push(String(file.name ?? ""));
        };
        const nameTaken = (name, file) => side(name) === "send" && (names[name] ?? []).includes(String(file.name ?? ""));
        for (const transfer of list)
            for (const file of _files(transfer))
                if (_isObject(file) && isActive(file.state))
                    note(pool(transfer), file);
        const starts = [];
        for (const transfer of list) {
            if (transfer?.checking === true)
                continue;
            const name = pool(transfer);
            _files(transfer).forEach((file, i) => {
                if (!_isObject(file) || file.state !== "queued" || file.forced !== true || nameTaken(name, file))
                    return;
                starts.push(fileKey(transfer.id, i));
                note(name, file);
            });
        }
        const checking = {};
        for (const transfer of list) {
            const name = pool(transfer);
            if (transfer?.checking === true) {
                checking[name] = true;
                continue;
            }
            if (checking[name] === true)
                continue;
            const files = _files(transfer);
            for (let i = 0; i < files.length; i++) {
                const file = files[i];
                if (!_isObject(file) || file.state !== "queued" || file.forced === true)
                    continue;
                if ((running[name] ?? 0) >= 1 || across[side(name)] >= most)
                    break;
                if (nameTaken(name, file))
                    continue;
                starts.push(fileKey(transfer.id, i));
                note(name, file);
            }
        }
        return starts;
    }

    // ---- What a file offers ----

    // The word on a waiting file's button: "Send now" on a send, "Fetch now" on a save
    function nowLabel(kind) {
        return kind === "save" ? "Fetch now" : "Send now";
    }

    // The tooltip of a "Send now" that cannot start its file
    readonly property string sameNameGoing: "A file of this name is going there"

    // The "×" that stops something, asking first: a file's ("Cancel this file") or a whole
    // transfer's ("Cancel all files"); `ids` added for what it stops
    function cancelOffer(tooltip, ids) {
        const offer = { action: "cancel", label: "×", available: true, tooltip: tooltip, confirm: true, confirmLabel: "Cancel?" };
        return ids === undefined ? offer : Object.assign(offer, { ids: ids });
    }

    // A group header's button (a device's sends, the saves): "Cancel all", asking "Cancel
    // all?", then stopping every running transfer under it (`ids`)
    function groupCancelOffer(ids) {
        return { action: "cancel", label: "Cancel all", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel all?",
                 ids: Array.isArray(ids) ? ids : [] };
    }

    // Clear on what has ended: nothing stops, so it does not ask
    function clearOffer(ids) {
        const offer = { action: "clear", label: "Clear", available: true, tooltip: "", confirm: false, confirmLabel: "" };
        return ids === undefined ? offer : Object.assign(offer, { ids: ids });
    }

    // A file's buttons, each label with its action → [{ action: "now" | "cancel", label,
    // available, tooltip, confirm, confirmLabel }], in the order they stand:
    //   Send now /  every queued file: starts it at once beside what runs, past the limits
    //   Fetch now   (schedule's `forced`); unavailable while a file of the same name goes to
    //               that device (sends only: the bus could not tell the two apart), with why
    //   ×           a queued, starting or running file: asks "Cancel?", then stops that file
    // A stalled file offers only its "×": going on beside it is "Send now" on a file behind
    // it
    function fileOffers(transfers, key) {
        const place = parseKey(key);
        const list = _list(transfers);
        const transfer = place ? list.find(item => String(item.id) === place.transferId) : null;
        const file = transfer ? _files(transfer)[place.index] : null;
        if (!_isObject(file))
            return [];
        const offers = [];
        if (file.state === "queued") {
            const blocked = transfer.kind !== "save" && list.some(other => pool(other) === pool(transfer)
                && _files(other).some(item => item !== file && _isObject(item) && isActive(item.state) && String(item.name ?? "") === String(file.name ?? "")));
            offers.push({ action: "now", label: nowLabel(transfer.kind), available: !blocked, tooltip: blocked ? sameNameGoing : "", confirm: false, confirmLabel: "" });
        }
        if (file.state === "queued" || isActive(file.state))
            offers.push(cancelOffer("Cancel this file"));
        return offers;
    }

    // ---- A file's status ----

    // The nine statuses a file is shown in, each with one icon (a glyph of the shell's icon
    // font) and one kind (StatusPill's and ProgressBar's words: "normal" the accent, "muted",
    // "warning", "danger", "success") wherever it shows: the pills, a file's capsule, the
    // popup's lines. `tip`: the words after a count in a pill's tip and line ("3 queued").
    readonly property var statuses: ({
        sending:   { icon: "", kind: "normal",  tip: "sending" },
        receiving: { icon: "", kind: "normal",  tip: "receiving" },
        saving:    { icon: "", kind: "normal",  tip: "saving to the folder" },
        inbox:     { icon: "", kind: "muted",   tip: "in Tailscale's inbox" },
        queued:    { icon: "", kind: "muted",   tip: "queued" },
        stalled:   { icon: "", kind: "warning", tip: "with no progress" },
        failed:    { icon: "", kind: "danger",  tip: "failed" },
        cancelled: { icon: "", kind: "muted",   tip: "cancelled" },
        done:      { icon: "", kind: "success", tip: "done" }
    })
    // The order statuses stand in, in a pill and its expanded lines
    readonly property var statusOrder: ["sending", "receiving", "saving", "inbox", "queued", "stalled", "failed", "cancelled", "done"]
    // Taildrop off on this computer: ⏻, muted
    readonly property string offIcon: ""
    // The statuses whose bar moves: their bar waves (ProgressBar's `wave`); never stalled
    readonly property var movingStatuses: ["sending", "receiving", "saving"]
    // The inbox's part while its count is unknown
    readonly property string inboxUnknownLine: "Files in Tailscale's inbox"

    // A file's status (one of statuses' keys), "" for what is not a file: queued → queued;
    // starting or running → stalled (stalledFor, its progress readable: progressReadable with
    // `known`) else sending (a save: saving); sent, saved → done; failed (also refused by the
    // check) → failed; skipped, cancelled → cancelled; left (its name taken, it stays in the
    // inbox) → inbox. A file still coming in (the bus's incoming entry) is "receiving".
    function fileStatus(file, transfer, now, stall, known) {
        if (!_isObject(file))
            return "";
        const state = String(file.state ?? "");
        if (isActive(state))
            return stalledFor(file, now, stall, progressReadable(transfer, known)) > 0 ? "stalled" : transfer?.kind === "save" ? "saving" : "sending";
        const words = { queued: "queued", sent: "done", saved: "done", failed: "failed", skipped: "cancelled", cancelled: "cancelled", left: "inbox" };
        return words[state] ?? "";
    }

    // A status's line with its count ("3 queued"), as a pill's tip and expanded line; "" for
    // no count or no status. Stalled with how long (the shortest of `extra.minutes`: "1 with
    // no progress for 3 min"); failed with the reason when every failed file shares one
    // (`extra.reasons`: "1 failed · Not readable"), else "2 failed"
    function statusLine(status, count, extra) {
        const number = Math.floor(_number(count, 0));
        if (!statuses.hasOwnProperty(status) || number <= 0)
            return "";
        const line = number + " " + statuses[status].tip;
        const minutes = Array.isArray(extra?.minutes) ? extra.minutes.filter(value => _number(value, 0) > 0) : [];
        if (status === "stalled" && minutes.length > 0)
            return line + " for " + Math.min(...minutes) + " min";
        const reasons = Array.isArray(extra?.reasons) ? extra.reasons.map(reason => String(reason ?? "")) : [];
        if (status === "failed" && reasons.length > 0 && reasons[0] !== "" && reasons.every(reason => reason === reasons[0]))
            return line + " · " + reasons[0];
        return line;
    }

    // ---- What a file says ----

    // A file's row → { name (plain, for the screen), text, tone, bar, status, wave }.
    // `text` while running: its status word and percent ("Sending · 67 %", "Saving · 12 %"),
    // the word alone ("Sending…") while its size is unknown. `status` fileStatus's; `tone`, its text's: "normal" while running, "warning" when
    // stalled, "danger" when failed (also refused by the check), "success" when sent or saved,
    // "muted" when queued, cancelled or left. `bar`: null (none), or { kind, value } for the
    // public ProgressBar: "normal" while running (-1 while its size is unknown), "warning"
    // where a stalled file stopped, "danger" full when failed, "success" full when sent or
    // saved; none when queued, cancelled or left. `wave`: the bar moves (movingStatuses: sending,
    // saving; never stalled). The user's "×" on a file (state skipped) reads "Cancelled".
    // `known` false: a send's progress cannot be read now (progressReadable) — "Sending…" and
    // a bar of unknown length, never a percent from before or the stall line
    function fileRow(transfer, file, now, stall, known) {
        if (!_isObject(file))
            return { name: "", text: "", tone: "normal", bar: null, status: "", wave: false };
        const name = TaildropRules.displayName(file.name);
        const size = _number(file.size, -1);
        const bytes = Math.max(0, _number(file.bytes, 0));
        const state = String(file.state ?? "");
        const status = fileStatus(file, transfer, now, stall, known);
        const row = (text, tone, bar) => ({ name: name, text: text, tone: tone, bar: bar, status: status, wave: movingStatuses.includes(status) });
        if (isActive(state) && !progressReadable(transfer, known))
            return row(transfer?.kind === "save" ? "Saving…" : "Sending…", "normal", { kind: "normal", value: -1 });
        if (isActive(state)) {
            const minutes = stalledFor(file, now, stall);
            const percent = TaildropRules.percent(bytes, size);
            const word = transfer?.kind === "save" ? "Saving" : "Sending";
            const text = minutes > 0 ? "No progress for " + minutes + " min"
                : percent >= 0 ? word + " · " + percent + " %" : word + "…";
            const tone = minutes > 0 ? "warning" : "normal";
            return row(text, tone, { kind: tone, value: size > 0 ? Math.min(1, bytes / size) : -1 });
        }
        if (state === "sent")
            return row("Sent", "success", { kind: "success", value: 1 });
        if (state === "saved") {
            const savedAs = TaildropRules.displayName(file.savedAs ?? "");
            return row(savedAs !== "" && savedAs !== name ? "Saved as " + savedAs : "Saved", "success", { kind: "success", value: 1 });
        }
        if (state === "failed")
            return row(TaildropRules.displayName(file.reason ?? "") || "Failed", "danger", { kind: "danger", value: 1 });
        const words = { queued: "Queued", skipped: "Cancelled", cancelled: "Cancelled", left: "Left waiting · name taken" };
        return row(words[state] ?? "", "muted", null);
    }

    // A file still coming from a peer into Tailscale's inbox (the bus's incoming entry
    // { name, size, received }) → a row as fileRow's, without buttons: "Receiving · 40 %", or
    // "Receiving…" while its size is unknown; status "receiving", its bar waving
    function incomingRow(item) {
        if (!_isObject(item))
            return { name: "", text: "", tone: "normal", bar: null, status: "", wave: false };
        const size = _number(item.size, -1);
        const received = Math.max(0, _number(item.received, 0));
        const percent = TaildropRules.percent(received, size);
        return { name: TaildropRules.displayName(item.name), text: percent >= 0 ? "Receiving · " + percent + " %" : "Receiving…", tone: "normal",
                 bar: { kind: "normal", value: size > 0 ? Math.min(1, received / size) : -1 }, status: "receiving", wave: true };
    }

    // The header above the files still coming in (the page's panel): "Receiving" while one
    // comes in, "" (no header) while none does
    function incomingTitle(count) {
        return _number(count, 0) > 0 ? "Receiving" : "";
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
    // after its "×" or a stop, the stop's words ("Cancelled", "Stopped: disconnected"); a send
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

    // A transfer's button → [{ action: "cancel" | "clear", label, available, tooltip, confirm,
    // confirmLabel }]: while running the "×" that asks "Cancel?" and stops all its files
    // (cancelOffer), once it ended Clear
    function transferOffers(transfer) {
        if (!_isObject(transfer))
            return [];
        return transferState(transfer) === "running" || transfer.checking === true ? [cancelOffer("Cancel all files")] : [clearOffer()];
    }

    // The list as kept: every running transfer, and the newest maxEndedKept that ended
    // (`transfers` newest first)
    function kept(transfers) {
        let ended = 0;
        return _list(transfers).filter(transfer => transferState(transfer) === "running" || ++ended <= maxEndedKept);
    }

    // Taildrop turned off on this computer (TaildropRules.offState's canSend false) → the
    // transfers with every send file not yet started cancelled — a send still being checked
    // wholly — and those sends' line saying why (`offStopMessage`); files running go on to
    // their end, saves are left alone. A send with nothing to cancel is the same object
    readonly property string offStopMessage: "Stopped: Taildrop off"
    function offStop(transfers) {
        return _list(transfers).map(transfer => {
            if (!_isObject(transfer) || transfer.kind !== "send")
                return transfer;
            const files = _files(transfer);
            if (transfer.checking !== true && !files.some(file => _isObject(file) && file.state === "queued"))
                return transfer;
            return Object.assign({}, transfer, { checking: false, message: offStopMessage,
                files: files.map(file => _isObject(file) && file.state === "queued" ? Object.assign({}, file, { state: "cancelled", endedAt: 0 }) : file) });
        });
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

    // The page's Send, its label with its action → { action: "send" | "cancel", label,
    // available, tooltip, confirm, confirmLabel, targetIds, cancelIds }:
    //   send    "Send to laptop" for one device, "Send to 3 devices" for several, "Send" for
    //           none; on with a device and files chosen; `targetIds` the devices a click sends
    //           to (pickedTargets)
    //   cancel  while sends started on the page run (`transfers`, the client's) and no file is
    //           chosen: the "×" that asks "Cancel?" and stops them (`cancelIds`)
    // The chosen files move into the transfers at the click, so a second click has nothing to
    // send again: the button turns into the "×" for what it started
    function sendButton(targets, pickedIds, chosenCount, transfers) {
        const picked = pickedTargets(targets, pickedIds);
        const targetIds = picked.map(target => String(target.id));
        const cancelIds = _list(transfers).filter(transfer => transfer.kind === "send" && transfer.origin === "page" && _runningTransfer(transfer))
            .map(transfer => String(transfer.id));
        if (cancelIds.length > 0 && _number(chosenCount, 0) <= 0)
            return Object.assign(cancelOffer("Cancel all files"), { targetIds: targetIds, cancelIds: cancelIds });
        const label = picked.length === 0 ? "Send"
            : picked.length === 1 ? "Send to " + TaildropRules.displayName(picked[0].name ?? "")
            : "Send to " + picked.length + " devices";
        return { action: "send", label: label, available: picked.length > 0 && _number(chosenCount, 0) > 0, tooltip: "", confirm: false, confirmLabel: "",
                 targetIds: targetIds, cancelIds: [] };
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
    // text ("No progress for 3 min"), offers (fileOffers: its "×" only), status "stalled" },
    // null none.
    // `options` { now, stallMs, progressKnown }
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
                return { key: key, name: row.name, text: row.text, offers: fileOffers(ready, key), status: "stalled" };
            }
        }
        return null;
    }

    // The first queued file among `group`'s transfers (oldest transfer first) → { key, name,
    // text "Queued", offers (fileOffers' "Send now" / "Fetch now" only), status "queued" },
    // null none
    function _firstWaiting(group, transfers) {
        const ready = _list(transfers).filter(transfer => transfer.checking !== true);
        for (const transfer of group.slice().reverse()) {
            if (transfer.checking === true)
                continue;
            const index = _files(transfer).findIndex(file => _isObject(file) && file.state === "queued");
            if (index < 0)
                continue;
            const key = fileKey(transfer.id, index);
            return { key: key, name: TaildropRules.displayName(transfer.files[index].name), text: "Queued",
                     offers: fileOffers(ready, key).filter(offer => offer.action === "now"), status: "queued" };
        }
        return null;
    }

    // Whether a group of transfers has a problem: a file stalled (`stall`, _firstStall's),
    // failed, or refused by the check (`problem` set) — its line and bar take _problemKind's tone
    function _problem(group, stall) {
        return _problemKind(group, stall) !== "";
    }

    // A group's problem as a kind: "danger" with a file failed or refused by the check (the
    // worse one), else "warning" with a file stalled (`stall`), else ""
    function _problemKind(group, stall) {
        if (group.some(transfer => _files(transfer).some(file => _isObject(file) && (file.state === "failed" || String(file.problem ?? "") !== ""))))
            return "danger";
        return stall !== null ? "warning" : "";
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
    // sent | failed | refused | not sent, problem, status (fileStatus) }], cancelIds (what its "×" stops: every
    // running one), clearIds (what its Clear clears: every ended one shown), offers (while
    // sending "Cancel all", which asks, groupCancelOffer with cancelIds; once ended Clear, clearOffer with
    // clearIds), problem (_problem), problemKind (_problemKind: the line's tone, "" none),
    // stall (_firstStall, while sending),
    // waiting (_firstWaiting, while sending: its "Send now") }. Files the check refused
    // (`problem`) do not count against "done".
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
        for (const transfer of group.slice().reverse()) {
            const known = progressReadable(transfer, options?.progressKnown);
            for (const file of _files(transfer).filter(item => _isObject(item))) {
                const problem = String(file.problem ?? "");
                const state = String(file.state ?? "");
                const outcome = problem !== "" ? "refused" : state === "sent" ? "sent" : state === "failed" ? "failed"
                    : state === "queued" || isActive(state) ? "sending" : "not sent";
                files.push({ path: String(file.path ?? ""), name: TaildropRules.displayName(file.name), ok: problem === "",
                             size: Math.max(0, _number(file.size, 0)), sent: Math.max(0, _number(file.bytes, 0)), outcome: outcome, problem: problem,
                             status: transfer.checking === true && !isEnded(state) ? "queued" : fileStatus(file, transfer, options?.now, options?.stallMs, known) });
            }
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
        const cancelIds = running.map(transfer => String(transfer.id));
        const clearIds = shown.filter(transfer => !_runningTransfer(transfer)).map(transfer => String(transfer.id));
        const stall = state === "sending" ? _firstStall(running, transfers, options) : null;
        return { targetId: id, state: state, message: message, known: options?.progressKnown !== false, files: files,
                 cancelIds: cancelIds, clearIds: clearIds,
                 offers: running.length > 0 ? [groupCancelOffer(cancelIds)] : [clearOffer(clearIds)],
                 problem: _problem(group, stall), problemKind: _problemKind(group, stall), stall: stall,
                 waiting: state === "sending" ? _firstWaiting(running, transfers) : null };
    }

    // The popup's received part: its saves read as one line — those running, or, when none
    // runs, those ended and not cleared there. → null none, or { kind: "saving" | "result",
    // text ("Saving 2 of 5"; "Saved photo.jpg", "Saved 3 files", "Saved 2 of 3", why not),
    // tone (normal | success | warning | danger | muted), bar (null, or { kind, value } for the
    // ProgressBar: the bytes so far while saving, -1 unknown; full in success when every file
    // was saved, full in danger when one failed), problem (_problem: a file stalled or
    // failed — the tone and the bar in _problemKind's: warning stalled, danger failed),
    // status (the line's: saving, stalled or failed while saving; done, failed, cancelled or
    // inbox (left waiting) once ended), wave (the bar moves: saving, never on a problem or
    // once ended), offers (while saving "Cancel all", which
    // asks, groupCancelOffer with cancelIds; once ended Clear, clearOffer with clearIds; none while the
    // popup is two panels — the files panel's header has them), cancelIds,
    // clearIds, stall (_firstStall) and waiting (_firstWaiting), both while saving and the
    // popup is one panel (not `options.split`) }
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
            const stall = _firstStall(running, transfers, options);
            const problemKind = _problemKind(running, stall);
            const problem = problemKind !== "";
            const cancelIds = running.map(transfer => String(transfer.id));
            const one = options?.split !== true;
            return { kind: "saving", text: sum.count === 1 ? "Saving 1 file" : "Saving " + Math.min(sum.count, sum.ended + 1) + " of " + sum.count,
                     tone: problem ? problemKind : "normal", bar: { kind: problem ? problemKind : "normal", value: fraction }, problem: problem,
                     status: problemKind === "danger" ? "failed" : problemKind === "warning" ? "stalled" : "saving",
                     wave: problemKind === "",
                     offers: one ? [groupCancelOffer(cancelIds)] : [], cancelIds: cancelIds, clearIds: [],
                     stall: one ? stall : null, waiting: one ? _firstWaiting(running, transfers) : null };
        }
        let text;
        let tone;
        let status;
        if (sum.count > 0 && sum.saved === sum.count) {
            const only = files[0];
            text = sum.count === 1 ? "Saved " + (TaildropRules.displayName(only.savedAs ?? "") || TaildropRules.displayName(only.name)) : "Saved " + sum.count + " files";
            tone = "success";
            status = "done";
        } else if (sum.saved > 0) {
            text = "Saved " + sum.saved + " of " + sum.count;
            tone = sum.failed > 0 ? "danger" : "muted";
            status = sum.failed > 0 ? "failed" : "done";
        } else if (sum.failed > 0) {
            const failed = files.find(file => file.state === "failed");
            text = TaildropRules.displayName(failed?.reason ?? "") || TaildropRules.displayName(group[0].message ?? "") || "Not saved";
            tone = "danger";
            status = "failed";
        } else if (sum.cancelled + sum.skipped > 0) {
            text = TaildropRules.displayName(group.find(transfer => String(transfer.message ?? "") !== "")?.message ?? "") || "Cancelled";
            tone = "muted";
            status = "cancelled";
        } else {
            text = sum.left > 0 ? "Left waiting · name taken" : "Not saved";
            tone = "muted";
            status = sum.left > 0 ? "inbox" : "cancelled";
        }
        return { kind: "result", text: text, tone: tone,
                 bar: sum.failed > 0 ? { kind: "danger", value: 1 } : tone === "success" ? { kind: "success", value: 1 } : null,
                 problem: sum.failed > 0, status: status, wave: false, offers: options?.split === true ? [] : [clearOffer(clearIds)], cancelIds: [], clearIds: clearIds, stall: null, waiting: null };
    }

    // Whether the bar popup shows its files in a second panel: more than 2 files in all in the
    // transfers it shows (shownIn "popup": running, or ended and not cleared there) — sends
    // to every device and saves together; files the check refused (`problem`) not counted.
    // `listedIds` given (the devices the popup lists): also when a send it shows goes to a
    // device not among them (gone from the tailnet, logged out) — only the files panel has a
    // place for it, with its "Cancel all" or Clear. `chosenOpen` (TaildropRules.popupFilesOpen):
    // a row's "N files" opened it for the files picked
    function popupSplit(transfers, listedIds, chosenOpen) {
        if (chosenOpen === true)
            return true;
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

    // The page's title for the saves: "Saving to Downloads · 2 files" — the folder's last
    // part (plain, capped: displayName) when every file goes to one folder; "Saving · 3
    // files" when they go to several or the folder is not known
    function saveGroupTitle(files) {
        const list = Array.isArray(files) ? files.filter(file => _isObject(file)) : [];
        const folders = list.map(file => String(file.folder ?? "")).filter((folder, index, all) => all.indexOf(folder) === index);
        const trimmed = folders.length === 1 ? folders[0].replace(/\/+$/, "") : "";
        const name = folders.length === 1 && folders[0] !== "" ? (trimmed === "" ? "/" : TaildropRules.displayName(TaildropRules.baseName(trimmed))) : "";
        return (name !== "" ? "Saving to " + name : "Saving") + " · " + _filesWord(list.length);
    }

    // The file list, keyed for its Repeater, for a view ("popup": its files panel; "page":
    // the page's) → { keys, byKey }: a header per device sent to ("send:<device id>") and
    // one for the saves ("save": last in the popup, first on the page, right under the files
    // coming in), each followed by its transfers' file keys (fileKey; oldest transfer first:
    // the order they go in), of the transfers the view shows (shownIn).
    // byKey[header] = { kind: "header", title (plain: the popup "laptop", "Received files";
    // the page "To laptop · 3 files", "Saving to Downloads · 2 files": saveGroupTitle), rule
    // (a line above it: every header but the first), offers ["Cancel all", which asks and
    // stops every running transfer under it (groupCancelOffer, `ids`), or Clear for every
    // ended one (clearOffer, `ids`)] };
    // byKey[file] = { kind: "file", transferId, index } — its offers are fileOffers'.
    // The popup also lists the files picked for a device and not sent yet (`options.choices`,
    // { <device id>: paths }: TaildropClient.popupChoices), after that device's transfers'
    // files under its header (one made for it, titled from `options.names` { <device id>:
    // name }, when nothing was sent to it): byKey[chosenKey] = { kind: "chosen", deviceId,
    // path } — chosenRow and chosenOffers. A header over picked files only has no button
    function fileList(transfers, view, options) {
        const where = view === "page" ? "page" : "popup";
        const groups = [];
        const byGroup = {};
        for (const transfer of _list(transfers)) {
            if (!shownIn(transfer, where))
                continue;
            const key = transfer.kind === "save" ? "save" : "send:" + String(transfer.targetId ?? "");
            if (!byGroup[key]) {
                byGroup[key] = { key: key, name: TaildropRules.displayName(transfer.targetName ?? ""), transfers: [] };
                groups.push(byGroup[key]);
            }
            byGroup[key].transfers.push(transfer);
        }
        const choices = where === "popup" && _isObject(options?.choices) ? options.choices : {};
        for (const id of Object.keys(choices)) {
            const paths = TaildropRules.popupPaths(choices, id).filter((path, index, all) => typeof path === "string" && path !== "" && all.indexOf(path) === index);
            if (paths.length === 0)
                continue;
            const key = "send:" + id;
            if (!byGroup[key]) {
                byGroup[key] = { key: key, name: TaildropRules.displayName(options?.names?.[id] ?? ""), transfers: [] };
                groups.push(byGroup[key]);
            }
            byGroup[key].chosen = paths;
        }
        const keys = [];
        const byKey = {};
        const sends = groups.filter(item => item.key !== "save");
        const saves = groups.filter(item => item.key === "save");
        (where === "page" ? saves.concat(sends) : sends.concat(saves)).forEach((group, order) => {
            const running = group.transfers.filter(transfer => _runningTransfer(transfer)).map(transfer => String(transfer.id));
            const ended = group.transfers.filter(transfer => !_runningTransfer(transfer)).map(transfer => String(transfer.id));
            const count = group.transfers.reduce((sum, transfer) => sum + _files(transfer).filter(file => _isObject(file)).length, 0);
            const title = where === "popup" ? (group.key === "save" ? "Received files" : group.name)
                : group.key === "save" ? saveGroupTitle([].concat(...group.transfers.map(transfer => _files(transfer))))
                : "To " + group.name + " · " + _filesWord(count);
            keys.push(group.key);
            byKey[group.key] = { kind: "header", title: title, rule: order > 0,
                                 offers: running.length > 0 ? [groupCancelOffer(running)] : ended.length > 0 ? [clearOffer(ended)] : [] };
            // `transfers` is newest first; a device's files go in the order they were sent
            for (const transfer of group.transfers.slice().reverse())
                _files(transfer).forEach((file, index) => {
                    if (!_isObject(file))
                        return;
                    const key = fileKey(transfer.id, index);
                    keys.push(key);
                    byKey[key] = { kind: "file", transferId: String(transfer.id), index: index };
                });
            const deviceId = group.key.slice("send:".length);
            for (const path of group.chosen ?? []) {
                const key = chosenKey(deviceId, path);
                keys.push(key);
                byKey[key] = { kind: "chosen", deviceId: deviceId, path: path };
            }
        });
        return { keys: keys, byKey: byKey };
    }

    // A picked file's key in the popup's list: never a fileKey (those have no line break)
    function chosenKey(deviceId, path) {
        return "chosen\n" + String(deviceId) + "\n" + String(path);
    }

    // A picked file's capsule: its name, "Not sent", no bar
    function chosenRow(path) {
        return { name: TaildropRules.displayName(TaildropRules.baseName(String(path ?? ""))), text: "Not sent", tone: "normal", bar: null, status: "", wave: false };
    }

    // A picked file's button: "×" drops it from the device's files, without asking (nothing
    // was sent)
    function chosenOffers() {
        return [{ action: "drop", label: "×", available: true, tooltip: "Drop", confirm: false, confirmLabel: "" }];
    }

    // ---- The page's summary: the status pills ----

    // The pills on the page (StatusPill, module API 1.35) → { pills: [{ key: "send" |
    // "receive" | "off", icon, label, kind, parts }], none ("No transfers" with no pill, else
    // "") }. Two pills, each only while it has files:
    //   send     the files of the sends the page still shows (shownIn "page"): "Sending X/Y",
    //            X sent of Y files, the lead ↑ in the accent
    //   receive  the files coming in (`incoming`, the bus's entries: receiving), those of the
    //            saves the page still shows, and the rest of Tailscale's inbox: "Receiving
    //            X/Y", X saved of Y, the lead ↓
    // `parts`: each status present (statusOrder), as an icon and its count in its kind, its
    // tip and line ("3 queued"; statusLine). Finished (nothing sending, receiving, saving,
    // queued, stalled or in the inbox): every file done → "✓ Sent 5/5" ("Saved 3/3") in
    // success, no parts; else "Sent 4/5 ·" with the parts that are not done ("✕ 1"). While
    // files go, `done` is one of the parts too.
    // `waiting`: the client's waiting list ([{ name }]), null while it is unknown (not the
    // operator). A file of a save the page shows that is still in the inbox counts once:
    // queued, saving, stalled or failed in that status; cancelled or left as in the inbox. The list unknown while the event stream says files wait
    // (`options.busWaiting`): an inbox part without a count ("Files in Tailscale's inbox").
    // Taildrop off on this computer (`offState`, TaildropRules.offState: canSend false): one
    // muted pill "⏻ Off · 2 in inbox" (offState.summary) in place of both.
    // `options` { now, stallMs, progressKnown, busWaiting }
    function statusPills(transfers, incoming, waiting, offState, options) {
        if (_isObject(offState) && offState.canSend === false)
            return { pills: [{ key: "off", icon: offIcon, label: String(offState.summary ?? "") || "Off", kind: "muted", parts: [] }], none: "" };
        const shown = _list(transfers).filter(transfer => shownIn(transfer, "page"));
        const tally = () => ({ counts: {}, minutes: [], reasons: [] });
        const add = (sum, status, minutes, reason) => {
            if (status === "")
                return;
            sum.counts[status] = (sum.counts[status] ?? 0) + 1;
            if (status === "stalled")
                sum.minutes.push(minutes);
            if (status === "failed")
                sum.reasons.push(reason);
        };
        const sends = tally();
        const receives = tally();
        // The inbox holds one file per name. A save's file still in it under its name: queued,
        // being saved or failed — counted in that status, its inbox entry not counted again;
        // cancelled or left there — waiting again, counted as in the inbox (its entry). A saved
        // file left the inbox: an entry of its name is a new arrival
        const waitingNames = Array.isArray(waiting) ? waiting.filter(item => _isObject(item)).map(item => String(item.name ?? "")) : [];
        const saveNames = [];
        for (const transfer of shown) {
            const save = transfer.kind === "save";
            const known = progressReadable(transfer, options?.progressKnown);
            for (const file of _files(transfer)) {
                if (!_isObject(file))
                    continue;
                const status = transfer.checking === true && !isEnded(file.state) ? "queued" : fileStatus(file, transfer, options?.now, options?.stallMs, known);
                const name = String(file.name ?? "");
                if (save && ["queued", "saving", "stalled", "failed"].includes(status))
                    saveNames.push(name);
                else if (save && (status === "cancelled" || status === "inbox") && waitingNames.includes(name))
                    continue;
                add(save ? receives : sends, status, stalledFor(file, options?.now, options?.stallMs, known), TaildropRules.displayName(file.reason ?? ""));
            }
        }
        for (const item of Array.isArray(incoming) ? incoming : [])
            if (_isObject(item))
                add(receives, "receiving");
        const inboxUnknown = !Array.isArray(waiting) && options?.busWaiting === true;
        if (Array.isArray(waiting))
            for (const item of waiting)
                if (_isObject(item) && !saveNames.includes(String(item.name ?? "")))
                    add(receives, "inbox");
        const pills = [];
        const send = _pill("send", "", "Sending", "Sent", sends, false);
        const receive = _pill("receive", "", "Receiving", "Saved", receives, inboxUnknown);
        if (send !== null)
            pills.push(send);
        if (receive !== null)
            pills.push(receive);
        return { pills: pills, none: pills.length === 0 ? "No transfers" : "" };
    }

    // Whether a pill stays expanded with these parts: an expanded pill whose parts drop to
    // none folds for good, so it does not open again by itself when parts come back
    function pillExpanded(expanded, parts) {
        return expanded === true && Array.isArray(parts) && parts.length > 0;
    }

    // One pill of statusPills from its tally ({ counts, minutes, reasons }); null without files
    function _pill(key, icon, going, ended, sum, inboxUnknown) {
        const total = statusOrder.reduce((all, status) => all + (sum.counts[status] ?? 0), 0);
        if (total === 0 && !inboxUnknown)
            return null;
        const done = sum.counts.done ?? 0;
        const moving = inboxUnknown || ["sending", "receiving", "saving", "inbox", "queued", "stalled"].some(status => (sum.counts[status] ?? 0) > 0);
        const part = status => {
            const line = statusLine(status, sum.counts[status], { minutes: sum.minutes, reasons: sum.reasons });
            return { icon: statuses[status].icon, text: String(sum.counts[status]), kind: statuses[status].kind, tip: line, line: line };
        };
        if (!moving && done === total)
            return { key: key, icon: statuses.done.icon, label: ended + " " + done + "/" + total, kind: "success", parts: [] };
        if (!moving)
            return { key: key, icon: icon, label: ended + " " + done + "/" + total + " ·", kind: "normal",
                     parts: statusOrder.filter(status => status !== "done" && (sum.counts[status] ?? 0) > 0).map(part) };
        const parts = [];
        for (const status of statusOrder) {
            if ((sum.counts[status] ?? 0) > 0)
                parts.push(part(status));
            else if (status === "inbox" && inboxUnknown)
                parts.push({ icon: statuses.inbox.icon, text: "", kind: statuses.inbox.kind, tip: inboxUnknownLine, line: inboxUnknownLine });
        }
        return { key: key, icon: icon, label: total > 0 ? going + " " + done + "/" + total : going, kind: "normal", parts: parts };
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
    //   body       the current file's name (plain) and its place among the transfer's files
    //              ("holiday-photos.zip · 2 of 3"; one file: its name alone); a stalled file
    //              "photo.jpg: No progress for 3 min"; cancelled: why ("Cancelled", "Stopped:
    //              disconnected"); else ""
    //   progress   the share of bytes in percent (whole), -1 while unknown; 100 when done
    //   state      "running" | "done" | "failed" | "cancelled"
    //   actions    while a file is stalled: "Skip" for the first stalled file, [{ action:
    //              "skip", label, key }] (the file it is for); else []. A notification cannot
    //              ask first, so the stalled file's action is a plain "Skip", not the asking "×";
    //              starting a waiting file at once is the views' "Send now", never offered here
    //   toast      "whileRunning" for the mode "stay", "brief" for "brief"
    //   announce   a change of status the user should see: a file of the transfer stalls for
    //              the first time, the transfer is done or failed, or something other than the
    //              user's Cancel stopped it (a message such as "Stopped: disconnected"). Never on
    //              the first answer (the first toast is the start itself), a file moving again
    //              or stalling again, a Skip or a Cancel
    //   stallKey   the first stalled file's key (the one its actions are for), "" none
    //   stalled    the keys of every file that has stalled since the notification was made
    //              (what the next call compares with: one in it is not announced again)
    // `options` { previous, stallMs, progressKnown, notifyAfterMs }. A transfer: also `startedAt` (ms).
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
            for (let i = 0; i < files.length && transfer.checking !== true; i++) {
                const minutes = stalledFor(files[i], now, options?.stallMs, known);
                if (minutes <= 0)
                    continue;
                stalledNow.push(fileKey(transfer.id, i));
                if (stallKey !== "")
                    continue;
                stallKey = fileKey(transfer.id, i);
                body = TaildropRules.displayName(files[i].name) + ": No progress for " + minutes + " min";
                actions = [{ action: "skip", label: "Skip", key: stallKey }];
            }
            if (stallKey === "") {
                // Its place among the files that go (those the check refused are not counted)
                const counted = transfer.checking === true ? files : good;
                // The file running; with several (one started at once), the latest started
                const active = counted.filter(file => isActive(file.state));
                const latest = active.reduce((best, file) => best === null || _number(file.runStartedAt, 0) > _number(best.runStartedAt, 0) ? file : best, null);
                const current = latest ?? counted.find(file => file.state === "queued") ?? null;
                const place = counted.indexOf(current) + 1;
                body = current === null ? "" : TaildropRules.displayName(current.name) + (counted.length > 1 ? " · " + place + " of " + counted.length : "");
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

    // One file's save argv. `options` { curl, socket, policy, folder (the file's transfer's:
    // the settings' folder, or the one chosen by "Save in…"), file: { escaped, saveAs }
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
