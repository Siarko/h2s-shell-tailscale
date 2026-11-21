import QtQuick
import qs.api

// Taildrop's live side (delivery step 4): I/O only, every decision TaildropRules' and
// TaildropTransferRules'. Made by
// the live client (TailscaleClient.taildrop), on its process runner (ended with the module).
//
// WHO: Taildrop — sending and receiving — needs this user to be Tailscale's operator. The
// LocalAPI's file-put and files/ need write access (root or the operator), and nothing of
// Taildrop runs through pkexec: a root `file cp` would open paths the user chose long after
// any check (a swapped file or parent link makes root read and send what the user cannot
// read), and a root `file get` would leave root's files in the user's folder. Not the
// operator: the page offers becoming it.
//
// SENDING — one transfer per device a send goes to, its files each one `tailscale file cp --
// <path> <IPv4>:` as the user, OUTSIDE the client's change lock (a long send must not block
// Disconnect or the settings), without a time limit. TaildropTransferRules.schedule decides
// which file starts: one at a time per device (a second send to it queues), devices side by
// side up to maxParallel; "Send now" on a waiting file starts it at once, past both. A
// user-side `find -P` first, once per request, only for a clear message (links, folders,
// unreadable, missing). Progress from the bus's OutgoingFiles, per file and peer. A file with
// no progress for stallMs says so and waits for the user: its "×" (its process stopped, the
// next starts), or "Send now" on a file behind it; nothing is stopped by time. A transfer's
// "×" stops it; Disconnect, logout, an account switch and the
// module going away stop all. Files come from the shell's chooser (module.chooseFiles): the
// page's list (`chosen`, also pasted or dropped paths) or the bar popup's choices, one per
// device (`popupChoices`), each sent from the row under its device, which shows its sends.
// The page and the popup each clear an ended transfer for themselves (pageCleared,
// popupCleared).
//
// RECEIVING — anyone sees that files arrived (the bus's IncomingFiles with Done, FilesWaiting):
// a notification per arrival, the count on the page and the entry's status line. The operator
// saves them as the user: a save transfer, each file its own run of
// TaildropTransferRules.saveFileScript, without a time limit and OUTSIDE the change lock (a
// stuck save never blocks Disconnect or the settings), one at a time unless "Fetch now"
// starts a waiting one at once. Progress from the script's own lines. A file's "×" leaves the
// file waiting in Tailscale's inbox; logout, an account switch and the module going away stop
// the saves (another account's inbox), Disconnect does not (the inbox is local). Files that
// wait while a save runs join its queue. Auto-save runs only for an arrival (and once at
// start-up or when switched on, when files wait); names it tried and left, and names the user
// skipped, are not tried again until the next arrival or a manual Save.
//
// PROGRESS NOTIFICATIONS (module API 1.33) — a transfer still running notifyAfterMs after it
// started gets one, its handle kept here (`_notes`), updated when what
// TaildropTransferRules.notification says changes and ended with the transfer (a stop of the
// client ends it "Stopped"). An ended one stays in the notification list after the transfer
// is cleared; all are closed when the client is destroyed (the module turned off, where the
// shell closes them too). How it shows is the setting
// mod.tailscale.taildropNotifications, read when the handle is made. On a stall its Skip (the
// stalled file's) calls what the file's "×" calls; dismissing it leaves the transfer going.
QtObject {
    id: root

    // ---- Set by the owner ----

    property var client: null
    // The default save folder ("" = the system's download folder: Api.system's, through the
    // client — TaildropRules.defaultFolder)
    property string defaultFolder: ""

    readonly property bool running: client !== null && client.running && client.cli === "present"
    readonly property var module: client?.module ?? null

    // ---- Settings (the module's: mod.tailscale.taildropFolder, …Conflict, …AutoSave) ----
    // As the profiles in effect have them (module.value); written where the shell writes from
    // outside a settings page (module.setValue). A value that is not usable reads as the default

    readonly property string _folderSetting: String(module?.value("taildropFolder") ?? "")
    readonly property string _conflictSetting: String(module?.value("taildropConflict") ?? "")
    readonly property bool _autoSaveValue: module?.value("taildropAutoSave") === true
    // The setting as the client goes by (a suite may set it alone, to run nothing by it)
    property bool _autoSaveSetting: _autoSaveValue
    readonly property string _systemDefault: TaildropRules.defaultFolder(String(client?.system?.downloadDirectory ?? ""), String(client?.system?.home ?? ""))
    readonly property string folder: TaildropRules.folderProblem(_folderSetting) === "" ? _folderSetting
        : (defaultFolder !== "" ? defaultFolder : _systemDefault)
    readonly property bool folderIsDefault: TaildropRules.folderProblem(_folderSetting) !== ""
    // A folder set that is not usable (TaildropRules.folderSettingNote): said under "Save to",
    // auto-save held
    readonly property string folderSettingNote: TaildropRules.folderSettingNote(_folderSetting, folder)
    readonly property string conflict: TaildropRules.conflictPolicies.includes(_conflictSetting) ? _conflictSetting : TaildropRules.defaultConflict
    // Auto-save as set, while Taildrop is on (off keeps the setting for when it is on again),
    // files can be saved without a prompt (the operator, curl: a settings row or a profile may
    // set it for anyone) and the folder set is usable
    readonly property bool autoSave: _autoSaveSetting && off.autoSave && canSave && folderSettingNote === ""
    // Saving by itself never replaces a file: any device allowed to send could replace
    // same-named files in the folder
    readonly property string autoConflict: conflict === "overwrite" ? "rename" : conflict

    function setFolder(path) {
        const clean = TaildropRules.cleanFolder(path);
        if (TaildropRules.folderProblem(clean) !== "")
            return false;
        return module?.setValue("taildropFolder", clean) === "";
    }

    function resetFolder() {
        return module?.setValue("taildropFolder", "") === "";
    }

    function setConflict(policy) {
        if (!TaildropRules.conflictPolicies.includes(policy))
            return false;
        return module?.setValue("taildropConflict", policy) === "";
    }

    // Only while files can be saved without a prompt (the operator) and Taildrop is on
    function setAutoSave(on) {
        if (!enabled)
            return false;
        return module?.setValue("taildropAutoSave", on === true && canSave) === "";
    }

    // Another folder (set here, or another profile's): the names auto-save left are tried
    // there again
    onFolderChanged: _autoTried = []
    // Auto-save switched on (here, or by a profile coming into effect): the files waiting now
    // are saved, but those held since Taildrop came on again
    on_AutoSaveValueChanged: {
        if (_autoSaveValue && enabled && running && canSave)
            _requestAutoSave();
    }
    // The folder set fixed while auto-save waited for it: the files waiting are saved
    onFolderSettingNoteChanged: {
        if (folderSettingNote === "" && _autoSaveSetting && enabled && running && canSave)
            _requestAutoSave();
    }

    // ---- On or off on this computer ----

    // The module setting mod.tailscale.taildrop (global, on by default). Off is the module's
    // own: Tailscale still accepts files sent here and keeps them in its inbox. While off
    // nothing is sent (the page, the popup and IPC refused, no send file starts, "Send now"
    // refused), an arrival makes no notification and auto-save does not run, and no new
    // progress notification is made; files running when it goes off finish (their "×"
    // stays), and saving by hand still works.
    // What off means for each view: TaildropRules.offState
    readonly property bool enabled: module?.value("taildrop") !== false
    readonly property var off: TaildropRules.offState(enabled, waitingCount)

    // The heading's switch → "" when written, else why not (the shell's answer)
    function setEnabled(on) {
        return module?.setValue("taildrop", on === true) ?? "no module";
    }

    // Off: every send file not yet started is cancelled (TaildropTransferRules.offStop: the
    // running ones finish), the page's files and the popup's choices go with the send part.
    // On again: the files that came while off are announced once (one arrival notification,
    // with Save) and are not saved by themselves (`_heldNames`) — auto-save, as it was set,
    // goes on with the files that arrive after that
    onEnabledChanged: {
        _announcePending = false;
        if (!enabled) {
            _dropPopupChoices();
            clearPaths();
            transfers = TaildropTransferRules.kept(TaildropTransferRules.offStop(transfers));
            _pump();
        } else if (canSave) {
            _announcePending = true;
            refreshWaiting();
        } else if (busWaiting) {
            _notifyArrival([], false);
        }
    }
    // The waiting files to announce at the next listing (Taildrop just turned on again)
    property bool _announcePending: false
    // The names waiting when Taildrop came on again: never saved by auto-save, until a manual
    // Save (kept to the names that still wait)
    property var _heldNames: []

    // ---- Who ----

    // Taildrop needs the operator (or root): the LocalAPI's write access
    readonly property bool isOperator: client?.canChange === true
    readonly property bool canSend: isOperator
    readonly property bool canSave: isOperator && (client?.curlPath ?? "") !== ""

    // ---- Receiving ----

    property bool busWaiting: false
    property var waiting: []
    property bool waitingKnown: false
    readonly property int waitingCount: waitingKnown ? waiting.length : -1
    property var incoming: []
    // The saves' results, newest first ([{ outcome, name, savedAs, path, kept, reason }])
    property var saved: []
    property string saveError: ""
    // Arrival notifications made (for the suites: { names, actions })
    property var notices: []
    property var _seen: []
    readonly property string statusText: TaildropRules.waitingText(waitingCount, busWaiting)

    property bool _listing: false
    property bool _listAgain: false
    // Auto-save: one request pending (run when the listing is read and no change runs), the
    // Tailscale names it tried and left, whether the start-up check was made
    property bool _autoPending: false
    property var _autoTried: []
    property bool _autoStartChecked: false
    // Counters, for the suites
    property int autoRuns: 0
    // While the account changes (TaildropTransferRules.accountOperations) the waiting list is
    // not read and nothing is saved; `_accountEpoch` moves at its start and end, so a listing
    // started before either is dropped
    property bool _accountChanging: false
    property int _accountEpoch: 0
    // How long a saved file's removal from the inbox may take (seconds; the suites shorten it)
    property int deleteSeconds: TaildropTransferRules.deleteLimitSeconds

    // ---- Sending ----

    readonly property var targets: TaildropRules.targets(client?.devices ?? [])
    // The page's choice of devices (its pills); a device gone or unavailable drops out
    // (TaildropTransferRules.pickedTargets). Its Send, label and devices — or the "×" that
    // stops the page's sends while they run: `sendButton`
    property var targetIds: []
    onTargetsChanged: _keepTargets()
    onTargetIdsChanged: _keepTargets()
    readonly property var sendButton: TaildropTransferRules.sendButton(targets, targetIds, chosen.length, transfers)
    property var chosen: []
    property var inputProblems: []
    // The transfers, newest first (TaildropTransferRules: a transfer and its files). A send:
    // { id, kind: "send", targetId, targetName, targetArgument, origin: "page" | "popup" | "ipc",
    //   checking (the user-side check runs), message (why it stopped or failed as a whole),
    //   pageCleared, popupCleared, files [{ name, path, size, bytes, state, progressAt, token,
    //   forced, reason, problem (refused by the check), busId, runStartedAt }] }
    // A save: { id, kind: "save", origin, message, pageCleared, popupCleared, files [{ name (as
    //   Tailscale has it), escaped, saveAs, size, bytes, state, progressAt, token, forced,
    //   reason, savedAs, policy, folder, automatic, endedAt }] }
    property var transfers: []
    // Some send is being checked or runs; some save runs
    readonly property bool sending: transfers.some(transfer => transfer.kind === "send" && _running(transfer))
    readonly property bool saving: transfers.some(transfer => transfer.kind === "save" && _running(transfer))
    // Why the last send request was not taken (no operator, no device, offline, no files);
    // "" once one is
    property string sendError: ""
    // A running file with no progress for this long says so (and offers its "×"); nothing is
    // stopped by time
    property int stallMs: TaildropTransferRules.stallMs
    // Files running at once across all devices
    property int maxParallel: TaildropTransferRules.maxParallel
    // The time the views judge a stall by, moved by _clock while a file runs
    property real now: Date.now()
    // Whether a send's progress can be read now: the event stream is up (none without curl).
    // While it is not, no send file reads as stalled (TaildropTransferRules.progressReadable;
    // a save's progress is its own script's)
    readonly property bool progressKnown: client?.streamUp === true
    // A running transfer gets its progress notification this long after it started
    property int notifyAfterMs: TaildropTransferRules.notifyAfterMs
    // The progress notifications, by transfer id: { handle (module.notify's, null when none
    // was made), last (the rule's last answer), dismissed (the user closed it) }
    property var _notes: ({})
    // The client is being destroyed: no notification is made or updated any more
    property bool _ending: false
    // Handles of ended transfers gone from the list: left in the notification list, closed
    // with the client (the newest maxEndedKept * 2 kept; the shell closes the rest at module stop)
    property var _endedHandles: []
    property int _transferSerial: 0
    property int _fileToken: 0
    // The runner's handle per running file ({ <file key>: { token, handle } }; not shown)
    property var _runs: ({})
    // The bus's OutgoingFiles entries, merged by id (TaildropTransferRules.mergeOutgoing)
    property var _outgoing: []
    // The bar popup's choices: the files picked for each device there, waiting for its Send
    // ({ <device id>: paths }; TaildropRules.popupRow says what the row under a device shows),
    // and a note per device when its chooser could not open (TaildropRules.chooserNote)
    property var popupChoices: ({})
    property var popupNotes: ({})
    // The device ids the popup keeps in its list past its cap
    readonly property var popupKept: TaildropRules.popupKept(popupChoices, popupNotes, TaildropTransferRules.popupTargets(transfers))
    // The page's note for the received-files folder's chooser
    property string folderNote: ""
    // The chooser this client asked for and the shell opened (one for the whole shell), null
    // none. While it is open a new ask does not replace it: the answer stays the user's.
    // `_chooserEpoch` moves when the client stops: an answer to an ask made before is dropped.
    property var _chooser: null
    property int _chooserEpoch: 0

    readonly property var _busyAnswer: ({ paths: [], cancelled: false, blocked: "busy", error: "" })

    // Asks the shell's chooser (module API 1.17), then done(result) with the answer — only
    // while the client still runs. Its own chooser still open: not asked again, done() gets
    // "busy" at once (→ false)
    function _choose(options, done) {
        if (!running || module === null)
            return false;
        if (_chooser !== null && _chooser.open === true) {
            done(_busyAnswer);
            return false;
        }
        const epoch = _chooserEpoch;
        let handle = null;
        handle = module.chooseFiles(Object.assign({ startDirectory: String(client?.system?.home ?? "") }, options), result => {
            if (epoch !== _chooserEpoch)
                return;
            if (handle !== null && _chooser === handle)
                _chooser = null;
            if (running)
                done(result);
        });
        // Refused at once (busy, locked, an error): its answer still comes, for the note
        if (handle?.open === true)
            _chooser = handle;
        return true;
    }

    function _setPopupNote(id, text) {
        const next = Object.assign({}, popupNotes);
        if (text === "")
            delete next[id];
        else
            next[id] = text;
        popupNotes = next;
    }

    function _setPopupPaths(id, paths) {
        const next = Object.assign({}, popupChoices);
        if (paths.length === 0)
            delete next[id];
        else
            next[id] = paths;
        popupChoices = next;
    }

    // The popup's "Send file…": the files for this device, kept for its row's Send (beside
    // other devices' choices, and beside a send to it that runs: the next one queues behind
    // it). Nothing chosen: the choice it had stays; why nothing opened shows under the device
    function chooseForPopup(deviceId) {
        const id = String(deviceId ?? "");
        if (id === "" || !running || !enabled)
            return false;
        _setPopupNote(id, "");
        return _choose({ mode: "openMany", title: "Files to send" }, result => {
            _setPopupNote(id, TaildropRules.chooserNote(result));
            const paths = TaildropRules.chosenPaths(result);
            if (paths.length > 0)
                _setPopupPaths(id, paths);
        });
    }

    // The popup row's "×" on a choice
    function dropChoice(deviceId) {
        _setPopupPaths(String(deviceId ?? ""), []);
    }

    // A picked file's "×" in the popup's files panel: that file out of the device's choice
    function dropChosenFile(deviceId, path) {
        const id = String(deviceId ?? "");
        _setPopupPaths(id, TaildropRules.popupPaths(popupChoices, id).filter(item => item !== String(path ?? "")));
    }

    // The note's "×" under a device
    function dropPopupNote(deviceId) {
        _setPopupNote(String(deviceId ?? ""), "");
    }

    function _dropPopupChoices() {
        popupChoices = {};
        popupNotes = {};
    }

    // The popup row's Send: the device's choice becomes a send (queued behind a send to the
    // same device, beside sends to others); the row then shows its progress and result. The
    // device's last result in the popup gives way to it (cleared there; the page keeps it)
    function sendChoice(deviceId) {
        const id = String(deviceId ?? "");
        const paths = TaildropRules.popupPaths(popupChoices, id);
        if (!running || paths.length === 0)
            return false;
        const request = { targetIds: [id], paths: paths.slice(), origin: "popup" };
        dropChoice(id);
        dismissPopupSend(id);
        return sendFiles(request);
    }

    // The popup row's "×" on a result: every ended send to the device cleared there only (the
    // page keeps showing them)
    function dismissPopupSend(deviceId) {
        const device = TaildropTransferRules.popupDevice(transfers, deviceId);
        for (const id of device?.clearIds ?? [])
            dismissTransfer(id, "popup");
    }

    // The choice pruned (TaildropTransferRules.keptTargets); written only when it changes
    function _keepTargets() {
        const kept = TaildropTransferRules.keptTargets(targets, targetIds, client?.operation ?? "");
        if (JSON.stringify(kept) !== JSON.stringify(targetIds))
            targetIds = kept;
    }

    // A pill on the page: the device added to the choice or taken out of it
    function toggleTarget(deviceId) {
        targetIds = TaildropTransferRules.toggleTarget(targets, targetIds, deviceId);
    }

    // The page's "Choose files…": the files chosen join the list
    function chooseFiles() {
        if (!enabled)
            return false;
        return _choose({ mode: "openMany", title: "Files to send" }, result => {
            const paths = TaildropRules.chosenPaths(result);
            if (paths.length > 0)
                addPaths(paths);
            const note = TaildropRules.chooserNote(result);
            if (note !== "")
                inputProblems = [{ text: "", problem: note }];
        });
    }

    // The page's "Choose…" for the folder received files are saved to
    function chooseFolder() {
        folderNote = "";
        return _choose({ mode: "folder", title: "Save received files to", startDirectory: folder }, result => {
            folderNote = TaildropRules.chooserNote(result);
            const path = TaildropRules.chosenFolder(result);
            if (path !== "")
                setFolder(path);
        });
    }

    function addPaths(input) {
        const parsed = TaildropRules.parsePaths(input);
        const next = chosen.slice();
        for (const path of parsed.paths)
            if (!next.includes(path) && next.length < TaildropRules.maxFiles)
                next.push(path);
        const dropped = parsed.paths.length - (next.length - chosen.length);
        inputProblems = parsed.problems.concat(dropped > 0 ? [{ text: "", problem: "at most " + TaildropRules.maxFiles + " files" }] : []);
        chosen = next;
        return parsed.paths.length;
    }

    function removePath(path) {
        chosen = chosen.filter(item => item !== path);
    }

    function clearPaths() {
        chosen = [];
        inputProblems = [];
    }

    function _running(transfer) {
        return transfer?.checking === true || TaildropTransferRules.transferState(transfer) === "running";
    }

    function _transfer(id) {
        return transfers.find(transfer => transfer.id === String(id ?? "")) ?? null;
    }

    // Replaces transfer `id` with changes(transfer) → its new object (the list stays newest
    // first; ended ones past TaildropTransferRules.maxEndedKept and ones no view shows go)
    function _change(id, changes) {
        const next = transfers.map(transfer => transfer.id === id ? Object.assign({}, transfer, changes(transfer)) : transfer);
        transfers = TaildropTransferRules.kept(next.filter(transfer => !TaildropTransferRules.cleared(transfer)));
    }

    function _changeFile(id, index, changes) {
        _change(id, transfer => ({ files: transfer.files.map((file, i) => i === index ? Object.assign({}, file, changes) : file) }));
    }

    // Sends files, as this user (the operator); never a prompt. `request` { targetIds, paths,
    // origin }: the popup's or IPC's; none: the page's `chosen` to the devices its Send names
    // (`sendButton.targetIds`). One transfer per device, the user-side check once for all of
    // them. → true when taken (sendError says why not)
    function sendFiles(request) {
        if (!running)
            return false;
        const origin = ["popup", "ipc"].includes(request?.origin) ? request.origin : "page";
        const wantedIds = (request ? (Array.isArray(request.targetIds) ? request.targetIds : []) : sendButton.targetIds).map(id => String(id ?? ""));
        const wanted = request ? (Array.isArray(request.paths) ? request.paths : []) : chosen;
        const refuse = message => {
            sendError = message;
            return false;
        };
        if (!off.canSend)
            return refuse("Taildrop is off");
        if (!canSend)
            return refuse("Needs the operator");
        const devices = wantedIds.filter((id, index) => id !== "" && wantedIds.indexOf(id) === index).map(id => targets.find(item => item.id === id) ?? null);
        if (devices.length === 0 || devices.some(device => device === null))
            return refuse("Choose a device");
        if (devices.some(device => !device.available))
            return refuse("Device is offline");
        if (wanted.length === 0)
            return refuse("Choose files");
        sendError = "";
        const paths = wanted.slice();
        const made = devices.map(device => ({
            id: "send-" + (++_transferSerial), kind: "send", targetId: device.id, targetName: device.name, targetArgument: device.argument,
            origin: origin, checking: true, message: "", pageCleared: false, popupCleared: false, startedAt: Date.now(),
            files: paths.map(path => ({ name: TaildropRules.baseName(path), path: path, size: -1, bytes: 0, state: "queued", progressAt: 0, token: 0,
                                        forced: false, reason: "", problem: "", busId: "", runStartedAt: 0, endedAt: 0 }))
        }));
        const ids = made.map(transfer => transfer.id);
        transfers = TaildropTransferRules.kept(made.slice().reverse().concat(transfers));
        // The page's files move into the transfer: a second click has nothing to send again.
        // Those the check refuses come back to the list
        if (!request)
            chosen = [];
        // Only for a clear message (the CLI opens the files itself, as this user)
        client._run(TaildropRules.checkArgv(paths), TaildropRules.checkLimitMs, result => {
            const checked = TaildropRules.parseCheck(result.stdout, paths);
            for (const id of ids) {
                // Cancelled or stopped meanwhile: its files already ended
                if (_transfer(id)?.checking !== true)
                    continue;
                _change(id, transfer => {
                    const files = transfer.files.map((file, index) => checked[index].ok ? Object.assign({}, file, { size: checked[index].size })
                        : Object.assign({}, file, { state: "failed", reason: checked[index].problem, problem: checked[index].problem }));
                    return { checking: false, files: files, message: files.some(file => file.problem === "") ? "" : "Nothing to send" };
                });
            }
            if (!request) {
                const back = paths.filter((path, index) => !checked[index].ok && !chosen.includes(path));
                chosen = chosen.concat(back).slice(0, TaildropRules.maxFiles);
            }
            _pump();
        });
        return true;
    }

    // Starts the files the scheduler says may start (TaildropTransferRules.schedule)
    function _pump() {
        if (running) {
            // Off: no send file starts (TaildropRules.offState). A send being checked goes to
            // the scheduler too: it holds its device's turn for the sends asked for after it
            const ready = transfers.filter(transfer => off.canSend || transfer.kind !== "send");
            for (const key of TaildropTransferRules.schedule(ready, maxParallel))
                _startFile(key);
        }
        _clock.running = transfers.some(transfer => transfer.files.some(file => TaildropTransferRules.isActive(file.state)));
    }

    // One file: a send's `tailscale file cp -- <path> <IPv4>:` or a save's script, as the user,
    // without a time limit, ending with the shell (a crashed or restarted shell leaves none)
    function _startFile(key) {
        const place = TaildropTransferRules.parseKey(key);
        const transfer = place ? _transfer(place.transferId) : null;
        const file = transfer?.files[place.index] ?? null;
        if (file === null || file.state !== "queued")
            return;
        if (transfer.kind === "save") {
            _startSave(transfer, place.index, key);
            return;
        }
        const token = ++_fileToken;
        const command = TailscaleRules.commandFor("fileCp", TaildropRules.sendCommandArgs([file.path], { argument: transfer.targetArgument }));
        if (!command.ok || client.tailscalePath === "") {
            _changeFile(transfer.id, place.index, { state: "failed", token: token, reason: TaildropTransferRules.notStarted, endedAt: Date.now() });
            Qt.callLater(root._pump);
            return;
        }
        const startedAt = Date.now();
        _changeFile(transfer.id, place.index, { state: "running", token: token, bytes: 0, progressAt: startedAt, runStartedAt: startedAt, busId: "" });
        const handle = client._run(client._tailscaleArgv(command), 0, result => _fileEnded(transfer.id, place.index, token, result), null, { endWithShell: true });
        _runs[key] = { token: token, handle: handle };
        _applyProgress();
    }

    function _fileEnded(id, index, token, result) {
        const key = TaildropTransferRules.fileKey(id, index);
        if (_runs[key]?.token === token)
            delete _runs[key];
        _applyProgress();
        const transfer = _transfer(id);
        const file = transfer?.files[index] ?? null;
        if (!TaildropTransferRules.answerCounts(file, token, result.ok ? "sent" : "failed"))
            return;
        if (result.ok) {
            _changeFile(id, index, { state: "sent", bytes: Math.max(0, file.size), endedAt: Date.now() });
        } else {
            _changeFile(id, index, { state: "failed", reason: TaildropTransferRules.sendReason(result), endedAt: Date.now() });
        }
        _pump();
    }

    // Stops a file's process (TERM, KILL 5 s later: the runner's cancel) — this user's own
    function _kill(id, index) {
        const key = TaildropTransferRules.fileKey(id, index);
        _runs[key]?.handle?.cancel();
        delete _runs[key];
    }

    // Ends every file of a transfer not ended yet as `state` (cancelled), with `message`
    function _endTransfer(id, state, message) {
        const transfer = _transfer(id);
        if (transfer === null || !_running(transfer))
            return false;
        transfer.files.forEach((file, index) => {
            if (TaildropTransferRules.isActive(file.state))
                _kill(id, index);
        });
        _change(id, current => ({ checking: false, message: message,
                                  files: current.files.map(file => TaildropTransferRules.isEnded(file.state) ? file
                                      : Object.assign({}, file, { state: state, endedAt: TaildropTransferRules.isActive(file.state) ? Date.now() : 0 })) }));
        return true;
    }

    // ---- What the views and IPC do (transfer ids and file indices) ----

    // A file's "×" (a notification's Skip): the file's process stopped (or a queued file never
    // starts); the next one starts
    function skipFile(transferId, index) {
        const transfer = _transfer(transferId);
        const file = transfer?.files[index] ?? null;
        if (file === null || !(file.state === "queued" || TaildropTransferRules.isActive(file.state)))
            return false;
        _kill(transfer.id, index);
        _changeFile(transfer.id, index, { state: "skipped", endedAt: TaildropTransferRules.isActive(file.state) ? Date.now() : 0 });
        // A save: a file stopped before its rename stays waiting in the inbox (the script
        // removes its staging copy); one stopped after it is in the folder already, and its
        // inbox copy is removed or kept as the script got to it. Auto-save leaves the name
        // until the next arrival or a manual Save
        if (transfer.kind === "save") {
            _autoTried = _autoTried.concat([file.name]);
            refreshWaiting();
        }
        _pump();
        return true;
    }

    // "Send now" / "Fetch now" on a waiting file: it starts at once beside what runs, past
    // the limits (TaildropTransferRules.schedule's `forced`) — only where fileOffers offers it
    // available (not while a file of its name goes to that device)
    function nowFile(transferId, index) {
        const key = TaildropTransferRules.fileKey(String(transferId ?? ""), index);
        if (!off.canSend && _transfer(transferId)?.kind === "send")
            return false;
        const offers = TaildropTransferRules.fileOffers(transfers.filter(transfer => transfer.checking !== true), key);
        if (!offers.some(offer => offer.action === "now" && offer.available))
            return false;
        _changeFile(String(transferId), index, { forced: true });
        _pump();
        return true;
    }

    // A transfer's "×": every file not ended stops (a save's stay waiting, left alone by
    // auto-save as after Skip)
    function cancelTransfer(transferId) {
        const transfer = _transfer(transferId);
        const open = transfer?.kind === "save" ? transfer.files.filter(file => !TaildropTransferRules.isEnded(file.state)).map(file => file.name) : [];
        const stopped = _endTransfer(String(transferId ?? ""), "cancelled", "");
        if (stopped && open.length > 0) {
            _autoTried = _autoTried.concat(open);
            refreshWaiting();
        }
        _pump();
        return stopped;
    }

    // Cancel every running send (`origin` given: only the sends that view started, as the
    // page's Cancel) → true when one was running
    function cancelSend(origin) {
        return _stopSends("", origin);
    }

    function _stopSends(message, origin) {
        return _stopTransfers("send", message, origin);
    }

    // Every running transfer of `kind` ("send", "save"; `origin` given: only the ones that view
    // started) cancelled with `message` → true when one was running
    function _stopTransfers(kind, message, origin) {
        let stopped = false;
        for (const transfer of transfers.slice())
            if (transfer.kind === kind && (origin === undefined || transfer.origin === origin))
                stopped = _endTransfer(transfer.id, "cancelled", message) || stopped;
        _pump();
        return stopped;
    }

    // A view's "×" or Clear on an ended transfer: gone from that view ("page", the default, or
    // "popup") only; once no view shows it, gone
    function dismissTransfer(transferId, view) {
        const transfer = _transfer(transferId);
        if (transfer === null || _running(transfer))
            return false;
        _change(transfer.id, () => view === "popup" ? { popupCleared: true } : { pageCleared: true });
        return true;
    }

    // The bus's progress for the running send files: bytes, size, and when they last grew.
    // Which entry is whose: TaildropTransferRules.assignBus (an ended file takes its own
    // entry too, so that the next run of its name never does)
    function _applyProgress() {
        const assigned = TaildropTransferRules.assignBus(_outgoing, transfers);
        const at = Date.now();
        let changed = false;
        const next = transfers.map(transfer => {
            if (transfer.kind !== "send")
                return transfer;
            let touched = false;
            const files = transfer.files.map((file, index) => {
                const key = TaildropTransferRules.fileKey(transfer.id, index);
                const busId = file.busId !== "" ? file.busId : (assigned[key] ?? "");
                if (busId === "")
                    return file;
                if (!TaildropTransferRules.isActive(file.state)) {
                    if (busId === file.busId)
                        return file;
                    touched = true;
                    return Object.assign({}, file, { busId: busId });
                }
                const entry = _outgoing.find(item => item.id === busId) ?? null;
                if (entry === null)
                    return file;
                const size = entry.size > 0 ? entry.size : file.size;
                const moved = TaildropTransferRules.progressed(file, entry.finished && entry.succeeded ? size : entry.sent, at);
                if (busId === file.busId && size === file.size && moved.bytes === file.bytes && moved.progressAt === file.progressAt)
                    return file;
                touched = true;
                return Object.assign({}, file, { busId: busId, size: size, bytes: moved.bytes, progressAt: moved.progressAt });
            });
            changed = changed || touched;
            return touched ? Object.assign({}, transfer, { files: files }) : transfer;
        });
        if (changed)
            transfers = next;
    }

    // Progress readable again (the event stream back): the running sends' time without
    // progress counts from now — nothing was seen while it was down
    onProgressKnownChanged: {
        if (!progressKnown)
            return;
        const at = Date.now();
        transfers = transfers.map(transfer => transfer.kind !== "send" ? transfer : Object.assign({}, transfer, {
            files: transfer.files.map(file => TaildropTransferRules.isActive(file.state) ? Object.assign({}, file, { progressAt: at }) : file)
        }));
    }

    // The clock the stall line reads; runs while a file runs
    property Timer _clock: Timer {
        interval: Math.max(200, Math.min(5000, Math.floor(root.stallMs / 4)))
        repeat: true
        onTriggered: root.now = Date.now()
        onRunningChanged: root.now = Date.now()
    }

    // Disconnecting, logging out or switching accounts ends every send; logging out or
    // switching accounts every save too (the inbox is the account's; a Disconnect leaves it)
    property Connections _operations: Connections {
        target: root.client
        function onOperationChanged() {
            if (["disconnect", "logout", "account", "login", "addAccount"].includes(root.client.operation))
                root._stopSends("Stopped: disconnected");
            // The page's devices and the popup's choices name another account's devices: both
            // dropped (the page's by keptTargets); the inbox is another's: the saves stop at
            // once (before the change's own command starts) and the waiting list is forgotten,
            // read again when the change is over
            root._keepTargets();
            if (TaildropTransferRules.accountOperations.includes(root.client.operation)) {
                root._dropPopupChoices();
                root._accountChanging = true;
                root._accountEpoch++;
                root._stopTransfers("save", "Stopped: account changed");
                root.waitingKnown = false;
                root.waiting = [];
            } else if (root._accountChanging) {
                root._accountChanging = false;
                root._accountEpoch++;
                root.refreshWaiting();
            }
        }
    }

    // ---- Progress notifications ----

    onTransfersChanged: _notifyTransfers()
    onNowChanged: _notifyTransfers()

    // Each transfer's notification brought up to what the rule says now: made when it first
    // says so (only while the client runs), updated only when its content changes (or a status
    // change is announced). A transfer gone from the list: its handle let go, left open when
    // the transfer had ended (its result stays in the notification list), closed otherwise
    function _notifyTransfers() {
        if (_ending)
            return;
        const at = Date.now();
        const notes = Object.assign({}, _notes);
        let changed = false;
        let nextDue = 0;
        for (const id of Object.keys(notes)) {
            if (_transfer(id) === null) {
                const handle = notes[id].handle;
                if (handle !== null && notes[id].last?.state === "running")
                    handle.close();
                else if (handle !== null)
                    _endedHandles = _endedHandles.concat([handle]).slice(-2 * TaildropTransferRules.maxEndedKept);
                delete notes[id];
                changed = true;
            }
        }
        for (const transfer of transfers) {
            const note = notes[transfer.id] ?? null;
            if (note?.dismissed === true)
                continue;
            const answer = TaildropTransferRules.notification(transfer, at, note?.mode ?? "", {
                previous: note?.last ?? null, stallMs: stallMs,
                progressKnown: progressKnown, notifyAfterMs: notifyAfterMs });
            if (!answer.wanted) {
                if (running && _running(transfer)) {
                    const due = Number(transfer.startedAt ?? at) + notifyAfterMs;
                    nextDue = nextDue === 0 ? due : Math.min(nextDue, due);
                }
                continue;
            }
            if (note === null) {
                // Off: no new notification (the ones made go on)
                if (!running || !enabled)
                    continue;
                notes[transfer.id] = _showNote(transfer.id, answer);
                changed = true;
            } else if (note.handle !== null && (answer.announce || _noteContent(answer) !== _noteContent(note.last))) {
                note.handle.update({ summary: answer.summary, body: answer.body, progress: answer.progress, state: answer.state,
                                     actions: _noteActions(transfer.id, answer), announce: answer.announce });
                notes[transfer.id] = Object.assign({}, note, { last: answer });
                changed = true;
            }
        }
        if (changed)
            _notes = notes;
        if (nextDue > 0) {
            _noteTimer.interval = Math.max(10, nextDue - at);
            _noteTimer.restart();
        } else {
            _noteTimer.stop();
        }
    }

    // The setting, read where a handle is made: a change applies to transfers that start after it
    function _notificationMode() {
        return TaildropTransferRules.notificationMode(module?.value("taildropNotifications"));
    }

    function _showNote(transferId, answer) {
        const mode = _notificationMode();
        const handle = module?.notify(answer.summary, {
            body: answer.body, format: "plain", progress: answer.progress, toast: TaildropTransferRules.notificationToast(mode),
            actions: _noteActions(transferId, answer),
            onDismissed: () => root._noteDismissed(transferId)
        }) ?? null;
        return { handle: handle, last: answer, mode: mode, dismissed: false };
    }

    // What the notification shows, as one text to compare (announce aside)
    function _noteContent(answer) {
        return JSON.stringify([answer?.summary, answer?.body, answer?.progress, answer?.state,
                               (answer?.actions ?? []).map(action => [action.action, action.label, action.key])]);
    }

    // The rule's actions as Notifier's: each calls what the page's button of that action calls
    function _noteActions(transferId, answer) {
        return answer.actions.map(action => ({ id: action.action, label: action.label,
                                               onTriggered: () => root._noteAction(action.action, action.key) }));
    }

    function _noteAction(action, key) {
        const place = TaildropTransferRules.parseKey(key);
        if (place === null || !running)
            return false;
        return action === "skip" ? skipFile(place.transferId, place.index) : false;
    }

    // The user closed it: the transfer goes on, nothing more is sent to it
    function _noteDismissed(transferId) {
        const note = _notes[transferId];
        if (!note)
            return;
        const notes = Object.assign({}, _notes);
        notes[transferId] = Object.assign({}, note, { dismissed: true, handle: null });
        _notes = notes;
    }

    function _closeNotes() {
        for (const id of Object.keys(_notes))
            _notes[id].handle?.close();
        for (const handle of _endedHandles)
            handle.close();
        _notes = {};
        _endedHandles = [];
        _noteTimer.stop();
    }

    // Wakes the rule when the oldest transfer without a notification reaches notifyAfterMs
    property Timer _noteTimer: Timer {
        repeat: false
        onTriggered: root._notifyTransfers()
    }

    // ---- The bus ----

    function _onBus(object) {
        const files = TaildropRules.notifyFiles(object);
        const wasWaiting = busWaiting;
        if (files.waiting === true)
            busWaiting = true;
        else if (!files.initial)
            busWaiting = false;
        if (files.outgoing !== null) {
            _outgoing = TaildropTransferRules.mergeOutgoing(_outgoing, files.outgoing);
            _applyProgress();
        }
        let arrivedAny = false;
        if (files.incoming !== null) {
            incoming = files.incoming.filter(item => !item.done).map(item => ({ name: TaildropRules.displayName(item.name), size: item.size, received: item.received }));
            const found = TaildropRules.arrivals(_seen, files.incoming);
            _seen = found.seen;
            if (found.arrived.length > 0) {
                arrivedAny = true;
                _arrived(found.arrived.map(item => item.name));
            }
        }
        if (arrivedAny || busWaiting !== wasWaiting)
            refreshWaiting();
    }

    // A notification per arrival batch: the names (other people's) as plain text (module API
    // 1.12, format "plain": never read as markup), one per line (a plain body keeps its line
    // breaks, module API 1.28)
    function _arrived(names) {
        // Off: nothing said, nothing saved by itself, the names left alone stay so (the count
        // still follows)
        if (!off.notifyArrivals)
            return;
        // A new arrival: everything may be tried again
        _autoTried = [];
        _notifyArrival(names, canSave && !autoSave);
        if (autoSave && canSave)
            _requestAutoSave();
    }

    // The notification (`names` none: the count is not known); `offerSave` its Save
    function _notifyArrival(names, offerSave) {
        const offers = offerSave ? TaildropTransferRules.saveOffers(autoSave, 1, client?.operation ?? "", enabled) : [];
        const actions = offers.map(offer => ({ id: offer.action, label: offer.label, onTriggered: () => root.saveBy(offer.action, "user", true) }));
        notices = notices.concat([{ names: names, actions: actions.map(action => action.id) }]).slice(-20);
        module?.notify(names.length === 0 ? "Files received" : names.length === 1 ? "File received" : names.length + " files received", {
            body: names.map(name => String(name)).join("\n"),
            actions: actions,
            format: "plain"
        });
    }

    // ---- The waiting list (operator only: GET files/, which lists and changes nothing) ----

    function refreshWaiting() {
        if (!running || !canSave) {
            waitingKnown = false;
            waiting = [];
            return;
        }
        // Another account's inbox may answer: read once the change is over
        if (_accountChanging) {
            waitingKnown = false;
            waiting = [];
            return;
        }
        if (_listing) {
            _listAgain = true;
            return;
        }
        _listing = true;
        const epoch = _accountEpoch;
        // Not answered when the client stopped meanwhile (onRunningChanged resets `_listing`)
        client._run(TaildropRules.listArgv(client.curlPath, client.socketPath), client._limitMs("read"), result => {
            _listing = false;
            // Asked again meanwhile (a save placed or skipped a file), or the account changed
            // since it started: this answer may be from before that — the next one counts
            if (_listAgain || epoch !== _accountEpoch) {
                _listAgain = false;
                refreshWaiting();
                return;
            }
            const parsed = result.ok ? TaildropRules.parseWaiting(result.stdout) : { ok: false, files: [] };
            waitingKnown = parsed.ok;
            waiting = parsed.files;
            if (parsed.ok) {
                const names = parsed.files.map(file => file.name);
                _heldNames = _heldNames.filter(name => names.includes(name));
                // Taildrop on again: what came while off, announced once and held from auto-save
                if (_announcePending && enabled) {
                    _announcePending = false;
                    _heldNames = names;
                    if (parsed.files.length > 0)
                        _notifyArrival(parsed.files.map(file => file.shown ?? file.name), true);
                }
            }
            // Once at start-up: files that waited before
            if (parsed.ok && !_autoStartChecked) {
                _autoStartChecked = true;
                if (autoSave && parsed.files.length > 0)
                    _autoPending = true;
            }
            // Consumes a pending request (made by an arrival); never makes one
            _runPendingAutoSave();
        });
    }

    // A request is run on a fresh listing (the arrival's file may not be in the last one)
    function _requestAutoSave() {
        _autoPending = true;
        refreshWaiting();
    }

    // Runs the pending auto-save on a fresh listing (a save running meanwhile takes the new
    // files into its queue)
    function _runPendingAutoSave() {
        if (!_autoPending || !autoSave || !canSave || !waitingKnown || _listing)
            return;
        _autoPending = false;
        const files = waiting.filter(file => !_autoTried.includes(file.name) && !_heldNames.includes(file.name));
        if (files.length > 0)
            _save(files, autoConflict, true, "auto");
    }

    // Saves every waiting file into `folder` (the operator, as the user, no prompt). A save
    // running already takes the files it does not hold yet into its queue
    function save(origin) {
        saveError = "";
        if (!running)
            return false;
        if (!canSave) {
            saveError = isOperator ? "Needs curl" : "Needs the operator";
            return false;
        }
        const offer = TaildropTransferRules.saveOffer(1, client.operation);
        if (!offer.available) {
            saveError = offer.reason;
            return false;
        }
        if (!waitingKnown || waiting.length === 0) {
            saveError = waitingKnown ? "Nothing waiting" : "Not read yet";
            refreshWaiting();
            return false;
        }
        // A manual Save: everything may be tried again
        _autoTried = [];
        _heldNames = [];
        return _save(waiting, conflict, false, origin === "ipc" ? "ipc" : "page");
    }

    // "Save in…": the folder chooser, then the files waiting when it was asked (all waiting
    // then, when the list was not read yet) saved into the folder chosen, for this save alone
    // (the setting stays). Offered as saveOffers says. A cancelled chooser saves nothing; a
    // lock, another chooser open or an error saves nothing and says so (saveError); an answer
    // after the account changed (or the client stopped: _choose) is dropped. `offered` true:
    // pressed on a button offered when its place was built (saveInOffer)
    function saveIn(origin, offered) {
        saveError = "";
        if (!running)
            return false;
        if (!canSave) {
            saveError = isOperator ? "Needs curl" : "Needs the operator";
            return false;
        }
        const offer = TaildropTransferRules.saveInOffer(autoSave, client.operation, enabled, offered === true);
        if (!offer.available) {
            saveError = offer.reason;
            return false;
        }
        // Only what is listed now: a folder is never chosen for nothing, and files arriving
        // while the chooser is open are not swept in
        if (!waitingKnown || waiting.length === 0) {
            saveError = waitingKnown ? "Nothing waiting" : "Not read yet";
            refreshWaiting();
            return false;
        }
        const epoch = _accountEpoch;
        const batch = waiting.map(file => file.name);
        return _choose({ mode: "folder", title: "Save received files in", startDirectory: folder }, result => {
            if (epoch !== _accountEpoch || _accountChanging)
                return;
            const choice = TaildropRules.saveInChoice(result);
            saveError = choice.note;
            if (choice.folder === "")
                return;
            if (!waitingKnown) {
                saveError = "Not read yet";
                refreshWaiting();
                return;
            }
            const files = waiting.filter(file => batch.includes(file.name));
            if (files.length === 0) {
                saveError = "Nothing waiting";
                return;
            }
            _autoTried = [];
            _heldNames = [];
            _save(files, conflict, false, origin === "ipc" ? "ipc" : "page", choice.folder);
        });
    }

    // A save button's action (saveOffers) → save or saveIn (`offered`: see saveIn)
    function saveBy(action, origin, offered) {
        return action === "saveIn" ? saveIn(origin, offered) : save(origin);
    }

    // The names a save holds now (queued or running)
    function _savingNames() {
        const names = [];
        for (const transfer of transfers)
            if (transfer.kind === "save")
                for (const file of transfer.files)
                    if (file.state === "queued" || TaildropTransferRules.isActive(file.state))
                        names.push(file.name);
        return names;
    }

    // Queues `files` (waiting-list entries) under `policy` into the running save, else a new
    // one, each to be saved into `target` (the settings' folder unless given). What the folder
    // or curl make impossible is refused here, once for all of them
    function _save(files, policy, automatic, origin, target) {
        const into = target === undefined ? folder : target;
        // Not while the account changes: `files` may be the last account's (auto-save waits
        // for the listing that follows the change)
        const offer = TaildropTransferRules.saveOffer(1, client.operation);
        if (_accountChanging || !offer.available) {
            saveError = offer.reason || "Account is changing";
            if (automatic)
                _autoPending = true;
            return false;
        }
        const check = TaildropTransferRules.saveFileArgv({ curl: client.curlPath, socket: client.socketPath, policy: policy, folder: into,
                                                          file: { escaped: "x", saveAs: "x" } });
        if (!check.ok) {
            saveError = check.error;
            if (automatic)
                _autoTried = _autoTried.concat(files.map(file => file.name));
            return false;
        }
        const held = _savingNames();
        const fresh = files.filter(file => !held.includes(file.name));
        if (fresh.length === 0)
            return true;
        if (automatic)
            autoRuns++;
        const queued = fresh.map(file => ({ name: file.name, escaped: file.escaped, saveAs: file.saveAs, size: Math.max(-1, Number(file.size ?? -1)), bytes: 0,
                                            state: "queued", progressAt: 0, token: 0, forced: false, reason: "", savedAs: "",
                                            policy: policy, folder: into, automatic: automatic, endedAt: 0 }));
        const open = transfers.find(transfer => transfer.kind === "save" && _running(transfer)) ?? null;
        if (open !== null) {
            _change(open.id, transfer => ({ files: transfer.files.concat(queued) }));
        } else {
            const made = { id: "save-" + (++_transferSerial), kind: "save", targetId: "", targetName: "", origin: origin, message: "",
                           pageCleared: false, popupCleared: false, startedAt: Date.now(), files: queued };
            transfers = TaildropTransferRules.kept([made].concat(transfers));
        }
        _pump();
        return true;
    }

    // One waiting file: the save script as the user, without a time limit, ending with the
    // shell. Its lines come as they are written: progress moves the file, the outcome ends it
    // at once (so a Skip that comes after it changes nothing). They still come after a stop
    // (Skip, Cancel, logout): the script reports a rename it made, and that "saved" wins over
    // the stop (TaildropTransferRules.answerCounts); any other late line is dropped there
    function _startSave(transfer, index, key) {
        const file = transfer.files[index];
        const token = ++_fileToken;
        const prepared = TaildropTransferRules.saveFileArgv({ curl: client.curlPath, socket: client.socketPath, policy: file.policy, folder: file.folder, file: file,
                                                              deleteSeconds: deleteSeconds });
        if (!prepared.ok) {
            _changeFile(transfer.id, index, { state: "failed", token: token, reason: prepared.error, endedAt: Date.now() });
            if (file.automatic)
                _autoTried = _autoTried.concat([file.name]);
            Qt.callLater(root._pump);
            return;
        }
        const startedAt = Date.now();
        _changeFile(transfer.id, index, { state: "running", token: token, bytes: 0, progressAt: startedAt });
        const id = transfer.id;
        const handle = client._run(prepared.argv, 0, result => _saveEnded(id, index, token, result), text => {
            const line = TaildropTransferRules.parseSaveLine(text, file.folder);
            if (line?.kind === "progress")
                _saveProgress(id, index, token, line.bytes);
            else if (line?.kind === "outcome")
                _saveOutcome(id, index, token, line);
            else if (line?.kind === "error")
                _saveFolderError(id, index, token, line.error);
        }, { endWithShell: true, outputAfterCancel: true });
        _runs[key] = { token: token, handle: handle };
    }

    function _saveFile(id, index) {
        return _transfer(id)?.files[index] ?? null;
    }

    function _saveProgress(id, index, token, bytes) {
        const file = _saveFile(id, index);
        if (file === null || file.token !== token || !TaildropTransferRules.isActive(file.state))
            return;
        const moved = TaildropTransferRules.progressed(file, bytes, Date.now());
        if (moved.bytes !== file.bytes || moved.progressAt !== file.progressAt)
            _changeFile(id, index, moved);
    }

    // The script's last line: saved, left waiting (the name taken under "Leave waiting"), or
    // failed and why
    function _saveOutcome(id, index, token, line) {
        const file = _saveFile(id, index);
        if (!TaildropTransferRules.answerCounts(file, token, line.state))
            return;
        _changeFile(id, index, { state: line.state, savedAs: line.savedAs, reason: line.reason, endedAt: Date.now(),
                                 bytes: line.state === "saved" ? Math.max(file.bytes, file.size) : file.bytes });
        // Gone from the inbox: not offered again before the next listing comes
        if (line.state === "saved" && !line.kept)
            waiting = waiting.filter(item => item.name !== file.name);
        if (file.automatic && line.state !== "saved")
            _autoTried = _autoTried.concat([file.name]);
        _addSaved([{ outcome: line.state, name: TaildropRules.displayName(file.name), savedAs: line.savedAs, path: line.path, kept: line.kept, reason: line.reason }]);
        refreshWaiting();
        _pump();
    }

    // The folder cannot be saved to: one message; every file queued for that folder waits in
    // the inbox (auto-save leaves them until something changes)
    function _saveFolderError(id, index, token, error) {
        const file = _saveFile(id, index);
        if (!TaildropTransferRules.answerCounts(file, token, "failed"))
            return;
        saveError = error;
        const at = Date.now();
        const names = [file.name];
        transfers = transfers.map(transfer => transfer.kind !== "save" ? transfer : Object.assign({}, transfer, {
            files: transfer.files.map((other, i) => {
                const mine = transfer.id === id && i === index;
                if (!mine && !(other.state === "queued" && other.folder === file.folder))
                    return other;
                if (!mine)
                    names.push(other.name);
                return Object.assign({}, other, { state: "failed", reason: error, endedAt: mine ? at : 0 });
            })
        }));
        if (file.automatic)
            _autoTried = _autoTried.concat(names);
        refreshWaiting();
        _pump();
    }

    // The run ended: without an outcome line it failed (the program not started, killed by
    // something else)
    function _saveEnded(id, index, token, result) {
        const key = TaildropTransferRules.fileKey(id, index);
        if (_runs[key]?.token === token)
            delete _runs[key];
        const file = _saveFile(id, index);
        if (!TaildropTransferRules.answerCounts(file, token, "failed"))
            return;
        const reason = TaildropTransferRules.saveReason(result);
        _changeFile(id, index, { state: "failed", reason: reason, endedAt: Date.now() });
        if (file.automatic)
            _autoTried = _autoTried.concat([file.name]);
        _addSaved([{ outcome: "failed", name: TaildropRules.displayName(file.name), savedAs: "", path: "", kept: true, reason: reason }]);
        refreshWaiting();
        _pump();
    }

    // Newest first; a file left again replaces its older line (no repeated "left waiting")
    function _addSaved(results) {
        const keyOf = item => item.outcome + "\n" + item.name;
        const fresh = results.filter(item => item.outcome !== "saved").map(keyOf);
        saved = results.concat(saved.filter(item => item.outcome === "saved" || !fresh.includes(keyOf(item)))).slice(0, 20);
    }

    // The folder in the file manager — checked to be a directory first (as this user)
    function openFolder() {
        const url = TaildropRules.folderUrl(folder);
        if (url === "" || !running)
            return false;
        const path = folder;
        client._run(["test", "-d", path], TaildropRules.checkLimitMs, result => {
            if (result.ok && path === folder)
                client.openFolder(url);
            else if (!result.ok)
                saveError = "Folder not found";
        });
        return true;
    }

    // ---- Start and stop ----

    onRunningChanged: {
        if (running) {
            refreshWaiting();
        } else {
            _listing = false;
            _listAgain = false;
            _autoPending = false;
            _autoStartChecked = false;
            // The transfers end "Stopped": their notifications say so (_notifyTransfers)
            _stopSends("Stopped");
            _stopTransfers("save", "Stopped");
            _outgoing = [];
            _chooserEpoch++;
            _chooser?.cancel();
            _chooser = null;
            _dropPopupChoices();
        }
    }
    onCanSaveChanged: refreshWaiting()
    Component.onDestruction: {
        _ending = true;
        _closeNotes();
        _stopSends("Stopped");
        _stopTransfers("save", "Stopped");
        _chooserEpoch++;
        _chooser?.cancel();
    }
}
