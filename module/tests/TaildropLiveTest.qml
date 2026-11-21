import QtQuick
import Quickshell
import qs.api
import qs.tests
import ".."
import "liveSuites.js" as LiveSuites

// Taildrop's live side (TaildropClient, on TailscaleClient's runner) against the stand-ins
// (tests/stand-in, each client's ScenarioHandle): sending — the user-side check, one `file cp
// --` per file as the user, two devices side by side each with its own progress, two devices
// picked on the page's pills (one Send, one check for both), a second
// send to one device queued, Disconnect stopping every send, a file that does not move (the
// page's stall line, its "×", a late bus line), "Send now" on a queued file (beside the running
// one, past the limit; one of a name already going there stays queued), Cancel, a program that cannot start,
// an offline device, the daemon's refusal — and receiving — the bus's
// arrivals for a user who is not the operator (a notice, no listing, no save), the operator's
// listing and save with adversarial names into a real folder (sanitised, owned by the user,
// numbered, overwritten, left waiting), a folder that is a link, saving by itself, giving the
// operator up; saves per file outside the change lock: progress from the script's lines, a
// file that does not move (the page's stall line, its "×" leaving it waiting and auto-save
// leaving it alone, the staging folder gone; "Fetch now" on the waiting one), Disconnect and Connect while a
// save holds, logout stopping it, a script killed outright taking its fetch with it, a "×"
// after the rename still "Saved"; the unlimited runs ending with the shell — and the
// bar popup's send: the shell's chooser (answered through the test kit:
// closed, locked, one file, two), the row under the device, Send, the progress bar from the
// bus, sent, cancelled, failed, never the settings window, and the page's device row without
// "Send file…"; the received-files folder through
// the chooser; "Save in…" (from the arrival notification, the panel and the popup) into a
// chosen folder, the setting unchanged, a closed chooser and a locked one saving nothing, an
// answer after an account change dropped — and the transfers' progress notifications (the test kit's records): none for a
// short send, one for a long one, updated only on a change, "stay" and "brief", the stall
// announced, Skip pressed in it, dismissed, closed with the transfer and at the client's stop —
// and Taildrop off on this computer: the file running goes on, the files not started cancelled,
// sends and "Send now" refused ("Taildrop is off"), no "Send file…" in the popup, an arrival
// without notification or auto-save, Save by hand; on again, what came meanwhile announced
// once and left to the user, auto-save for what arrives after.
// Each scenario has its own directory, stand-in state and client.
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop against the stand-ins"
    asynchronous: true
    Component.onCompleted: {
        LiveSuites.register(suite);
        if ("timeLimitMs" in suite)
            suite["timeLimitMs"] = 30000;
    }

    function _path(url) {
        return String(url).replace(/^file:\/\//, "").replace(/\/+$/, "");
    }

    readonly property string standIns: _path(Qt.resolvedUrl("stand-in"))
    readonly property string fixtures: _path(Qt.resolvedUrl("../../fixtures"))
    readonly property string base: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ts-drop-" + Date.now()

    property var _scenarios: []
    property var _all: []
    property Component _clientComponent: Component {
        TailscaleClient {}
    }
    property CommandAction _shell: CommandAction {}
    property Component _moduleComponent: Component {
        ScenarioHandle {}
    }
    // A runner handed to a scenario's client (TailscaleClient.runner) that keeps every argv it
    // starts (and its run options: runs [{ argv, endWithShell, outputAfterCancel, timeoutMs }]),
    // then runs it on a real CommandRunner
    property Component _spyRunnerComponent: Component {
        QtObject {
            property var started: []
            property var runs: []
            readonly property int running: _inner.running
            property CommandRunner _inner: CommandRunner {}
            function start(argv, options) {
                started.push(argv.slice());
                runs.push({ argv: argv.slice(), endWithShell: options?.endWithShell === true, outputAfterCancel: options?.outputAfterCancel === true,
                            timeoutMs: options?.timeoutMs ?? 0 });
                return _inner.start(argv, options);
            }
            function cancelAll() {
                _inner.cancelAll();
            }
        }
    }
    property Component _sectionComponent: Component {
        TaildropPanel {
            width: 480
        }
    }
    property Component _pageSectionComponent: Component {
        TaildropSection {
            width: 600
        }
    }
    property Component _deviceRowComponent: Component {
        DeviceRow {
            width: 480
        }
    }
    property Component _popupComponent: Component {
        TailscalePopup {
            width: 320
        }
    }

    // options: { env {}, setup (sh lines, $1 the scenario's directory), pollMs (the slow poll's) }
    function scenario(name, options) {
        const dir = base + "/" + name;
        const s = { name: name, dir: dir, log: dir + "/log", pkexecLog: dir + "/pkexec.log", client: null, failures: [], steps: [], started: false,
                    options: options ?? {} };
        s.env = Object.assign({
            TS_FAKE_STATE_DIR: dir + "/state", TS_FAKE_LOG: s.log, TS_FAKE_PKEXEC_LOG: s.pkexecLog, TS_FAKE_USER: "tester",
            TS_FAKE_FIXTURES: fixtures, TS_FAKE_BUS_FILE: dir + "/bus.jsonl", TS_FAKE_BUS_FOLLOW: "1", TS_FAKE_BUS_HOLD: "28"
        }, s.options.env ?? {});
        _scenarios.push(s);
        _all.push(s);
        then(s, "set up", () => s.ready === true, () => {});
        s.steps[0].start = () => {
            const lines = ["mkdir -p \"$1/state/inbox\" \"$1/downloads\" \"$1/files\"", ": > \"$1/log\"", ": > \"$1/pkexec.log\"",
                "printf 'running\\n' > \"$1/state/scenario\"", "echo '{\"Health\":{\"Warnings\":{}}}' > \"$1/bus.jsonl\""].concat(s.options.setup ?? []);
            _shell.run(["sh", "-c", lines.join(" && "), "sh", dir], result => {
                if (!result.ok)
                    fail(name + ": set up failed: " + result.error);
                s.module = _moduleComponent.createObject(suite);
                s.client = _clientComponent.createObject(suite, {
                    module: s.module, environment: s.env, readDebounceMs: 100, streamBackoffMinMs: 200, streamBackoffMaxMs: 800, pollMs: s.options.pollMs ?? 5000,
                    readRetryMinMs: 300, readRetryMaxMs: 1200
                });
                if (s.options.spyRunner)
                    s.client.runner = s.spy = _spyRunnerComponent.createObject(suite);
                s.client.taildrop.defaultFolder = dir + "/downloads";
                if (s.options.stallMs)
                    s.client.taildrop.stallMs = s.options.stallMs;
                if (s.options.deleteSeconds)
                    s.client.taildrop.deleteSeconds = s.options.deleteSeconds;
                s.client.failed.connect((what, reason) => s.failures.push({ what: what, reason: reason }));
                s.client.running = true;
                s.ready = true;
            });
        };
        return s;
    }

    function then(s, description, condition, action, start) {
        s.steps.push({ description: description, condition: condition, action: action, start: start ?? null });
    }

    // Runs `script` (sh -c, $1 the scenario's directory) and stores its output's lines in s[key]
    function thenShell(s, description, script, key, action) {
        then(s, description, () => s[key] !== undefined, () => action(s[key]), () => {
            s[key] = undefined;
            _shell.run(["sh", "-c", script, "sh", s.dir], result => s[key] = result.lines.map(line => line.trim()).filter(line => line !== ""));
        });
    }

    // Runs `script` (as thenShell) again and again (300 ms apart) until its first line is
    // `wanted` — a condition outside the client (a process gone, a line in a log) — then
    // action(that line)
    function thenShellUntil(s, description, script, key, wanted, action) {
        const run = () => {
            s[key + "Running"] = true;
            s[key + "At"] = Date.now();
            _shell.run(["sh", "-c", script, "sh", s.dir], result => {
                s[key] = (result.lines[0] ?? "").trim();
                s[key + "Running"] = false;
            });
        };
        then(s, description, () => {
            if (s[key] === wanted)
                return true;
            if (!s[key + "Running"] && Date.now() - s[key + "At"] >= 300)
                run();
            return false;
        }, () => action(s[key]), () => {
            s[key] = undefined;
            run();
        });
    }

    function logs(s, description, action) {
        thenShell(s, description + " (logs read)", "cat \"$1/log\"; echo '----'; cat \"$1/pkexec.log\"", "_logLines", lines => {
            const cut = lines.indexOf("----");
            s.logLines = lines.slice(0, cut);
            s.pkexecLines = lines.slice(cut + 1);
            action();
        });
    }

    function waitMs(s, ms) {
        let until = 0;
        then(s, "wait " + ms + " ms", () => Date.now() >= until, () => {}, () => until = Date.now() + ms);
    }

    function same(actual, expected, message) {
        assertEqual(JSON.stringify(actual), JSON.stringify(expected), message);
    }

    function count(lines, pattern) {
        return (lines ?? []).filter(line => pattern.test(line)).length;
    }

    function rx(text) {
        return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    }

    function drop(s) {
        return s.client.taildrop;
    }

    // The scenario's sends, newest first, and a transfer's state ("checking" while checked)
    function sends(s) {
        return drop(s).transfers.filter(transfer => transfer.kind === "send");
    }
    function stateOf(transfer) {
        return !transfer ? "" : transfer.checking ? "checking" : TaildropTransferRules.transferState(transfer);
    }
    // The scenario's saves, newest first; no save running
    function saves(s) {
        return drop(s).transfers.filter(transfer => transfer.kind === "save");
    }
    function savesIdle(s) {
        return !drop(s).saving;
    }
    // The popup's sends to a device read as one (TaildropTransferRules.popupDevice), null none
    function popSend(s, deviceId) {
        return TaildropTransferRules.popupDevice(drop(s).transfers, deviceId);
    }

    // The page's Taildrop panel on the scenario's client, and a file's capsule there by its name
    // → { state (its text), cancel, now (its buttons) }, null none
    function sectionOf(s) {
        if (!s.section) {
            s.section = _sectionComponent.createObject(null, { client: s.client });
            // Its list at once (in the page its Repeater comes a tick later)
            findAll(s.section, "taildropFileList")[0].ready = true;
        }
        return s.section;
    }
    function fileRowOf(s, name) {
        const label = findAll(sectionOf(s), "taildropFileName").find(item => item.text === name && shown(item)) ?? null;
        if (label === null)
            return null;
        let card = label;
        while (card && card.objectName !== "taildropFileCard")
            card = card.parent;
        return { state: inRow(card, "taildropFileState")?.text ?? "", cancel: inRow(card, "taildropFileCancel"), now: inRow(card, "taildropNow") };
    }

    // Waits until no `tailscale file cp` of this scenario runs (one grep over every environ,
    // then the command lines of this scenario's processes)
    function noSendsLeft(s) {
        thenShellUntil(s, "no send process left",
            "for f in $(grep -lzx \"TS_FAKE_STATE_DIR=$1/state\" /proc/[0-9]*/environ 2> /dev/null); do p=${f%/environ}; tr '\\0' ' ' < \"$p/cmdline\" 2> /dev/null | grep -q 'tailscale file cp' && echo \"$p\"; done | wc -l",
            "sendsLeft", "0", left => assertEqual(left, "0", "no send process left"));
    }

    // Waits until no save script (nor its curl) of this scenario runs: their command lines name
    // the staging folder
    function noSavesLeft(s) {
        thenShellUntil(s, "no save process left",
            "for f in $(grep -lzx \"TS_FAKE_STATE_DIR=$1/state\" /proc/[0-9]*/environ 2> /dev/null); do p=${f%/environ}; tr '\\0' ' ' < \"$p/cmdline\" 2> /dev/null | grep -q 'tailscale-receiving' && echo \"$p\"; done | wc -l",
            "savesLeft", "0", left => assertEqual(left, "0", "no save process left"));
    }
    // Waits until the scenario's download folder holds no staging folder
    function noStagingLeft(s) {
        thenShellUntil(s, "no staging folder left", "ls -A \"$1/downloads\" | grep -c '^\\.tailscale-receiving'", "stagingLeft", "0",
                       left => assertEqual(left, "0", "the staging folder removed"));
    }

    // The bar popup on the scenario's client and handle, its Repeaters built
    function popupOf(s) {
        if (!s.popup) {
            s.popup = _popupComponent.createObject(null, { client: s.client, _ready: true });
            s.popup.module = s.module;
        }
        return s.popup;
    }

    function findAll(item, name, found) {
        const list = found ?? [];
        if (!item)
            return list;
        if (item.objectName === name)
            list.push(item);
        for (const child of item.children ?? [])
            findAll(child, name, list);
        return list;
    }

    function shown(item) {
        for (let node = item; node; node = node.parent)
            if (node.visible === false)
                return false;
        return item !== null && item !== undefined;
    }

    // The popup's device row of a device, and the Taildrop row under it
    function deviceRowOf(s, deviceId) {
        return findAll(popupOf(s), "tailscalePopupDevice").find(row => row.modelData?.id === deviceId) ?? null;
    }
    function sendRowOf(s, deviceId) {
        return findAll(popupOf(s), "tailscalePopupSendRow").find(row => row.deviceId === deviceId) ?? null;
    }
    // Whether a shown control under `item` carries `label`
    function labelled(item, label) {
        if (!item)
            return false;
        if (item.label === label && shown(item))
            return true;
        return (item.children ?? []).some(child => labelled(child, label));
    }
    function inRow(row, name) {
        return findAll(row, name)[0] ?? null;
    }

    // The chooser calls this module made, newest last
    function chooserCalls() {
        return (ModuleTestKit.chooserCalls ?? []).filter(call => call.moduleId === "tailscale");
    }

    // An arrival as the daemon announces it (feature/taildrop/send.go: SendFileNotify after the
    // rename, Done set; ext.go setNotifyFilesWaiting adds FilesWaiting), appended to the bus
    function arriveLine(name, size) {
        return JSON.stringify({ IncomingFiles: [{ Name: name, Started: "2026-11-16T10:00:00Z", DeclaredSize: size, Received: size, Done: true }], FilesWaiting: {} });
    }

    function busReady(s) {
        return s.client.streamUp && s.client.status !== null && !s.client._reading;
    }

    // The progress notification of a scenario's transfer (ModuleTestKit.notified's records):
    // the handle whose "show" names `s.noteName` (its first file), and its records so far,
    // gathered each time this is called (the shared record list keeps the newest only)
    function noteRecords(s) {
        s.noteSeen = s.noteSeen ?? new Set();
        s.noteList = s.noteList ?? [];
        for (const record of ModuleTestKit.notified ?? []) {
            if (record.kind === undefined || s.noteSeen.has(record))
                continue;
            if (s.noteHandle === undefined && record.kind === "show" && record.body === s.noteName)
                s.noteHandle = record.handle;
            if (s.noteHandle === undefined || record.handle !== s.noteHandle)
                continue;
            s.noteSeen.add(record);
            s.noteList.push(record);
        }
        return s.noteList;
    }
    function noteContent(record) {
        return JSON.stringify([record.summary, record.body, record.progress, record.state, record.actions]);
    }
    // Any progress notification ever shown naming `name` (for one that must not exist)
    function noteShownFor(name) {
        return (ModuleTestKit.notified ?? []).some(record => record.kind === "show" && record.body === name);
    }

    property Timer _clock: Timer {
        interval: 40
        repeat: true
        onTriggered: {
            for (const s of suite._scenarios) {
                const step = s.steps[0];
                if (!step)
                    continue;
                if (!s.started) {
                    s.started = true;
                    s.waitedUntil = Date.now() + 12000;
                    try {
                        step.start?.();
                    } catch (error) {
                        suite.fail(s.name + ": threw starting \"" + step.description + "\": " + error);
                    }
                }
                let ready = false;
                try {
                    ready = step.condition();
                } catch (error) {}
                if (!ready && Date.now() < s.waitedUntil)
                    continue;
                s.steps.shift();
                s.started = false;
                if (!ready) {
                    suite.fail(s.name + ": timed out waiting: " + step.description);
                    s.steps = [];
                    continue;
                }
                try {
                    step.action();
                } catch (error) {
                    suite.fail(s.name + ": threw in \"" + step.description + "\": " + error);
                }
            }
            suite._scenarios = suite._scenarios.filter(s => s.steps.length > 0);
            if (suite._scenarios.length === 0) {
                stop();
                suite._finishAll();
            }
        }
    }

    function _finishAll() {
        ModuleTestKit.setChooserLocked(false);
        for (const s of _all) {
            s.popup?.destroy();
            s.section?.destroy();
            s.client?.destroy();
            s.spy?.destroy();
        }
        _shell.run(["rm", "-rf", "--", base], () => suite.finish());
    }

    function runAsync() {
        // This user as the profile's operator (the client compares with the shell's Api.system.userName, the test kit's); the stand-ins
        // grant the operator's access through TS_FAKE_OPERATOR
        const operatorPrefs = "printf 'OperatorUser=%s\\n' '" + Api.system.userName + "' > \"$1/state/prefs\"";
        const operator = { TS_FAKE_OPERATOR: "1" };

        // ---- Not the operator: nothing runs, never a prompt ----
        const notOpSend = scenario("send-not-operator", { setup: ["printf 'hello' > \"$1/files/a.txt\""] });
        then(notOpSend, "devices read", () => busReady(notOpSend) && drop(notOpSend).targets.length > 0, () => {
            drop(notOpSend).targetIds = ["nPEER4CNTRL"];
            drop(notOpSend).addPaths(notOpSend.dir + "/files/a.txt");
            assert(!drop(notOpSend).canSend, "not the operator: cannot send");
            assert(!drop(notOpSend).sendFiles(), "send refused");
            assertEqual(drop(notOpSend).sendError, "Needs the operator", "… said in a few words");
            same(drop(notOpSend).transfers, [], "… no transfer");
        });
        logs(notOpSend, "nothing ran", () => {
            assertEqual(count(notOpSend.logLines, /^file /), 0, "no `file cp`");
            assertEqual(notOpSend.pkexecLines.length, 0, "nothing through pkexec");
        });

        // ---- The operator sends: checked for the message, one `file cp --` per file as the user ----
        const send = scenario("send", { env: operator, setup: [operatorPrefs,
            "printf 'hello' > \"$1/files/a.txt\"", "printf 'pdfpdfpdf' > \"$1/files/with space.pdf\"",
            "ln -s /etc/hostname \"$1/files/link.txt\"", "mkdir \"$1/files/folder\"", "printf 'x' > \"$1/files/secret\" && chmod 000 \"$1/files/secret\""] });
        then(send, "devices read", () => busReady(send) && send.client.canChange && drop(send).targets.length > 0, () => {
            const targets = drop(send).targets;
            assert(targets.some(item => item.id === "nPEER4CNTRL" && item.available && item.argument === "100.64.0.4"), "peer4 (TaildropTarget 1) can receive, by its IPv4 address");
            assert(targets.some(item => item.id === "nPEER2CNTRL" && !item.available && item.note === "offline"), "peer2 (TaildropTarget 5) listed, offline, not offered");
            drop(send).targetIds = ["nPEER4CNTRL"];
            const added = drop(send).addPaths([send.dir + "/files/a.txt", "file://" + encodeURI(send.dir + "/files/with space.pdf"), send.dir + "/files/link.txt",
                send.dir + "/files/folder", send.dir + "/files/secret", send.dir + "/files/missing", "relative.txt", send.dir + "/files/../files/a.txt"]);
            assertEqual(added, 6, "six absolute paths taken (a drop's file URL decoded), a relative one and one with \"..\" refused");
            assertEqual(drop(send).inputProblems.length, 2, "… the two refused shown");
            assert(drop(send).sendFiles(), "send starts");
            assertEqual(sends(send).length, 1, "… one transfer");
            same(drop(send).chosen, [], "… the files moved into it");
            assert(!drop(send).sendFiles(), "a second click at once: nothing to send again");
            assertEqual(sends(send).length, 1, "… still one transfer");
        });
        then(send, "sent", () => stateOf(sends(send)[0]) !== "running" && stateOf(sends(send)[0]) !== "checking", () => {
            same(sends(send)[0].files.map(file => file.state), ["sent", "sent", "failed", "failed", "failed", "failed"],
                 "two sent; the link, the folder, the unreadable and the missing file left out");
            same(sends(send)[0].files.slice(2).map(file => file.reason), ["Link", "Folder", "Not readable", "Not found"], "… each with its reason");
            same([TaildropTransferRules.totals(sends(send)[0]).sent, TaildropTransferRules.totals(sends(send)[0]).count], [2, 6], "… two of six counted sent");
            same(drop(send).chosen, [send.dir + "/files/link.txt", send.dir + "/files/folder", send.dir + "/files/secret", send.dir + "/files/missing"],
                 "the refused files come back to the list");
            assertEqual(send.failures.length, 0, "no failure notification");
        });
        logs(send, "after the send", () => {
            assertEqual(count(send.logLines, new RegExp("^file cp -- " + rx(send.dir + "/files/a.txt") + " 100\\.64\\.0\\.4:$")), 1, "`file cp -- <a.txt> 100.64.0.4:` once, as the user");
            assertEqual(count(send.logLines, new RegExp("^file cp -- " + rx(send.dir + "/files/with space.pdf") + " 100\\.64\\.0\\.4:$")), 1, "… and one for the other file");
            assertEqual(count(send.logLines, /^file cp /), 2, "… one run per file, none for the refused");
            assertEqual(send.pkexecLines.length, 0, "never through pkexec");
        });
        thenShell(send, "what arrived", "cat \"$1/state/sent/a.txt\"; echo; cat \"$1/state/sent/with space.pdf\"", "arrived", lines => {
            same(lines, ["hello", "pdfpdfpdf"], "the stand-in daemon got both files' contents");
        });

        // ---- Two devices from one request: side by side, each its own progress ----
        const twoDevices = scenario("two-devices", { env: Object.assign({ TS_FAKE_SEND_DELAY: "2" }, operator), setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/big.bin\""] });
        then(twoDevices, "devices read", () => busReady(twoDevices) && twoDevices.client.canChange && drop(twoDevices).targets.filter(item => item.available).length === 2, () => {
            assert(drop(twoDevices).sendFiles({ targetIds: ["nPEER4CNTRL", "nPEER10CNTRL"], paths: [twoDevices.dir + "/files/big.bin"], origin: "page" }), "one request, two devices");
            same(sends(twoDevices).map(transfer => transfer.targetId).sort(), ["nPEER10CNTRL", "nPEER4CNTRL"], "… a transfer each");
        });
        then(twoDevices, "both running at once", () => sends(twoDevices).length === 2 && sends(twoDevices).every(transfer => transfer.files[0].state === "running" && transfer.files[0].bytes >= 2000), () => {
            for (const transfer of sends(twoDevices))
                assert(transfer.files[0].busId.startsWith(transfer.targetId + "-"), "each moved by its own peer's bus entry: " + transfer.targetId + " ← " + transfer.files[0].busId);
            assertEqual(twoDevices.client.operation, "", "… not the client's operation");
        });
        then(twoDevices, "both sent", () => sends(twoDevices).every(transfer => stateOf(transfer) === "done"), () => {});
        logs(twoDevices, "after both", () => {
            assertEqual(count(twoDevices.logLines, /^file cp -- \S+big\.bin 100\.64\.0\.4:$/), 1, "one run to peer4");
            assertEqual(count(twoDevices.logLines, /^file cp -- \S+big\.bin 100\.64\.0\.10:$/), 1, "one run to peer10");
        });

        // ---- Several devices from the page: the pills as toggles, one Send, one check ----
        const pills = scenario("page-devices", { spyRunner: true, env: operator, setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/a.txt\"", "printf 'bbbb' > \"$1/files/b.txt\""] });
        then(pills, "devices read", () => busReady(pills) && pills.client.canChange && drop(pills).targets.filter(item => item.available).length === 2, () => {
            const pill = id => findAll(sectionOf(pills), "taildropTarget").find(item => shown(item) && item.label.startsWith(drop(pills).targets.find(target => target.id === id).name)) ?? null;
            const sendButton = () => findAll(sectionOf(pills), "taildropSend")[0];
            assert(!pill("nPEER2CNTRL").enabled, "the offline device's pill: off");
            pill("nPEER4CNTRL").clicked();
            pill("nPEER10CNTRL").clicked();
            same([pill("nPEER4CNTRL").picked, pill("nPEER10CNTRL").picked, pill("nPEER2CNTRL").picked], [true, true, false], "two pills picked: toggles, not one choice");
            drop(pills).addPaths([pills.dir + "/files/a.txt", pills.dir + "/files/b.txt"]);
            same([sendButton().label, sendButton().available], ["Send to 2 devices", true], "Send names both");
            pills.checksBefore = pills.spy.started.filter(argv => argv[0] === "find").length;
            sendButton().clicked();
            same(sends(pills).map(transfer => transfer.targetId).sort(), ["nPEER10CNTRL", "nPEER4CNTRL"], "… a transfer per device");
            for (const transfer of sends(pills))
                same(transfer.files.map(file => file.path), [pills.dir + "/files/a.txt", pills.dir + "/files/b.txt"], "… the files chosen once, in each: " + transfer.targetId);
            same(drop(pills).chosen, [], "… moved into the transfers");
        });
        then(pills, "both sent", () => sends(pills).length === 2 && sends(pills).every(transfer => stateOf(transfer) === "done"), () => {
            const checks = pills.spy.started.filter(argv => argv[0] === "find");
            assertEqual(checks.length - pills.checksBefore, 1, "the `find -P` check ran once for both devices");
            same(checks[checks.length - 1].slice(0, 4), ["find", "-P", pills.dir + "/files/a.txt", pills.dir + "/files/b.txt"], "… over the files chosen");
            const copies = pills.spy.runs.filter(run => run.argv.includes("cp") && run.argv.includes("file"));
            assertEqual(copies.length, 4, "a `file cp` per file and device");
            same(copies.map(run => [run.timeoutMs, run.endWithShell, run.outputAfterCancel]), Array(4).fill([0, true, false]),
                 "… each without a limit, ending with the shell; its output after a cancel not wanted");
            assert(pills.spy.runs.filter(run => run.argv[0] === "find").every(run => !run.endWithShell), "… the check, under its limit, without it");
        });
        then(pills, "the choice kept to the devices there", () => pills.client.status !== null, () => {
            drop(pills).targetIds = ["nPEER4CNTRL", "nPEER10CNTRL", "nPEER2CNTRL", "gone"];
            same(drop(pills).targetIds.slice().sort(), ["nPEER10CNTRL", "nPEER4CNTRL"], "an offline device and one not in the tailnet never kept");
            // peer10 leaves the tailnet, then comes back
            const before = pills.client.status;
            pills.client.status = Object.assign({}, before, { peers: before.peers.filter(peer => peer.id !== "nPEER10CNTRL") });
            same(drop(pills).targetIds, ["nPEER4CNTRL"], "a device gone from the tailnet drops out of the choice");
            assertEqual(drop(pills).sendButton.label, "Send to " + drop(pills).targets.find(target => target.id === "nPEER4CNTRL").name, "… and out of Send's label");
            pills.client.status = before;
            assert(drop(pills).targets.some(target => target.id === "nPEER10CNTRL" && target.available), "… back again");
            same(drop(pills).targetIds, ["nPEER4CNTRL"], "… not picked again by itself");
            drop(pills).toggleTarget("nPEER10CNTRL");
            assert(pills.client.logout(), "log out");
            same(drop(pills).targetIds, [], "an account change drops the choice (another account's devices)");
        });
        then(pills, "logged out", () => !pills.client.busy && pills.client.operation === "", () => {
            same(drop(pills).targetIds, [], "… it stays dropped");
        });
        logs(pills, "after both", () => {
            for (const name of ["a.txt", "b.txt"])
                for (const address of ["100.64.0.4", "100.64.0.10"])
                    assertEqual(count(pills.logLines, new RegExp("^file cp -- \\S+" + rx(name) + " " + rx(address) + ":$")), 1, name + " sent to " + address + " once");
        });

        // ---- A second send to the same device waits for the first ----
        const queued = scenario("queued", { env: Object.assign({ TS_FAKE_SEND_DELAY: "1" }, operator), setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/a.txt\"", "printf 'bbbb' > \"$1/files/b.txt\""] });
        then(queued, "devices read", () => busReady(queued) && queued.client.canChange && drop(queued).targets.length > 0, () => {
            assert(drop(queued).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [queued.dir + "/files/a.txt"], origin: "page" }), "the first send");
            assert(drop(queued).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [queued.dir + "/files/b.txt"], origin: "page" }), "a second one to the same device: taken, not refused");
        });
        then(queued, "the second queued", () => sends(queued).length === 2 && sends(queued).every(transfer => !transfer.checking) && sends(queued)[1].files[0].state === "running", () => {
            assertEqual(sends(queued)[0].files[0].state, "queued", "the second waits while the first runs");
        });
        then(queued, "both sent", () => sends(queued).every(transfer => stateOf(transfer) === "done"), () => {});
        thenShell(queued, "what arrived", "ls \"$1/state/sent\"", "arrived", lines => same(lines, ["a.txt", "b.txt"], "both files sent, one after the other"));

        // ---- A send holds no change lock; Disconnect ends every send ----
        const slow = scenario("slow", { env: Object.assign({ TS_FAKE_SEND_DELAY: "2" }, operator), setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/big.bin\"", "printf 'x' > \"$1/files/c.txt\""] });
        then(slow, "devices read", () => busReady(slow) && slow.client.canChange && drop(slow).targets.filter(item => item.available).length === 2, () => {
            assert(drop(slow).sendFiles({ targetIds: ["nPEER4CNTRL", "nPEER10CNTRL"], paths: [slow.dir + "/files/big.bin"], origin: "page" }), "two devices");
            assert(drop(slow).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [slow.dir + "/files/c.txt"], origin: "page" }), "… and one more to peer4, queued");
        });
        then(slow, "progress from the bus", () => sends(slow).filter(transfer => transfer.files[0].state === "running" && transfer.files[0].bytes >= 2000).length === 2, () => {
            assertEqual(slow.client.operation, "", "still sending at 50 % (the bus's OutgoingFiles: Sent 2000 of 4000), not the client's operation");
            assert(!slow.client.busy && !slow.client.entry.busy, "… the entry not busy: other changes are free");
            assert(slow.client.disconnect("user"), "Disconnect meanwhile");
            same(sends(slow).map(transfer => stateOf(transfer)), ["cancelled", "cancelled", "cancelled"], "… ends every send, the queued one too");
            assertEqual(TaildropTransferRules.transferText(sends(slow)[0]), "Stopped: disconnected", "… said so");
        });
        then(slow, "disconnected", () => !slow.client.busy && slow.client.status?.backendState === "Stopped", () => {});
        noSendsLeft(slow);
        thenShell(slow, "nothing completed", "ls \"$1/state/sent\" 2> /dev/null | wc -l", "completed", lines => same(lines, ["0"], "the killed sends never completed"));

        // ---- A file that does not move: the stall line on the page, its "×"; a late bus line changes nothing ----
        const stall = scenario("stall-skip", { stallMs: 1500, env: Object.assign({ TS_FAKE_SEND_STALL: "a.bin" }, operator),
                                               setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/a.bin\"", "printf 'bbbb' > \"$1/files/b.bin\""] });
        then(stall, "devices read", () => busReady(stall) && stall.client.canChange && drop(stall).targets.length > 0, () => {
            drop(stall).targetIds = ["nPEER4CNTRL"];
            drop(stall).addPaths([stall.dir + "/files/a.bin", stall.dir + "/files/b.bin"]);
            assert(drop(stall).sendFiles(), "send two files");
        });
        then(stall, "the first holds", () => sends(stall)[0]?.files[0].state === "running" && sends(stall)[0].files[0].busId !== "", () => {
            assertEqual(sends(stall)[0].files[1].state, "queued", "the second waits behind it (one at a time per device)");
            assert(fileRowOf(stall, "a.bin") !== null, "the page shows its row");
        });
        then(stall, "the stall line", () => fileRowOf(stall, "a.bin")?.state === "No progress for 1 min", () => {
            const row = fileRowOf(stall, "a.bin");
            assert(shown(row.cancel) && row.cancel.confirm, "… its \"×\" offered on the row, asking first");
            assert(!shown(row.now), "… no \"Send now\" on the stalled file");
            assert(shown(fileRowOf(stall, "b.bin")?.now) && fileRowOf(stall, "b.bin").now.label === "Send now", "… the file behind it has it");
            assertEqual(sends(stall)[0].files[0].state, "running", "nothing stopped by time");
            row.cancel.clicked();
            assertEqual(sends(stall)[0].files[0].state, "skipped", "the \"×\" answered: that file stopped");
        });
        then(stall, "the next one sent", () => sends(stall)[0].files[1].state === "sent", () => {
            same(sends(stall)[0].files.map(file => file.state), ["skipped", "sent"], "the first stopped, the second sent");
            assertEqual(fileRowOf(stall, "a.bin")?.state, "Cancelled", "the page says so");
            assert(!shown(fileRowOf(stall, "a.bin")?.cancel ?? null), "… no \"×\" on an ended file");
            const file = sends(stall)[0].files[0];
            stall.lateId = file.busId;
            stall.lateBytes = file.bytes;
            const line = JSON.stringify({ OutgoingFiles: [{ ID: file.busId, PeerID: "nPEER4CNTRL", Name: "a.bin", Started: new Date(file.runStartedAt).toISOString(),
                                                            DeclaredSize: 4, Sent: 4, Finished: true, Succeeded: true }] });
            _shell.run(["sh", "-c", "printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", stall.dir, line], () => {});
        });
        then(stall, "a late bus line for the skipped file", () => drop(stall)._outgoing.some(entry => entry.id === stall.lateId && entry.finished), () => {
            same([sends(stall)[0].files[0].state, sends(stall)[0].files[0].bytes], ["skipped", stall.lateBytes], "changes nothing");
        });
        noSendsLeft(stall);
        thenShell(stall, "what arrived", "ls \"$1/state/sent\"", "arrived", lines => same(lines, ["b.bin"], "only the second arrived"));

        // ---- "Send now" on a queued file: it starts beside the running one, past the limit; one of a
        // name already going there stays queued ----
        const now = scenario("send-now", { env: Object.assign({ TS_FAKE_SEND_STALL: "a.bin", TS_FAKE_SEND_DELAY: "1" }, operator),
                                           setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/a.bin\"", "printf 'bbbb' > \"$1/files/b.bin\"",
                                                   "mkdir -p \"$1/files/other\"", "printf 'cccc' > \"$1/files/other/a.bin\""] });
        then(now, "devices read", () => busReady(now) && now.client.canChange && drop(now).targets.length > 0, () => {
            drop(now).maxParallel = 1;
            assert(drop(now).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [now.dir + "/files/a.bin", now.dir + "/files/b.bin", now.dir + "/files/other/a.bin"],
                                         origin: "page" }), "send three files, one of them twice named a.bin");
        });
        then(now, "the first runs", () => sends(now)[0]?.checking === false && sends(now)[0].files[0].state === "running" && sends(now)[0].files[0].busId !== "", () => {
            same(sends(now)[0].files.map(file => file.state), ["running", "queued", "queued"], "one at a time: the others wait");
            assert(!drop(now).nowFile(sends(now)[0].id, 0), "no \"Send now\" on the running file");
            assert(!drop(now).nowFile(sends(now)[0].id, 2), "none on the file named as the one going there");
            assert(drop(now).nowFile(sends(now)[0].id, 1), "\"Send now\" on the queued b.bin");
            same(sends(now)[0].files.map(file => file.state), ["running", "running", "queued"],
                 "… it starts beside the first, past the limit of 1; the same-named one stays queued");
        });
        then(now, "the second sent", () => sends(now)[0].files[1].state === "sent", () => {
            same(sends(now)[0].files.map(file => file.state), ["running", "sent", "queued"], "the first untouched, still running; the same-named one still waits");
            _shell.run(["sh", "-c", "touch \"$1/state/send-release\"", "sh", now.dir], () => {});
        });
        then(now, "all sent", () => stateOf(sends(now)[0]) === "done", () => {
            same(sends(now)[0].files.map(file => file.state), ["sent", "sent", "sent"], "the first finished, then the same-named one went");
        });
        noSendsLeft(now);
        thenShell(now, "what arrived", "ls \"$1/state/sent\"; cat \"$1/state/sent/a.bin\"", "arrived",
                  lines => same(lines, ["a.bin", "b.bin", "cccc"], "the same-named file arrived last, after the first a.bin"));

        // ---- Cancel: every file of the transfer stopped, no process left ----
        const cancel = scenario("cancel", { stallMs: 1500, env: Object.assign({ TS_FAKE_SEND_STALL: "a.bin", TS_FAKE_SEND_DELAY: "20" }, operator),
                                            setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/a.bin\"", "printf 'bbbb' > \"$1/files/b.bin\""] });
        then(cancel, "devices read", () => busReady(cancel) && cancel.client.canChange && drop(cancel).targets.length > 0, () => {
            drop(cancel).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [cancel.dir + "/files/a.bin", cancel.dir + "/files/b.bin"], origin: "page" });
        });
        then(cancel, "the first runs", () => sends(cancel)[0]?.checking === false && sends(cancel)[0].files[0].state === "running", () => {
            assert(drop(cancel).nowFile(sends(cancel)[0].id, 1), "\"Send now\" on the second: both run");
        });
        then(cancel, "both running", () => sends(cancel)[0].files.every(file => file.state === "running" && file.busId !== ""), () => {
            assert(drop(cancel).cancelTransfer(sends(cancel)[0].id), "Cancel");
            same(sends(cancel)[0].files.map(file => file.state), ["cancelled", "cancelled"], "… both stopped");
            assertEqual(TaildropTransferRules.transferText(sends(cancel)[0]), "Cancelled", "… said so");
        });
        noSendsLeft(cancel);
        thenShell(cancel, "killed", "ls \"$1/state/sent\" 2> /dev/null | wc -l", "killed", lines => same(lines, ["0"], "the processes were killed: nothing arrived"));

        // ---- The program cannot be started ----
        const missing = scenario("not-started", { env: operator, setup: [operatorPrefs, "printf 'x' > \"$1/files/a.txt\""] });
        then(missing, "devices read", () => busReady(missing) && missing.client.canChange && drop(missing).targets.length > 0, () => {
            missing.client.tailscalePath = missing.dir + "/gone/tailscale";
            assert(drop(missing).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [missing.dir + "/files/a.txt"], origin: "page" }), "send");
        });
        then(missing, "failed", () => stateOf(sends(missing)[0]) === "failed", () => {
            assertEqual(sends(missing)[0].files[0].reason, "The program could not be started.", "the sentence");
        });

        // ---- Offline device; the daemon's refusal ----
        const refused = scenario("refused", { env: Object.assign({ TS_FAKE_SEND_REFUSE: "target's OS does not support Taildrop" }, operator),
                                              setup: [operatorPrefs, "printf 'x' > \"$1/files/a.txt\""] });
        then(refused, "devices read", () => busReady(refused) && refused.client.canChange && drop(refused).targets.length > 0, () => {
            drop(refused).targetIds = ["nPEER2CNTRL"];
            same(drop(refused).targetIds, [], "an offline device cannot be picked on the page");
            assert(!drop(refused).sendFiles({ targetIds: ["nPEER2CNTRL"], paths: [refused.dir + "/files/a.txt"], origin: "ipc" }), "… nor sent to by IPC: not started");
            assertEqual(drop(refused).sendError, "Device is offline", "… said so");
            drop(refused).addPaths(refused.dir + "/files/a.txt");
            drop(refused).targetIds = ["nPEER4CNTRL"];
            assert(drop(refused).sendFiles(), "send to peer4");
            assertEqual(drop(refused).sendError, "", "… the refusal gone");
        });
        then(refused, "refused by the daemon", () => stateOf(sends(refused)[0]) === "failed", () => {
            assertEqual(sends(refused)[0].files[0].reason, "Device can't receive files", "the daemon's refusal, in a few words");
        });

        // ---- One change at a time: never replaced, never lost ----
        const race = scenario("race", { env: operator, setup: [operatorPrefs, "printf 'x' > \"$1/state/inbox/a.txt\""] });
        then(race, "ready", () => busReady(race) && race.client.canChange && drop(race).waitingCount === 1, () => {
            race.ends = [];
            const first = TailscaleRules.commandFor("shieldsUp", { on: true });
            const second = TailscaleRules.commandFor("acceptRoutes", { on: true });
            assert(race.client._runChange(first, "user", "setting", null, null, outcome => race.ends.push(["first", outcome.ok])), "the first change starts");
            assert(!race.client._runChange(second, "user", "setting", null, null, outcome => race.ends.push(["second", outcome.ok, outcome.message])),
                   "a second one at once: refused");
            same(race.ends, [["second", false, "Another Tailscale change is running."]], "… told so, at once");
            assert(drop(race).save("user"), "a save meanwhile: taken (it holds no change lock)");
            assertEqual(drop(race).saveError, "", "… no error");
        });
        then(race, "the first finished", () => race.ends.length === 2 && !race.client.busy && race.client.prefs?.shieldsUp === true && savesIdle(race), () => {
            same(race.ends[1], ["first", true], "the first change was not replaced: it finished");
            assertEqual(race.client.prefs?.shieldsUp, true, "… and took effect");
        });
        logs(race, "what ran", () => {
            assertEqual(count(race.logLines, /^set --shields-up=true$/), 1, "the first ran");
            assertEqual(count(race.logLines, /^set --accept-routes/), 0, "the refused one never ran");
        });

        // ---- Receiving, not the operator: told, not offered ----
        const notOp = scenario("receive-not-operator", { setup: ["printf 'data' > \"$1/state/inbox/photo.jpg\""] });
        then(notOp, "stream up", () => busReady(notOp), () => {
            assertEqual(drop(notOp).waitingCount, -1, "the waiting list is not readable (files/ needs write access)");
            // Auto-save set for a non-operator (a settings row or a profile can): nothing claims
            // files save themselves
            notOp.module.setValue("taildropAutoSave", true);
            same([drop(notOp)._autoSaveSetting, drop(notOp).canSave, drop(notOp).autoSave], [true, false, false],
                 "auto-save set, but not the operator: auto-save not on");
            assert(TaildropTransferRules.saveOffers(drop(notOp).autoSave, 1, "", true).some(offer => offer.action === "saveIn"), "… \"Save in…\" still offered");
            const section = _pageSectionComponent.createObject(null, { client: notOp.client });
            assertEqual(findAll(section, "taildropAutoSave")[0].checked, false, "… the page's switch off");
            section.destroy();
            _shell.run(["sh", "-c", "printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", notOp.dir, arriveLine("photo.jpg", 4)], () => {});
        });
        then(notOp, "an arrival", () => drop(notOp).notices.length === 1, () => {
            same(drop(notOp).notices[0], { names: ["photo.jpg"], actions: [] }, "one notice with the name, no Save");
            assert(drop(notOp).busWaiting, "FilesWaiting seen");
            assert(/Files received/.test(notOp.client.entry.status), "the entry's status says so: " + notOp.client.entry.status);
            assertEqual(notOp.client.entry.attention, null, "… never attention");
            assert(!drop(notOp).save("user"), "save refused");
            assertEqual(drop(notOp).saveError, "Needs the operator", "… with the reason");
        });
        then(notOp, "two more at once, with markup in their names", () => true, () => {
            const line = JSON.stringify({ IncomingFiles: [
                { Name: "<b>bold</b>.txt", Started: "2026-11-16T10:01:00Z", DeclaredSize: 1, Received: 1, Done: true },
                { Name: "fish & chips.txt", Started: "2026-11-16T10:01:00Z", DeclaredSize: 1, Received: 1, Done: true }], FilesWaiting: {} });
            _shell.run(["sh", "-c", "printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", notOp.dir, line], () => {});
        });
        then(notOp, "the second arrival", () => drop(notOp).notices.length === 2, () => {
            // The notifications as the shell sends them (module API 1.12, format "plain")
            const sent = (ModuleTestKit.notified ?? []).filter(notice => /^(File|\d+ files) received$/.test(notice.summary)
                                                             && /photo\.jpg|bold|fish/.test(notice.body));
            same(sent.map(notice => [notice.summary, notice.body, notice.format]),
                 [["File received", "photo.jpg", "plain"], ["2 files received", "&lt;b&gt;bold&lt;/b&gt;.txt\nfish &amp; chips.txt", "plain"]],
                 "arrivals notified as plain text (the body as sent: \"<\", \">\" and \"&\" escaped by the shell, shown as written), one name per line");
        });
        logs(notOp, "no inbox access", () => {
            assertEqual(count(notOp.logLines, /localapi\/v0\/files\//), 0, "no files/ request as a non-operator");
            assertEqual(notOp.pkexecLines.length, 0, "nothing as root");
        });

        // ---- Becoming the operator while files wait (as the lock bed does it) ----
        // `set --operator` from elsewhere changes the prefs, and the daemon announces them on the
        // bus; an arrival alone reads nothing again (TailscaleRules.readsAfter). No slow poll:
        // only the bus can tell
        const becomes = scenario("becomes-operator", { pollMs: 3600000, setup: ["printf 'data' > \"$1/state/inbox/holiday.jpg\""] });
        then(becomes, "stream up, not the operator", () => busReady(becomes) && !becomes.client._readTimer.running, () => {
            assert(!becomes.client.canChange, "not the operator");
            assertEqual(drop(becomes).waitingCount, -1, "the waiting list not readable");
            becomes.readsBefore = becomes.client.reads;
            _shell.run(["sh", "-c", "printf 'OperatorUser=%s\\n' \"$2\" >> \"$1/state/prefs\" && printf 'x' > \"$1/state/inbox/.bashrc\" && printf '%s\\n' \"$3\" >> \"$1/bus.jsonl\"",
                        "sh", becomes.dir, Api.system.userName, arriveLine(".bashrc", 1)], () => {});
        });
        then(becomes, "the arrival", () => drop(becomes).notices.length === 1 && !becomes.client._reading && !becomes.client._readTimer.running, () => {
            assertEqual(becomes.client.reads, becomes.readsBefore, "an arrival reads nothing again");
            assert(!becomes.client.canChange, "… so the new operator is not known yet");
            // The daemon's Prefs message: the stand-in's own prefs, on one line
            _shell.run(["sh", "-c", "p=$(TS_FAKE_STATE_DIR=\"$1/state\" TS_FAKE_FIXTURES=\"$2\" TS_FAKE_LOG=/dev/null \"$3/tailscale\" debug prefs | tr -d '\\n') && printf '{\"Prefs\":%s}\\n' \"$p\" >> \"$1/bus.jsonl\"",
                        "sh", becomes.dir, fixtures, standIns], () => {});
        });
        then(becomes, "the operator: both waiting files listed", () => becomes.client.canChange && drop(becomes).waitingCount === 2, () => {
            assertEqual(becomes.client.prefs?.operatorUser, Api.system.userName, "the prefs name this user");
        });

        // ---- Receiving as the operator: adversarial names into a real folder ----
        const op = scenario("receive-operator", { env: operator, setup: [operatorPrefs,
            "printf 'new report' > \"$1/state/inbox/report.pdf\"", "printf 'evil' > \"$1/state/inbox/.bashrc\"", "printf 'dash' > \"$1/state/inbox/-rf\"",
            "printf 'u' > \"$1/state/inbox/über naïve.txt\"", "printf 'old report' > \"$1/downloads/report.pdf\"",
            "mkdir \"$1/downloads/a dir.txt\"", "printf 'd' > \"$1/state/inbox/a dir.txt\""] });
        then(op, "listed", () => busReady(op) && drop(op).waitingCount === 5, () => {
            same(drop(op).waiting.map(file => file.saveAs).sort(), ["-rf", ".bashrc", "a dir.txt", "report.pdf", "über naïve.txt"].map(name => TaildropRules.safeReceivedName(name)).sort(),
                 "the listing's names, made safe for saving");
            _shell.run(["sh", "-c", "printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", op.dir, arriveLine("report.pdf", 10)], () => {});
        });
        then(op, "the arrival offers Save", () => drop(op).notices.length === 1, () => {
            same(drop(op).notices[0].actions, ["save", "saveIn"], "the notification's actions: Save, Save in… (auto-save off)");
            assert(drop(op).save("user"), "save");
        });
        then(op, "saved", () => savesIdle(op) && drop(op).saved.length >= 5, () => {
            const outcomes = {};
            for (const item of drop(op).saved)
                outcomes[item.name] = item.outcome + ":" + item.savedAs;
            same(Object.keys(outcomes).sort().map(key => key + "=" + outcomes[key]), ["-rf=saved:rf", ".bashrc=saved:bashrc", "a dir.txt=saved:a dir (1).txt",
                 "report.pdf=saved:report (1).pdf", "über naïve.txt=saved:über naïve.txt"],
                 "rename: a taken name numbered (a folder of that name too), the hidden and the dash names cleaned");
            assertEqual(drop(op).saveError, "", "no error");
        });
        then(op, "inbox emptied", () => drop(op).waitingCount === 0, () => {});
        // A file counts as saved at the script's line; its staging folder goes as it exits
        noSavesLeft(op);
        thenShell(op, "the folder", "cd \"$1/downloads\" && for f in * .[!.]*; do [ -e \"$f\" ] || continue; printf '%s|%s|%s\\n' \"$f\" \"$(stat -c %u -- \"$f\")\" \"$(id -u)\"; done; ls -A \"$1/state/inbox\" | wc -l; cat 'report.pdf'",
                  "folder", lines => {
            same(lines.slice(0, -2).map(line => line.split("|")[0]).sort(), ["a dir (1).txt", "a dir.txt", "bashrc", "report (1).pdf", "report.pdf", "rf", "über naïve.txt"],
                 "exactly the cleaned names; no hidden file, no staging directory left");
            assert(lines.slice(0, -2).every(line => line.split("|")[1] === line.split("|")[2]), "every file owned by this user");
            assertEqual(lines[lines.length - 2], "0", "Tailscale's inbox emptied (DELETE after each placed file)");
            assertEqual(lines[lines.length - 1], "old report", "the existing file untouched");
        });
        then(op, "overwrite", () => true, () => {
            drop(op).setConflict("overwrite");
            _shell.run(["sh", "-c", "printf 'newest' > \"$1/state/inbox/report.pdf\"", "sh", op.dir], () => {
                op.client.taildrop.refreshWaiting();
                op.listedAgain = true;
            });
        });
        then(op, "listed again", () => op.listedAgain === true && drop(op).waitingCount === 1 && savesIdle(op), () => assert(drop(op).save("user"), "save (overwrite)"));
        then(op, "overwritten", () => savesIdle(op) && drop(op).waitingCount === 0, () => {});
        thenShell(op, "replaced", "cat \"$1/downloads/report.pdf\"", "replaced", lines => same(lines, ["newest"], "overwrite: replaced"));
        then(op, "skip", () => true, () => {
            drop(op).setConflict("skip");
            _shell.run(["sh", "-c", "printf 'again' > \"$1/state/inbox/report.pdf\"", "sh", op.dir], () => {
                op.client.taildrop.refreshWaiting();
                op.listedThird = true;
            });
        });
        then(op, "listed a third time", () => op.listedThird === true && drop(op).waitingCount === 1 && savesIdle(op), () => assert(drop(op).save("user"), "save (skip)"));
        then(op, "left waiting", () => savesIdle(op) && drop(op).saved[0]?.outcome === "left", () => {
            assertEqual(drop(op).waitingCount, 1, "skip: left waiting in Tailscale's inbox");
            assert(drop(op).save("user"), "save again (skip)");
        });
        then(op, "left again", () => savesIdle(op) && drop(op).waitingCount === 1, () => {
            assertEqual(drop(op).saved.filter(item => item.outcome === "left").length, 1, "a file left again: one line, not two");
            assert(drop(op).openFolder(), "Open folder");
        });
        then(op, "the folder opened", () => op.client.opened === 1, () => {});
        logs(op, "after saving", () => {
            assertEqual(op.pkexecLines.length, 0, "receiving never runs anything as root");
            assert(count(op.logLines, /^curl -sS --fail --unix-socket \S+ http:\/\/local-tailscaled\.sock\/localapi\/v0\/files\/$/) >= 3, "the listing: GET files/");
            assertEqual(count(op.logLines, /^curl .*-X DELETE /), 6, "DELETE only after each placed file (5 + the overwrite; not the one left)");
            assertEqual(count(op.logLines, /^curl .* -o \S+\/\.tailscale-receiving\.\w{6}\/part http:\/\/local-tailscaled\.sock\/localapi\/v0\/files\/\S+$/), 6,
                        "each file fetched by its own run into a staging folder, without a time limit around it (the curl itself)");
            const folderUrl = "file://" + op.dir.split("/").map(part => encodeURIComponent(part)).join("/") + "/downloads";
            assert((ModuleTestKit.opened ?? []).some(entry => entry.url === folderUrl && entry.allowFile === true),
                   "Open folder: the folder (checked to be one), never a file, through Api.openUrl with allowFile");
            assertEqual(count(op.logLines, /^file get/), 0, "never `tailscale file get`");
        });

        // ---- Saving per file, outside the change lock: progress from the script's own lines ----
        const saveProgress = scenario("save-progress", { env: Object.assign({ TS_FAKE_FETCH_DELAY: "1" }, operator),
                                                         setup: [operatorPrefs, "head -c 40000 /dev/zero > \"$1/state/inbox/big.bin\""] });
        then(saveProgress, "listed", () => busReady(saveProgress) && saveProgress.client.canChange && drop(saveProgress).waitingCount === 1, () => {
            assert(drop(saveProgress).save("user"), "save");
            assertEqual(saveProgress.client.operation, "", "… not the client's operation");
            assert(!saveProgress.client.busy && !saveProgress.client.entry.busy, "… the entry free for other changes");
        });
        then(saveProgress, "progress from the script", () => {
            const file = saves(saveProgress)[0]?.files[0];
            return file?.state === "running" && file.bytes > 0 && file.bytes < 40000;
        }, () => {
            assertEqual(saves(saveProgress)[0].files[0].size, 40000, "the size from the listing");
            const row = fileRowOf(saveProgress, "big.bin");
            assert(/^Saving · \d+ %$/.test(row?.state ?? ""), "the page's row shows its share: " + row?.state);
            assert(shown(row.cancel), "… with its \"×\"");
        });
        then(saveProgress, "saved", () => savesIdle(saveProgress), () => {
            same(saves(saveProgress)[0].files.map(file => [file.state, file.bytes]), [["saved", 40000]], "saved, every byte");
            assertEqual(drop(saveProgress).saved[0]?.outcome, "saved", "… on the results' list");
        });
        noSavesLeft(saveProgress);
        thenShell(saveProgress, "the folder", "ls -A \"$1/downloads\"; ls -A \"$1/state/inbox\" | wc -l; wc -c < \"$1/downloads/big.bin\"", "folder",
                  lines => same(lines, ["big.bin", "0", "40000"], "the whole file in the folder, no staging folder left, the inbox emptied"));

        // ---- A save that does not move: the stall line, its "×"; left waiting, auto-save leaves it ----
        const saveStall = scenario("save-stall-skip", { stallMs: 1500, env: Object.assign({ TS_FAKE_FETCH_STALL: "a.bin" }, operator),
                                                        setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/state/inbox/a.bin\"", "printf 'bbbb' > \"$1/state/inbox/b.bin\""] });
        then(saveStall, "listed", () => busReady(saveStall) && saveStall.client.canChange && drop(saveStall).waitingCount === 2, () => {
            // The setting switched on from outside (a settings row, a profile coming into effect)
            saveStall.module.setValue("taildropAutoSave", true);
            assert(drop(saveStall).autoSave, "auto-save on through the module's setting");
        });
        then(saveStall, "the first holds", () => saves(saveStall)[0]?.files.length === 2 && saves(saveStall)[0].files[0].bytes === 2000, () => {
            same(saves(saveStall)[0].files.map(file => file.name), ["a.bin", "b.bin"], "auto-save: both in one save, in the listing's order");
            same(saves(saveStall)[0].files.map(file => file.state), ["running", "queued"], "… one at a time: the second waits");
        });
        then(saveStall, "the stall line", () => fileRowOf(saveStall, "a.bin")?.state === "No progress for 1 min", () => {
            const row = fileRowOf(saveStall, "a.bin");
            assert(shown(row.cancel), "… its \"×\" offered on the row");
            assert(!shown(row.now), "… no \"Fetch now\" on the stalled file");
            assert(shown(fileRowOf(saveStall, "b.bin")?.now) && fileRowOf(saveStall, "b.bin").now.label === "Fetch now", "… the file behind it has it");
            assertEqual(saves(saveStall)[0].files[0].state, "running", "nothing stopped by time");
            row.cancel.clicked();
            assertEqual(saves(saveStall)[0].files[0].state, "skipped", "the \"×\" answered: that file stopped");
        });
        then(saveStall, "the next one saved", () => saves(saveStall)[0].files[1].state === "saved", () => {
            same(saves(saveStall)[0].files.map(file => file.state), ["skipped", "saved"], "the first skipped, the second saved");
            saveStall.runs = drop(saveStall).autoRuns;
            // Auto-save switched off and on again: the skipped file is not tried
            assert(drop(saveStall).setAutoSave(false) && !drop(saveStall).autoSave, "auto-save off");
            drop(saveStall).setAutoSave(true);
        });
        then(saveStall, "auto-save asked again", () => !drop(saveStall)._autoPending && !drop(saveStall)._listing && drop(saveStall).waitingCount === 1, () => {
            assertEqual(drop(saveStall).autoRuns, saveStall.runs, "a skipped file is not tried again by auto-save");
            assertEqual(saves(saveStall).length, 1, "… no new save");
            same(drop(saveStall).waiting.map(file => file.name), ["a.bin"], "… it still waits");
        });
        noSavesLeft(saveStall);
        noStagingLeft(saveStall);
        thenShell(saveStall, "the folder and the inbox", "ls -A \"$1/downloads\"; echo ---; ls -A \"$1/state/inbox\"", "placed",
                  lines => same(lines, ["b.bin", "---", "a.bin"], "only the second saved; the skipped one waits in the inbox"));

        // ---- "Fetch now" on a waiting file: it starts beside the stuck one, which may still finish ----
        const fetchNow = scenario("fetch-now", { stallMs: 1500, env: Object.assign({ TS_FAKE_FETCH_STALL: "a.bin" }, operator),
                                                 setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/state/inbox/a.bin\"", "printf 'bbbb' > \"$1/state/inbox/b.bin\""] });
        then(fetchNow, "listed", () => busReady(fetchNow) && fetchNow.client.canChange && drop(fetchNow).waitingCount === 2, () => {
            assert(drop(fetchNow).save("user"), "save");
        });
        then(fetchNow, "stalled", () => {
            const file = saves(fetchNow)[0]?.files[0];
            return file?.bytes === 2000 && TaildropTransferRules.stalledFor(file, Date.now(), drop(fetchNow).stallMs) > 0;
        }, () => {
            assert(!drop(fetchNow).nowFile(saves(fetchNow)[0].id, 0), "no \"Fetch now\" on the stalled file");
            assert(drop(fetchNow).nowFile(saves(fetchNow)[0].id, 1), "\"Fetch now\" on the waiting one");
            same(saves(fetchNow)[0].files.map(file => file.state), ["running", "running"], "… the second starts beside it");
        });
        then(fetchNow, "the second saved", () => saves(fetchNow)[0].files[1].state === "saved", () => {
            assertEqual(saves(fetchNow)[0].files[0].state, "running", "the stuck one still runs");
            _shell.run(["sh", "-c", "touch \"$1/state/fetch-release\"", "sh", fetchNow.dir], () => {});
        });
        then(fetchNow, "the stuck one finishes", () => savesIdle(fetchNow), () => {
            same(saves(fetchNow)[0].files.map(file => file.state), ["saved", "saved"], "both saved");
        });
        noSavesLeft(fetchNow);
        thenShell(fetchNow, "the folder", "ls -A \"$1/downloads\"; wc -c < \"$1/downloads/a.bin\"; ls -A \"$1/state/inbox\" | wc -l", "placed",
                  lines => same(lines, ["a.bin", "b.bin", "4000", "0"], "both in the folder, whole; the inbox emptied"));

        // ---- Changes run while a save holds; logout stops it ----
        const changeWhile = scenario("save-change", { env: Object.assign({ TS_FAKE_FETCH_STALL: "a.bin" }, operator),
                                                      setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/state/inbox/a.bin\""] });
        then(changeWhile, "listed", () => busReady(changeWhile) && changeWhile.client.canChange && drop(changeWhile).waitingCount === 1, () => {
            assert(drop(changeWhile).save("user"), "save");
        });
        then(changeWhile, "holding", () => saves(changeWhile)[0]?.files[0].bytes === 2000, () => {
            assert(changeWhile.client.disconnect("user"), "Disconnect while a save holds: runs");
        });
        then(changeWhile, "disconnected", () => !changeWhile.client.busy && changeWhile.client.status?.backendState === "Stopped", () => {
            assertEqual(saves(changeWhile)[0].files[0].state, "running", "the save goes on (the inbox is this computer's)");
            assert(changeWhile.client.connect("user"), "Connect while it holds: runs");
        });
        then(changeWhile, "connected", () => !changeWhile.client.busy && changeWhile.client.status?.backendState === "Running", () => {
            assertEqual(saves(changeWhile)[0].files[0].state, "running", "the save still goes on");
            assert(changeWhile.client.logout(), "log out");
            same([saves(changeWhile)[0].files[0].state, saves(changeWhile)[0].message], ["cancelled", "Stopped: account changed"],
                 "logging out stops the save (the inbox is the account's)");
        });
        noSavesLeft(changeWhile);
        noStagingLeft(changeWhile);
        thenShell(changeWhile, "the inbox", "ls -A \"$1/state/inbox\"; ls -A \"$1/downloads\" | wc -l", "inbox",
                  lines => same(lines, ["a.bin", "0"], "the file still waits in the inbox; nothing in the folder"));

        // ---- A save script killed outright (as with the shell gone): its fetch ends with it ----
        const killed = scenario("save-killed", { env: Object.assign({ TS_FAKE_FETCH_STALL: "a.bin" }, operator),
                                                 setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/state/inbox/a.bin\""] });
        then(killed, "listed", () => busReady(killed) && killed.client.canChange && drop(killed).waitingCount === 1, () => {
            assert(drop(killed).save("user"), "save");
        });
        // The script is the one of its processes whose parent is not one of them (its watcher
        // is a copy of it)
        thenShell(killed, "holding: KILL the script", [
            "until [ \"$(wc -c 2> /dev/null < \"$(ls -d \"$1\"/downloads/.tailscale-receiving.*)/part\" | tr -d ' ')\" = 2000 ]; do sleep 0.1; done",
            "for f in $(grep -lzx \"TS_FAKE_STATE_DIR=$1/state\" /proc/[0-9]*/environ 2> /dev/null); do p=${f%/environ}; p=${p#/proc/}; tr '\\0' ' ' < \"/proc/$p/cmdline\" 2> /dev/null | grep -q '^[^ ]*sh -c set -u' && echo \"$p\"; done > \"$1/scripts\"",
            "for p in $(cat \"$1/scripts\"); do parent=$(awk '/^PPid:/ { print $2 }' \"/proc/$p/status\"); grep -qx \"$parent\" \"$1/scripts\" || echo \"$p\"; done > \"$1/script\"",
            "for p in $(cat \"$1/script\"); do kill -KILL \"$p\" && echo killed; done"
        ].join("\n"), "killedLines", lines => same(lines, ["killed"], "one script killed"));
        then(killed, "the file failed", () => savesIdle(killed), () => {
            same([saves(killed)[0].files[0].state, saves(killed)[0].files[0].reason], ["failed", "Not saved"], "the run ended without its outcome: not saved");
        });
        noSavesLeft(killed);
        noStagingLeft(killed);
        thenShell(killed, "the inbox", "ls -A \"$1/state/inbox\"", "inbox", lines => same(lines, ["a.bin"], "the file still waits in the inbox"));

        // ---- The inbox removal does not answer: saved, its copy kept, nothing left running ----
        const hung = scenario("delete-hang", { deleteSeconds: 1, env: Object.assign({ TS_FAKE_DELETE_HANG: "1" }, operator),
                                               setup: [operatorPrefs, "printf 'data' > \"$1/state/inbox/a.txt\""] });
        then(hung, "listed", () => busReady(hung) && hung.client.canChange && drop(hung).waitingCount === 1, () => {
            assert(drop(hung).save("user"), "save");
        });
        then(hung, "saved", () => savesIdle(hung), () => {
            same([saves(hung)[0].files[0].state, drop(hung).saved[0]?.kept], ["saved", true], "saved, its inbox copy kept (the DELETE timed out)");
        });
        noSavesLeft(hung);
        thenShell(hung, "folder and inbox", "ls -A \"$1/downloads\"; echo ---; ls -A \"$1/state/inbox\"", "placed",
                  lines => same(lines, ["a.txt", "---", "a.txt"], "the file in the folder; the copy still in the inbox"));
        logs(hung, "the removal", () => {
            assertEqual(count(hung.logLines, /^curl -sS --fail --max-time 1 --unix-socket \S+ -X DELETE /), 1, "the DELETE under curl's own limit");
            assertEqual(count(hung.logLines, /^curl .*--max-time.* -o /), 0, "… the fetch under none");
        });

        // ---- A file's "×" after the rename (the removal holding): the late outcome line wins, "Saved" ----
        const lateSaved = scenario("skip-after-rename", { spyRunner: true, deleteSeconds: 30, env: Object.assign({ TS_FAKE_DELETE_HANG: "1" }, operator),
                                                          setup: [operatorPrefs, "printf 'data' > \"$1/state/inbox/a.txt\""] });
        then(lateSaved, "listed", () => busReady(lateSaved) && lateSaved.client.canChange && drop(lateSaved).waitingCount === 1, () => {
            assert(drop(lateSaved).save("user"), "save");
        });
        // The file is in the folder and the DELETE holds (TS_FAKE_DELETE_HANG): past the rename
        thenShellUntil(lateSaved, "renamed, the removal holding",
            "[ -f \"$1/downloads/a.txt\" ] && grep -q -- '-X DELETE' \"$1/log\" && echo placed || echo no", "placed", "placed", () => {
            assertEqual(saves(lateSaved)[0].files[0].state, "running", "the file still runs (its outcome line not written yet)");
            const row = fileRowOf(lateSaved, "a.txt");
            assert(shown(row?.cancel), "its \"×\" offered");
            row.cancel.clicked();
            assertEqual(saves(lateSaved)[0].files[0].state, "skipped", "the \"×\" answered: stopped at once");
        });
        then(lateSaved, "the late outcome", () => saves(lateSaved)[0].files[0].state === "saved", () => {
            same([fileRowOf(lateSaved, "a.txt")?.state, drop(lateSaved).saved[0]?.outcome, drop(lateSaved).saved[0]?.kept], ["Saved", "saved", true],
                 "the line printed after the stop counts: \"Saved\", its inbox copy kept (the DELETE stopped)");
            const save = lateSaved.spy.runs.find(run => run.argv[0] === "sh" && run.argv[2] === TaildropTransferRules.saveFileScript);
            same([save?.timeoutMs, save?.endWithShell, save?.outputAfterCancel], [0, true, true], "the save: no limit, ends with the shell, its output after a cancel kept");
            const stream = lateSaved.spy.runs.find(run => run.argv.some(part => String(part).includes("watch-ipn-bus")));
            same([stream?.timeoutMs, stream?.endWithShell, stream?.outputAfterCancel], [0, true, false], "the event stream: no limit, ends with the shell");
            assert(lateSaved.spy.runs.filter(run => run.timeoutMs > 0).every(run => !run.endWithShell && !run.outputAfterCancel), "runs under a limit: neither");
        });
        noSavesLeft(lateSaved);
        noStagingLeft(lateSaved);
        thenShell(lateSaved, "folder and inbox", "ls -A \"$1/downloads\"; echo ---; ls -A \"$1/state/inbox\"", "placed2",
                  lines => same(lines, ["a.txt", "---", "a.txt"], "the file in the folder; its copy still in the inbox"));

        // ---- While the account changes no save starts; the waiting list is read again after ----
        const account = scenario("save-account-change", { env: operator, setup: [operatorPrefs, "printf 'x' > \"$1/state/inbox/a.txt\""] });
        then(account, "listed", () => busReady(account) && account.client.canChange && drop(account).waitingCount === 1, () => {
            drop(account).refreshWaiting();
            assert(account.client.logout(), "log out (a listing still on its way)");
            assertEqual(drop(account).waitingCount, -1, "… the waiting list forgotten");
            assert(!drop(account).save("user"), "a save meanwhile: refused");
            assertEqual(drop(account).saveError, "Account is changing", "… told so");
            same(saves(account), [], "… nothing started");
            const button = findAll(sectionOf(account), "taildropSave")[0];
            assert(button && !button.available, "… the page's Save off");
            account.staleSeen = false;
        });
        then(account, "the change over", () => {
            if (account.client.busy && drop(account).waitingKnown)
                account.staleSeen = true;
            return !account.client.busy && account.client.operation === "" && drop(account).waitingKnown;
        }, () => {
            assert(!account.staleSeen, "no listing from before the change counted while it ran");
            assertEqual(drop(account).waitingCount, 1, "the waiting list read again after it");
        });
        logs(account, "no save ran", () => assertEqual(count(account.logLines, /files\/a\.txt/), 0, "no fetch, no DELETE"));

        // ---- The folder is a link: refused, nothing taken from the inbox ----
        const linked = scenario("folder-link", { env: operator, setup: [operatorPrefs,
            "printf 'x' > \"$1/state/inbox/a.txt\"", "mkdir \"$1/elsewhere\"", "rmdir \"$1/downloads\"", "ln -s \"$1/elsewhere\" \"$1/downloads\""] });
        then(linked, "listed", () => busReady(linked) && drop(linked).waitingCount === 1, () => assert(drop(linked).save("user"), "save"));
        then(linked, "refused", () => savesIdle(linked) && drop(linked).saveError !== "", () => {
            assertEqual(drop(linked).saveError, "Folder not found", "a link as the folder: refused");
            assertEqual(drop(linked).waitingCount, 1, "… the file still waiting");
        });
        thenShell(linked, "nothing written", "ls -A \"$1/elsewhere\" | wc -l", "written", lines => same(lines, ["0"], "nothing written through the link"));

        // ---- Taildrop off on this computer: the file running goes on, the files not started are
        // cancelled; nothing sent, notified or saved by itself, names left alone stay so; Save by
        // hand; on again, what came meanwhile announced once and not auto-saved, auto-save for
        // what arrives after ----
        const off = scenario("taildrop-off", { env: Object.assign({ TS_FAKE_SEND_DELAY: "2" }, operator),
                                                setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/off-big.bin\"", "printf 'x' > \"$1/files/off-c.txt\""] });
        const offNotices = () => (ModuleTestKit.notified ?? []).filter(notice => /^(File|\d+ files) received$/.test(notice.summary) && /off-/.test(notice.body ?? ""));
        const arrive = (name, time) => _shell.run(["sh", "-c", "printf 'data' > \"$1/state/inbox/$3\" && printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", off.dir,
                                                   arriveLine(name, 4).replace("10:00:00", time), name], () => {});
        then(off, "devices read", () => busReady(off) && off.client.canChange && drop(off).targets.length > 0 && drop(off).waitingCount === 0, () => {
            drop(off).setAutoSave(true);
            assert(drop(off).enabled && drop(off).autoSave, "on by default, auto-save on");
            assert(drop(off).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [off.dir + "/files/off-big.bin", off.dir + "/files/off-c.txt"], origin: "page" }),
                   "a send of two files");
            assert(drop(off).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [off.dir + "/files/off-c.txt"], origin: "ipc" }), "… a second send queued behind it");
            drop(off).addPaths(off.dir + "/files/off-c.txt");
        });
        then(off, "the first file runs", () => sends(off).length === 2 && sends(off)[1].files[0].state === "running" && sends(off)[0].checking !== true, () => {
            assert(shown(inRow(deviceRowOf(off, "nPEER4CNTRL"), "tailscalePopupSend")), "on: the popup's \"Send file…\"");
            assertEqual(drop(off).setEnabled(false), "", "Taildrop turned off");
            same([drop(off).enabled, drop(off).autoSave, drop(off)._autoSaveSetting], [false, false, true], "off: auto-save does not run, its setting kept");
            const [second, first] = sends(off);
            same([first.files.map(file => file.state), first.message], [["running", "cancelled"], TaildropTransferRules.offStopMessage],
                 "the file running goes on, the one not started cancelled, the line says why");
            same([second.files.map(file => file.state), TaildropTransferRules.transferText(second)], [["cancelled"], "Stopped: Taildrop off"], "… the send queued behind: cancelled");
            assert(!drop(off).nowFile(first.id, 1), "… \"Send now\" refused");
            same(drop(off).chosen, [], "… the page's chosen files dropped");
            assert(!drop(off).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [off.dir + "/files/off-c.txt"], origin: "ipc" }), "a send (IPC) refused");
            assertEqual(drop(off).sendError, "Taildrop is off", "… with the reason");
            assertEqual(sends(off).length, 2, "… no transfer made");
            assert(!drop(off).chooseForPopup("nPEER4CNTRL"), "… the popup's chooser not opened");
            assert(!shown(inRow(deviceRowOf(off, "nPEER4CNTRL"), "tailscalePopupSend")), "… the popup has no \"Send file…\"");
            assert(!drop(off).setAutoSave(false), "… the auto-save switch does nothing");
            drop(off)._autoTried = ["left-alone.txt"];
            arrive("off-photo.jpg", "10:01:00");
        });
        then(off, "the arrival counted", () => drop(off).waitingCount === 1, () => {
            assertEqual(drop(off).off.summary, "Off · 1 in inbox", "the page says the file waits in the inbox");
            same([shown(findAll(popupOf(off), "tailscalePopupWaiting")[0]), shown(findAll(popupOf(off), "tailscalePopupSave")[0])], [true, true],
                 "… the popup its count, with Save");
            same(drop(off)._autoTried, ["left-alone.txt"], "… the names left alone stay so");
        });
        then(off, "the running file finishes", () => stateOf(sends(off)[1]) === "cancelled" && sends(off)[1].files[0].state === "sent", () => {
            same([drop(off).notices.length, offNotices().length], [0, 0], "off: the arrival made no notification");
            same([drop(off).autoRuns, saves(off).length, drop(off).waitingCount], [0, 0, 1], "… nothing saved by itself, the file waits");
            assert(drop(off).save("user"), "Save by hand");
        });
        then(off, "saved by hand", () => savesIdle(off) && drop(off).waitingCount === 0 && drop(off).saved.some(item => item.name === "off-photo.jpg" && item.outcome === "saved"), () => {
            same(drop(off).saved.find(item => item.name === "off-photo.jpg").savedAs, "off-photo.jpg", "saved into the folder");
            arrive("off-doc.txt", "10:02:00");
        });
        then(off, "a second arrival counted", () => drop(off).waitingCount === 1, () => {
            same([drop(off).notices.length, drop(off).autoRuns], [0, 0], "off: again no notification, no auto-save");
            assertEqual(drop(off).setEnabled(true), "", "Taildrop on again");
            same([drop(off).enabled, drop(off).autoSave], [true, true], "on again: auto-save as it was");
        });
        then(off, "what came meanwhile announced", () => drop(off).notices.length === 1, () => {
            same(drop(off).notices[0], { names: ["off-doc.txt"], actions: ["save"] }, "one notification naming the file that came while off, with Save");
            same(offNotices().map(notice => [notice.summary, notice.body]), [["File received", "off-doc.txt"]], "… as the shell shows it");
        });
        waitMs(off, 1000);
        then(off, "not saved by itself", () => true, () => {
            same([drop(off).autoRuns, drop(off).waitingCount], [0, 1], "what came while off: not auto-saved");
            arrive("off-new.txt", "10:03:00");
        });
        then(off, "a new arrival saved by itself", () => savesIdle(off) && drop(off).saved.some(item => item.name === "off-new.txt" && item.outcome === "saved"), () => {
            same([drop(off).autoRuns, drop(off).waiting.map(file => file.name)], [1, ["off-doc.txt"]], "auto-save: the new file only, the earlier one still waits");
            assert(drop(off).save("user"), "Save by hand");
        });
        then(off, "all saved", () => savesIdle(off) && drop(off).waitingCount === 0, () => {});
        noSendsLeft(off);
        noSavesLeft(off);

        // ---- Auto-save: from an arrival, no loop; never "overwrite"; giving the operator up ----
        const auto = scenario("auto-save", { env: operator, setup: [operatorPrefs, "printf 'mine' > \"$1/downloads/note.txt\""] });
        then(auto, "the operator", () => busReady(auto) && auto.client.canChange && drop(auto).waitingCount === 0, () => {
            drop(auto).setConflict("overwrite");
            drop(auto).setAutoSave(true);
            assert(drop(auto).autoSave, "auto-save on");
            assertEqual(drop(auto).autoConflict, "rename", "… with \"overwrite\" chosen it keeps both");
            _shell.run(["sh", "-c", "printf 'auto' > \"$1/state/inbox/note.txt\" && printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", auto.dir, arriveLine("note.txt", 4)], () => {});
        });
        then(auto, "saved by itself", () => drop(auto).saved.some(item => item.outcome === "saved" && item.savedAs === "note (1).txt") && savesIdle(auto), () => {
            same(drop(auto).notices[0].actions, [], "the notice has no Save while saving is automatic");
            assertEqual(drop(auto).autoRuns, 1, "one run for one arrival");
            // A folder set from outside that is not usable: said under "Save to", auto-save held
            auto.module.setValue("taildropFolder", "relative/in");
            same([drop(auto).folderIsDefault, drop(auto).autoSave, drop(auto)._autoSaveSetting], [true, false, true],
                 "a folder that is not absolute (a settings row, a profile): the default folder used, auto-save held");
            const section = _pageSectionComponent.createObject(null, { client: auto.client });
            const note = findAll(section, "taildropFolderNote")[0];
            same([note.visible, note.text], [true, "Save to: not an absolute path — saving to downloads"], "… said under \"Save to\"");
            auto.module.setValue("taildropFolder", "");
            same([drop(auto).autoSave, note.visible], [true, false], "fixed: auto-save on again, no note");
            section.destroy();
            drop(auto).setConflict("skip");
        });
        thenShell(auto, "not replaced", "cat \"$1/downloads/note.txt\"", "mine", lines => same(lines, ["mine"], "auto-save never replaced the existing file"));
        // A name taken with "skip": tried once, left, not retried
        then(auto, "skip arrives", () => true, () => {
            _shell.run(["sh", "-c", "printf 'again' > \"$1/state/inbox/note.txt\" && printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", auto.dir,
                        arriveLine("note.txt", 5).replace("10:00:00", "10:01:00")], () => {});
        });
        then(auto, "left once", () => drop(auto).autoRuns === 2 && savesIdle(auto) && drop(auto).saved[0]?.outcome === "left", () => {});
        waitMs(auto, 1500);
        then(auto, "no retry", () => true, () => {
            assertEqual(drop(auto).autoRuns, 2, "a file left is not tried again (no loop)");
            assertEqual(drop(auto).saved.filter(item => item.outcome === "left").length, 1, "… one line for it");
            drop(auto).setFolder(auto.dir + "/missing");
            _shell.run(["sh", "-c", "printf 'b' > \"$1/state/inbox/b.txt\" && printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", auto.dir, arriveLine("b.txt", 1)], () => {});
        });
        then(auto, "folder error", () => drop(auto).autoRuns === 3 && savesIdle(auto) && drop(auto).saveError !== "", () => {
            assertEqual(drop(auto).saveError, "Folder not found", "a missing folder: one message");
        });
        waitMs(auto, 1500);
        then(auto, "no storm", () => true, () => {
            assertEqual(drop(auto).autoRuns, 3, "… and no retry");
            assert(auto.client.giveUpOperator(), "give the operator up");
        });
        then(auto, "no longer the operator", () => !auto.client.busy && !auto.client.canChange, () => {
            assert(!drop(auto).canSave && !drop(auto).canSend, "Taildrop no longer offered");
        });
        logs(auto, "after giving up", () => {
            assertEqual(count(auto.logLines, /^set --operator=$/), 1, "`set --operator=` (empty), plainly");
            assertEqual(auto.pkexecLines.length, 0, "… the operator needs no pkexec for it");
        });
        // ---- The bar popup: the shell's chooser, a row under the device, Send, progress ----
        // (one chooser for the whole shell: only this scenario asks for it)
        const pop = scenario("popup", { env: Object.assign({ TS_FAKE_SEND_DELAY: "1" }, operator), setup: [operatorPrefs,
            "head -c 4000 /dev/zero > \"$1/files/one.bin\"", "head -c 4000 /dev/zero > \"$1/files/two.bin\"", "mkdir \"$1/elsewhere\""] });
        const peer = "nPEER4CNTRL";
        then(pop, "devices read", () => busReady(pop) && pop.client.canChange && drop(pop).targets.length > 0 && deviceRowOf(pop, peer) !== null, () => {
            assert(!shown(sendRowOf(pop, peer)), "no row under the device before anything is chosen");
            pop.calls = chooserCalls().length;
            const button = inRow(deviceRowOf(pop, peer), "tailscalePopupSend");
            assert(shown(button), "the device's \"Send file…\" offered");
            // The page's row of the same device: no "Send file…" (the page sends from its section)
            const pageRow = _deviceRowComponent.createObject(null, { client: pop.client, device: pop.client.devices.find(device => device.id === peer) ?? null });
            assert(pageRow.device !== null && shown(inRow(pageRow, "tailscalePing")), "the page's row of the device, built");
            assert(!labelled(pageRow, "Send file…"), "… without \"Send file…\"");
            pageRow.destroy();
            button.clicked();
            const calls = chooserCalls();
            assertEqual(calls.length, pop.calls + 1, "\"Send file…\": the shell's chooser asked once");
            same([calls[calls.length - 1].mode, calls[calls.length - 1].title], ["openMany", "Files to send"], "… for several files, titled");
            assertEqual(pop.module.settingsOpened, 0, "… the settings window not opened");
            assertEqual(ModuleTestKit.cancelChooser("tailscale"), "", "the user closes the chooser");
        });
        then(pop, "closed: no row", () => !ModuleTestKit.chooserOpen, () => {
            same(drop(pop).popupChoices[peer] ?? [], [], "nothing chosen");
            assert(!shown(sendRowOf(pop, peer)), "… no row");
            // The session locked: nothing opens, no row
            ModuleTestKit.setChooserLocked(true);
            assert(drop(pop).chooseForPopup(peer), "asked while locked");
        });
        then(pop, "locked: no row", () => !ModuleTestKit.chooserOpen, () => {
            same(drop(pop).popupChoices[peer] ?? [], [], "locked: nothing chosen");
            assert(!shown(sendRowOf(pop, peer)), "… no row");
            ModuleTestKit.setChooserLocked(false);
            assert(drop(pop).chooseForPopup(peer), "asked again");
            assert(ModuleTestKit.chooserOpen, "… open");
            // A lock while it is open closes it
            ModuleTestKit.setChooserLocked(true);
        });
        then(pop, "a lock closed it: no row", () => !ModuleTestKit.chooserOpen, () => {
            same(drop(pop).popupChoices[peer] ?? [], [], "closed by a lock: nothing chosen");
            assert(!shown(sendRowOf(pop, peer)), "… no row");
            ModuleTestKit.setChooserLocked(false);
            pop.calls = chooserCalls().length;
            inRow(deviceRowOf(pop, peer), "tailscalePopupSend").clicked();
            inRow(deviceRowOf(pop, peer), "tailscalePopupSend").clicked();
            assertEqual(chooserCalls().length, pop.calls + 1, "two clicks before an answer: one chooser");
            assertEqual(ModuleTestKit.answerChooser("tailscale", [pop.dir + "/files/one.bin"]), "", "one file chosen");
        });
        then(pop, "one file: its row", () => (drop(pop).popupChoices[peer] ?? []).length === 1 && shown(sendRowOf(pop, peer)), () => {
            const row = sendRowOf(pop, peer);
            assertEqual(inRow(row, "taildropPopupFiles").text, "one.bin", "the row names the file");
            assert(shown(inRow(row, "taildropPopupSend")) && inRow(row, "taildropPopupSend").available, "… Send offered");
            assert(shown(inRow(row, "taildropPopupDrop")), "… and \"×\"");
            assert(!shown(inRow(row, "taildropPopupProgress")), "… no bar before Send");
            assertEqual(pop.module.settingsOpened, 0, "the settings window never opened");
            same(drop(pop).chosen, [], "the page's list untouched");
            inRow(row, "taildropPopupDrop").clicked();
            same(drop(pop).popupChoices[peer] ?? [], [], "\"×\": the choice dropped");
            assert(!shown(sendRowOf(pop, peer)), "… the row gone");
            inRow(deviceRowOf(pop, peer), "tailscalePopupSend").clicked();
            assertEqual(ModuleTestKit.answerChooser("tailscale", [pop.dir + "/files/one.bin", pop.dir + "/files/two.bin"]), "", "two files chosen");
        });
        then(pop, "two files: one row", () => (drop(pop).popupChoices[peer] ?? []).length === 2 && shown(sendRowOf(pop, peer)), () => {
            const row = sendRowOf(pop, peer);
            assertEqual(inRow(row, "taildropPopupFiles").text, "2 files", "several: \"2 files\"");
            assertEqual(inRow(row, "taildropPopupSend").tooltip, "one.bin, two.bin", "… the names on the Send button's tooltip");
            inRow(row, "taildropPopupSend").clicked();
            same(drop(pop).popupChoices[peer] ?? [], [], "Send: the choice became the send");
            same([drop(pop).transfers[0]?.origin, popSend(pop, peer) !== null], ["popup", true], "… the popup's send");
        });
        then(pop, "the bar moves", () => {
            const fraction = sendRowOf(pop, peer)?.row?.state?.fraction ?? -1;
            return popSend(pop, peer)?.state === "sending" && fraction > 0 && fraction < 1;
        }, () => {
            const row = sendRowOf(pop, peer);
            assertEqual(row.row.state.kind, "sending", "while it runs: the send's line");
            assert(shown(inRow(row, "taildropPopupProgress")), "… the progress bar");
            assert(/^\d+ %$/.test(inRow(row, "taildropPopupState").text), "… the share sent: " + inRow(row, "taildropPopupState").text);
            assert(shown(inRow(row, "taildropPopupCancel")), "… Cancel");
            assert(!shown(inRow(row, "taildropPopupSend")) && !shown(inRow(row, "taildropPopupDrop")), "… no Send, no \"×\"");
            const bar = inRow(row, "taildropPopupProgress");
            assert(bar.value > 0 && bar.value < 1, "… the bar filled part way: " + bar.value);
            assertEqual(bar.kind, "normal", "… in the normal colour");
        });
        then(pop, "sent", () => popSend(pop, peer)?.state === "done", () => {
            const row = sendRowOf(pop, peer);
            same([row.row.state.kind, inRow(row, "taildropPopupState").text], ["result", "Sent"], "the row says sent");
            same([shown(inRow(row, "taildropPopupProgress")), inRow(row, "taildropPopupProgress").kind, inRow(row, "taildropPopupProgress").value], [true, "success", 1],
                 "… the bar full, in the success colour");
            assert(shown(inRow(row, "taildropPopupClear")) && !shown(inRow(row, "taildropPopupCancel")), "… \"×\" to clear it, no Cancel");
            assertEqual(pop.module.settingsOpened, 0, "… the settings window never opened");
            inRow(row, "taildropPopupClear").clicked();
            assert(!shown(sendRowOf(pop, peer)), "\"×\": the row gone");
            // The received-files folder through the chooser
            pop.calls = chooserCalls().length;
            assert(drop(pop).chooseFolder(), "the folder's \"Choose…\"");
            const call = chooserCalls()[pop.calls];
            same([call?.mode, call?.title], ["folder", "Save received files to"], "… the shell's chooser, for a folder");
            assertEqual(ModuleTestKit.answerChooser("tailscale", [pop.dir + "/elsewhere"]), "", "a folder chosen");
        });
        then(pop, "the folder taken", () => drop(pop).folder === pop.dir + "/elsewhere", () => {
            assert(!drop(pop).folderIsDefault, "the chosen folder is the setting");
        });
        thenShell(pop, "what arrived", "ls \"$1/state/sent\"", "arrived", lines => same(lines, ["one.bin", "two.bin"], "both files sent"));
        logs(pop, "after the popup's send", () => {
            assertEqual(count(pop.logLines, new RegExp("^file cp -- " + rx(pop.dir + "/files/one.bin") + " 100\\.64\\.0\\.4:$")), 1, "one `file cp` per file, as the user");
            assertEqual(count(pop.logLines, new RegExp("^file cp -- " + rx(pop.dir + "/files/two.bin") + " 100\\.64\\.0\\.4:$")), 1, "… for the second too");
            assertEqual(pop.pkexecLines.length, 0, "never through pkexec");
        });

        // ---- "Save in…" (auto-save off), on the same scenario: the shell has one chooser ----
        then(pop, "files arrive", () => savesIdle(pop) && drop(pop).waitingKnown, () => {
            pop.notified = pop.module.notifyCalls.length;
            const line = JSON.stringify({ IncomingFiles: [
                { Name: "in-one.txt", Started: "2026-11-16T10:02:00Z", DeclaredSize: 6, Received: 6, Done: true },
                { Name: "in-two.txt", Started: "2026-11-16T10:02:00Z", DeclaredSize: 6, Received: 6, Done: true }], FilesWaiting: {} });
            _shell.run(["sh", "-c", "mkdir \"$1/chosen\" && printf 'in one' > \"$1/state/inbox/in-one.txt\" && printf 'in two' > \"$1/state/inbox/in-two.txt\" "
                        + "&& printf '%s\\n' \"$2\" >> \"$1/bus.jsonl\"", "sh", pop.dir, line], () => {});
        });
        then(pop, "the arrival offers Save and Save in…", () => pop.module.notifyCalls.length > pop.notified && drop(pop).waitingCount === 2, () => {
            const recorded = (ModuleTestKit.notified ?? []).filter(notice => notice.body === "in-one.txt\nin-two.txt");
            same(recorded.map(notice => [notice.summary, notice.actions]), [["2 files received", ["Save", "Save in…"]]],
                 "the notification's actions (the kit's record): Save and Save in…");
            same(drop(pop).notices[drop(pop).notices.length - 1].actions, ["save", "saveIn"], "… one each");
            const call = pop.module.notifyCalls[pop.module.notifyCalls.length - 1];
            pop.arrivalCall = call;
            pop.calls = chooserCalls().length;
            call.options.actions.find(action => action.id === "saveIn").onTriggered();
            const asked = chooserCalls()[pop.calls];
            same([chooserCalls().length, asked?.mode, asked?.title, asked?.startDirectory], [pop.calls + 1, "folder", "Save received files in", pop.dir + "/elsewhere"],
                 "its \"Save in…\": the shell's chooser, for a folder, starting in the settings' folder");
            pop.saveCount = saves(pop).length;
            assertEqual(ModuleTestKit.answerChooser("tailscale", [pop.dir + "/chosen"]), "", "another folder chosen");
        });
        then(pop, "saved there", () => savesIdle(pop) && drop(pop).waitingCount === 0, () => {
            const files = saves(pop)[0].files;
            same(files.map(file => [file.name, file.state, file.folder]).sort(), [["in-one.txt", "saved", pop.dir + "/chosen"], ["in-two.txt", "saved", pop.dir + "/chosen"]],
                 "both saved, into the chosen folder");
            same([drop(pop).folder, drop(pop).folderIsDefault], [pop.dir + "/elsewhere", false], "… the settings' folder unchanged");
            assertEqual(drop(pop).saveError, "", "… no error");
        });
        noSavesLeft(pop);
        thenShell(pop, "the chosen folder", "ls -A \"$1/chosen\"; echo '--'; ls -A \"$1/elsewhere\"; echo '--'; ls -A \"$1/state/inbox\"; echo '--'; cat \"$1/chosen/in-one.txt\"",
                  "chosenLines", lines => {
            same(lines, ["in-one.txt", "in-two.txt", "--", "--", "--", "in one"],
                 "the files in the chosen folder (no staging folder left), none in the settings' folder, Tailscale's inbox emptied");
        });
        then(pop, "another file", () => true, () => {
            _shell.run(["sh", "-c", "printf 'three' > \"$1/state/inbox/in-three.txt\"", "sh", pop.dir], () => {
                drop(pop).refreshWaiting();
                pop.thirdWritten = true;
            });
        });
        then(pop, "listed", () => pop.thirdWritten === true && drop(pop).waitingCount === 1, () => {
            // The list not read when asked: refused at once, no chooser
            pop.calls = chooserCalls().length;
            drop(pop).waitingKnown = false;
            assert(!drop(pop).saveIn("user"), "Save in… with the list not read: refused");
            same([chooserCalls().length, drop(pop).saveError], [pop.calls, "Not read yet"], "… before any chooser, said");
        });
        then(pop, "read again", () => drop(pop).waitingKnown && drop(pop).waitingCount === 1, () => {
            // Auto-save turned on after the notification was posted (set directly: nothing is
            // saved by it here)
            drop(pop)._autoSaveSetting = true;
            assert(!drop(pop).saveIn("user"), "auto-save on: a Save in… not offered now is refused");
            same([chooserCalls().length, drop(pop).saveError], [pop.calls, "Saved automatically"], "… no chooser, said why");
            pop.arrivalCall.options.actions.find(action => action.id === "saveIn").onTriggered();
            assertEqual(chooserCalls().length, pop.calls + 1, "the earlier notification's \"Save in…\" still acts: the chooser asked");
            drop(pop)._autoSaveSetting = false;
            assertEqual(ModuleTestKit.cancelChooser("tailscale"), "", "… closed");
        });
        then(pop, "the panel's Save in…", () => !ModuleTestKit.chooserOpen, () => {
            const section = sectionOf(pop);
            const buttons = ["taildropSave", "taildropSaveIn"].map(name => findAll(section, name)[0]);
            same(buttons.map(button => [shown(button), button.label, button.available]), [[true, "Save", true], [true, "Save in…", true]],
                 "the panel: Save and Save in… for the waiting file");
            pop.calls = chooserCalls().length;
            buttons[1].clicked();
            assertEqual(chooserCalls().length, pop.calls + 1, "its \"Save in…\": the chooser asked");
            assertEqual(ModuleTestKit.cancelChooser("tailscale"), "", "the user closes it");
        });
        then(pop, "closed: nothing saved", () => !ModuleTestKit.chooserOpen, () => {
            same([saves(pop).length, saves(pop)[0].files.length, drop(pop).waitingCount, drop(pop).saveError], [pop.saveCount + 1, 2, 1, ""],
                 "closed: no save, the file still waiting, nothing to say");
            // Locked: nothing opens, and that is said (told apart from a close)
            ModuleTestKit.setChooserLocked(true);
            assert(drop(pop).saveIn("user"), "Save in… while locked");
        });
        then(pop, "locked: said", () => drop(pop).saveError !== "", () => {
            same([drop(pop).saveError, saves(pop)[0].files.length, drop(pop).waitingCount], ["Screen locked, nothing saved", 2, 1], "locked: nothing saved, and said");
            ModuleTestKit.setChooserLocked(false);
            const button = inRow(popupOf(pop), "tailscalePopupSaveIn");
            same([shown(button), button.label, shown(inRow(popupOf(pop), "tailscalePopupSave"))], [true, "Save in…", true], "the popup: Save and Save in…");
            pop.calls = chooserCalls().length;
            button.clicked();
            assert(ModuleTestKit.chooserOpen && chooserCalls().length === pop.calls + 1, "its \"Save in…\": the chooser open");
            assertEqual(drop(pop).saveError, "", "… the earlier note gone");
            // The account changes before the answer: the answer is late, and loses
            assert(pop.client.logout(), "log out while the chooser is open");
            assertEqual(pop.client.operation, "logout", "… the account changing");
            assertEqual(ModuleTestKit.answerChooser("tailscale", [pop.dir + "/chosen"]), "", "the folder chosen after the account changed");
        });
        then(pop, "the logout over", () => pop.client.operation === "" && !pop.client.busy, () => {
            same([saves(pop)[0].files.length, drop(pop).saving, drop(pop).saveError], [2, false, ""], "the late answer saved nothing, said nothing");
        });
        thenShell(pop, "nothing moved", "ls -A \"$1/chosen\"; echo '--'; ls -A \"$1/state/inbox\"", "lateLines",
                  lines => same(lines, ["in-one.txt", "in-two.txt", "--", "in-three.txt"], "the chosen folder as before, the file still in Tailscale's inbox"));

        // ---- The popup's send cancelled, and one that fails (the choice given directly: the chooser is the scenario above's) ----
        const popCancel = scenario("popup-cancel", { env: Object.assign({ TS_FAKE_SEND_DELAY: "3" }, operator), setup: [operatorPrefs, "printf 'abc' > \"$1/files/a.txt\""] });
        then(popCancel, "devices read", () => busReady(popCancel) && popCancel.client.canChange && deviceRowOf(popCancel, peer) !== null, () => {
            drop(popCancel).popupChoices = { [peer]: [popCancel.dir + "/files/a.txt"] };
            inRow(sendRowOf(popCancel, peer), "taildropPopupSend").clicked();
        });
        then(popCancel, "sending", () => popSend(popCancel, peer)?.state === "sending" && shown(inRow(sendRowOf(popCancel, peer), "taildropPopupCancel")), () => {
            inRow(sendRowOf(popCancel, peer), "taildropPopupCancel").clicked();
            const row = sendRowOf(popCancel, peer);
            same([row.row.state.kind, inRow(row, "taildropPopupState").text], ["result", "Cancelled"], "Cancel: the row says cancelled");
            assert(!shown(inRow(row, "taildropPopupProgress")), "… no bar");
        });
        const popFail = scenario("popup-fail", { env: Object.assign({ TS_FAKE_SEND_FAIL: "1" }, operator), setup: [operatorPrefs, "printf 'abc' > \"$1/files/a.txt\""] });
        then(popFail, "devices read", () => busReady(popFail) && popFail.client.canChange && deviceRowOf(popFail, peer) !== null, () => {
            drop(popFail).popupChoices = { [peer]: [popFail.dir + "/files/missing.txt"] };
            inRow(sendRowOf(popFail, peer), "taildropPopupSend").clicked();
        });
        then(popFail, "nothing to send", () => popSend(popFail, peer)?.state === "failed", () => {
            const row = sendRowOf(popFail, peer);
            assertEqual(inRow(row, "taildropPopupState").text, "Nothing to send · Not found", "a missing file: the row says why");
            assertEqual(inRow(row, "taildropPopupSent").text, "missing.txt", "… naming it");
            drop(popFail).popupChoices = { [peer]: [popFail.dir + "/files/a.txt"] };
            same([sendRowOf(popFail, peer).row.choice?.label, sendRowOf(popFail, peer).row.state?.kind], ["a.txt", "result"], "a new choice shows beside the result");
            inRow(sendRowOf(popFail, peer), "taildropPopupSend").clicked();
        });
        then(popFail, "failed", () => popSend(popFail, peer)?.state === "failed" && popSend(popFail, peer).files.some(file => file.ok), () => {
            const row = sendRowOf(popFail, peer);
            assertEqual(row.row.state.tone, "danger", "the daemon's failure: in danger");
            assertEqual(drop(popFail).transfers.filter(transfer => TaildropTransferRules.shownIn(transfer, "popup")).length, 1, "… the earlier result gave way to it in the popup");
            same([shown(inRow(row, "taildropPopupProgress")), inRow(row, "taildropPopupProgress").kind], [true, "danger"], "… the bar in danger");
            assert(inRow(row, "taildropPopupState").text !== "" && inRow(row, "taildropPopupState").text !== "Sent", "… with its reason: " + inRow(row, "taildropPopupState").text);
        });
        // ---- Progress notifications: none for a short send, one for a long one ----
        const noteShort = scenario("note-short", { env: operator, setup: [operatorPrefs, "printf 'x' > \"$1/files/note-short.txt\""] });
        then(noteShort, "devices read", () => busReady(noteShort) && noteShort.client.canChange && drop(noteShort).targets.length > 0, () => {
            assert(drop(noteShort).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [noteShort.dir + "/files/note-short.txt"], origin: "page" }), "a short send");
        });
        then(noteShort, "sent", () => stateOf(sends(noteShort)[0]) === "done", () => {
            assert(Date.now() - sends(noteShort)[0].startedAt < drop(noteShort).notifyAfterMs, "it ended within 3 s");
            assert(!noteShownFor("note-short.txt"), "no progress notification for it");
            same(Object.keys(drop(noteShort)._notes), [], "… no handle kept");
        });

        // "On screen until done" (the default): whileRunning; updates only when what it shows
        // changes; done announced; closed when the transfer leaves the list
        const noteStay = scenario("note-stay", { env: Object.assign({ TS_FAKE_SEND_DELAY: "2" }, operator), setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/note-stay.bin\""] });
        noteStay.noteName = "note-stay.bin";
        then(noteStay, "devices read", () => busReady(noteStay) && noteStay.client.canChange && drop(noteStay).targets.length > 0, () => {
            assert(drop(noteStay).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [noteStay.dir + "/files/note-stay.bin"], origin: "page" }), "a long send");
        });
        then(noteStay, "shown", () => noteRecords(noteStay).length > 0, () => {
            const show = noteRecords(noteStay)[0];
            assert(Date.now() - sends(noteStay)[0].startedAt >= drop(noteStay).notifyAfterMs, "shown once it ran 3 s");
            same([show.kind, show.toast, show.expireTime, show.format, show.announce, show.actions], ["show", "whileRunning", 0, "plain", 0, []],
                 "\"stay\": its toast stays while it runs, plain text, nothing announced");
            assert(/^Sending 1 file to \S/.test(show.summary), "… \"Sending 1 file to <device>\": " + show.summary);
            assertEqual(stateOf(sends(noteStay)[0]), "running", "… while the transfer runs");
        });
        then(noteStay, "done", () => noteRecords(noteStay).some(record => record.state === "done"), () => {
            const records = noteRecords(noteStay);
            const done = records.find(record => record.state === "done");
            same([done.progress, done.announce, done.expireTime], [100, 1, -1], "done: full, announced, its toast then for the user's time");
            assert(/^Sent to \S/.test(done.summary), "… \"Sent to <device>\": " + done.summary);
            assertEqual(records.filter(record => record.kind === "show").length, 1, "one notification for the transfer");
            assert(records.every((record, index) => index === 0 || noteContent(record) !== noteContent(records[index - 1]) || record.announce !== records[index - 1].announce),
                   "an update only when what it shows changes: " + records.map(noteContent).join(" | "));
            assert(records.length <= 4, "… a few records for the whole send: " + records.length);
            const id = sends(noteStay)[0].id;
            const before = records.length;
            drop(noteStay).dismissTransfer(id, "page");
            drop(noteStay).dismissTransfer(id, "popup");
            same(drop(noteStay).transfers, [], "the transfer cleared");
            assertEqual(noteRecords(noteStay).length, before, "… its ended notification left in the notification list, not closed");
            same([Object.keys(drop(noteStay)._notes), drop(noteStay)._endedHandles.length], [[], 1], "… let go by the transfer, kept to close with the client");
        });

        // "Briefly": a brief toast; the stall announced with Skip only; Skip pressed in
        // the notification skips that file (nothing announced), the end announced
        const noteBrief = scenario("note-brief", { stallMs: 4000, env: Object.assign({ TS_FAKE_SEND_STALL: "note-brief-a.bin" }, operator),
                                                   setup: [operatorPrefs, "printf 'aaaa' > \"$1/files/note-brief-a.bin\"", "printf 'bbbb' > \"$1/files/note-brief-b.bin\""] });
        // Its first file and its place: the body of the first "show"
        noteBrief.noteName = "note-brief-a.bin · 1 of 2";
        then(noteBrief, "devices read", () => busReady(noteBrief) && noteBrief.client.canChange && drop(noteBrief).targets.length > 0, () => {
            noteBrief.module.settings = { taildropNotifications: "brief" };
            assert(drop(noteBrief).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [noteBrief.dir + "/files/note-brief-a.bin", noteBrief.dir + "/files/note-brief-b.bin"], origin: "page" }),
                   "send two files");
        });
        then(noteBrief, "shown", () => noteRecords(noteBrief).length > 0, () => {
            const show = noteRecords(noteBrief)[0];
            same([show.toast, show.expireTime, show.announce], ["brief", -1, 0], "\"brief\": a toast for the user's time");
            assert(/^Sending 2 files to \S/.test(show.summary), "… \"Sending 2 files to <device>\"");
        });
        then(noteBrief, "the stall announced", () => noteRecords(noteBrief).some(record => record.actions.length > 0), () => {
            const stalled = noteRecords(noteBrief).find(record => record.actions.length > 0);
            same([stalled.kind, stalled.announce, stalled.actions, stalled.body], ["update", 1, ["Skip"], "note-brief-a.bin: No progress for 1 min"],
                 "the stall: announced, Skip only (never \"Send now\"), its line");
            noteBrief.noteBeforeSkip = noteRecords(noteBrief).length;
            assertEqual(ModuleTestKit.pressNotificationAction(noteBrief.noteHandle, "skip"), "", "Skip pressed in the notification");
            same(sends(noteBrief)[0].files.map(file => file.state)[0], "skipped", "… that file skipped, as the page's Skip");
        });
        then(noteBrief, "the next one sent", () => noteRecords(noteBrief).some(record => record.state === "done"), () => {
            const records = noteRecords(noteBrief);
            same(sends(noteBrief)[0].files.map(file => file.state), ["skipped", "sent"], "the first skipped, the second sent");
            const afterSkip = records[noteBrief.noteBeforeSkip];
            same([afterSkip.actions, afterSkip.announce], [[], 1], "after Skip: no actions, nothing announced");
            same([records[records.length - 1].state, records[records.length - 1].announce], ["done", 2], "the end announced");
        });
        noSendsLeft(noteBrief);

        // Dismissed: the transfer goes on, nothing more is sent to it
        const noteGone = scenario("note-dismiss", { env: Object.assign({ TS_FAKE_SEND_DELAY: "2" }, operator), setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/note-dismiss.bin\""] });
        noteGone.noteName = "note-dismiss.bin";
        then(noteGone, "devices read", () => busReady(noteGone) && noteGone.client.canChange && drop(noteGone).targets.length > 0, () => {
            drop(noteGone).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [noteGone.dir + "/files/note-dismiss.bin"], origin: "page" });
        });
        then(noteGone, "shown", () => noteRecords(noteGone).length > 0, () => {
            assertEqual(ModuleTestKit.dismissNotification(noteGone.noteHandle), "", "the user closes it");
            assertEqual(stateOf(sends(noteGone)[0]), "running", "… the transfer goes on");
            noteGone.noteAtDismiss = noteRecords(noteGone).length;
        });
        then(noteGone, "sent all the same", () => stateOf(sends(noteGone)[0]) === "done", () => {
            assertEqual(noteRecords(noteGone).length, noteGone.noteAtDismiss, "nothing sent to the closed notification");
            assertEqual(drop(noteGone)._notes[sends(noteGone)[0].id]?.dismissed, true, "… none made again");
        });

        // The client stopping (the daemon gone) ends its notifications "Stopped", announced;
        // the client destroyed (the module turned off) closes them
        const noteStop = scenario("note-stop", { env: Object.assign({ TS_FAKE_SEND_DELAY: "3" }, operator), setup: [operatorPrefs, "head -c 4000 /dev/zero > \"$1/files/note-stop.bin\""] });
        noteStop.noteName = "note-stop.bin";
        then(noteStop, "devices read", () => busReady(noteStop) && noteStop.client.canChange && drop(noteStop).targets.length > 0, () => {
            drop(noteStop).sendFiles({ targetIds: ["nPEER4CNTRL"], paths: [noteStop.dir + "/files/note-stop.bin"], origin: "page" });
        });
        then(noteStop, "shown", () => noteRecords(noteStop).length > 0, () => {
            const before = noteRecords(noteStop)[noteRecords(noteStop).length - 1].announce;
            noteStop.client.running = false;
            const records = noteRecords(noteStop);
            const last = records[records.length - 1];
            same([last.kind, last.state, last.body, last.announce], ["update", "cancelled", "Stopped", before + 1], "stopped: its notification ends \"Stopped\", announced");
            assert(!records.some(record => record.kind === "close"), "… not closed");
            assertEqual(stateOf(sends(noteStop)[0]), "cancelled", "… and the send stopped");
        });
        noSendsLeft(noteStop);
        then(noteStop, "destroyed", () => true, () => {
            noteStop.client.destroy();
        });
        then(noteStop, "closed with the client", () => noteRecords(noteStop).some(record => record.kind === "close"), () => {
            assertEqual(noteRecords(noteStop)[noteRecords(noteStop).length - 1].kind, "close", "the client destroyed: its notification closed");
            noteStop.client = null;
        });
        _clock.start();
    }
}
