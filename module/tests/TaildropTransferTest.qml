import QtQuick
import qs.tests
import ".."

// TaildropTransferRules: every file state's buttons and words (the "×" that asks, a send's
// "Send now", a save's "Fetch now"), their tones, the stall line's times, the scheduler's
// pools, files started at once (`forced`), limit across pools and same-name rule, late
// answers, a transfer's totals, lines and buttons, each file's status and the page's pills, the file list, the
// popup's split, the page's Send turning into the "×",
// which bus entry is whose (its own run and peer only, never across files), why a send failed, a transfer's state line, a file still coming in,
// which view shows it, the popup row's view of it, the per-file save argv and its output lines, a
// save's progress readable without the event stream, why a save run failed, a transfer's
// progress notification (when, its words, its actions on a stall, its toast per mode, what
// is announced).
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop transfer rules"

    readonly property var rules: TaildropTransferRules
    readonly property real minute: 60000
    readonly property real now: 1800000000000

    function same(actual, expected, message) {
        assertEqual(JSON.stringify(actual), JSON.stringify(expected), message);
    }

    function file(name, state, extra) {
        return Object.assign({ name: name, path: "/home/user/" + name, size: 1000, bytes: 0, state: state, progressAt: suite.now,
                               token: 1, forced: false, reason: "", savedAs: "" }, extra ?? {});
    }

    function send(id, targetId, files, extra) {
        return Object.assign({ id: id, kind: "send", targetId: targetId, targetName: targetId, files: files, popupCleared: false }, extra ?? {});
    }

    function save(id, files, extra) {
        return Object.assign({ id: id, kind: "save", targetId: "", targetName: "", files: files, popupCleared: false }, extra ?? {});
    }

    function run() {
        states();
        stalling();
        forced();
        pools();
        sameName();
        offers();
        statuses();
        pills();
        words();
        transfers();
        lateAnswers();
        popup();
        sending();
        saveArgv();
        saveLines();
        saveProgress();
        notifications();
        offStop();
    }

    function states() {
        same(rules.fileStates.filter(state => !rules.isEnded(state)), ["queued", "starting", "running"], "three states before the end");
        assert(rules.isEnded("left") && rules.isEnded("skipped") && rules.isEnded("cancelled"), "left, skipped, cancelled end a file");
        assert(!rules.isActive("queued") && rules.isActive("starting") && rules.isActive("running"), "a process for starting and running only");
        same(rules.parseKey(rules.fileKey("t3", 2)), { transferId: "t3", index: 2 }, "a key round-trips");
        same(rules.parseKey("t/3/1"), { transferId: "t/3", index: 1 }, "the index is after the last slash");
        same([rules.parseKey("t3"), rules.parseKey("t3/x"), rules.parseKey("/1"), rules.parseKey("t3/01"), rules.parseKey(null)], [null, null, null, null, null],
             "not keys: none");
    }

    function stalling() {
        const started = suite.now;
        const running = file("a.bin", "running", { progressAt: started });
        assertEqual(rules.stalledFor(running, started + 1 * minute + 59000), 0, "1:59 without progress: not stalled");
        assertEqual(rules.stalledFor(running, started + 2 * minute), 2, "2:00: stalled, 2 min");
        assertEqual(rules.stalledFor(running, started + 3 * minute + 10000), 3, "3:10: 3 min (whole minutes)");
        assertEqual(rules.stalledFor(file("a.bin", "starting"), started + 2 * minute), 2, "a file still starting stalls as well");
        assertEqual(rules.stalledFor(running, started + 500, 300), 1, "a shortened stall time: at least 1 min");
        assertEqual(rules.stalledFor(running, started + 200, 300), 0, "… not before it");
        for (const state of ["queued", "sent", "saved", "failed", "skipped", "cancelled", "left"])
            assertEqual(rules.stalledFor(file("a.bin", state), started + 10 * minute), 0, state + ": never stalled");
        assertEqual(rules.stalledFor(file("a.bin", "running", { progressAt: 0 }), started), 0, "no start known: not stalled");
        assertEqual(rules.stalledFor(null, started), 0, "no file: not stalled");

        const moved = rules.progressed(file("a.bin", "running", { bytes: 100, progressAt: started }), 200, started + 3 * minute);
        same(moved, { bytes: 200, progressAt: started + 3 * minute }, "bytes grew: progressAt moves");
        assertEqual(rules.stalledFor(file("a.bin", "running", moved), started + 3 * minute + 1000), 0, "a file that moves again is not stalled any more");
        same(rules.progressed(file("a.bin", "running", { bytes: 100, progressAt: started }), 100, started + 5 * minute), { bytes: 100, progressAt: started },
             "the same count: progressAt stays");
        same(rules.progressed(file("a.bin", "running", { bytes: 100, progressAt: started }), 50, started + 5 * minute), { bytes: 50, progressAt: started },
             "a count that goes back is not progress");
        same(rules.progressed(file("a.bin", "running", { bytes: 100, progressAt: started }), NaN, started + 5 * minute), { bytes: 100, progressAt: started },
             "no count: nothing changes");
    }

    // One file at a time per pool; a file the user started at once (`forced`) goes past the
    // pool's slot and the limit across pools; a stalled file borrows nothing
    function forced() {
        same(rules.schedule([send("t1", "laptop", [file("a", "queued"), file("b", "queued")])]), ["t1/0"], "an idle pool starts its first file only");
        same(rules.schedule([send("t1", "laptop", [file("a", "sent"), file("b", "skipped"), file("c", "queued")])]), ["t1/2"],
             "ended files take no slot");
        same(rules.schedule([send("t1", "laptop", [file("a", "running"), file("b", "queued")])]), [], "one running: the next waits");
        same(rules.schedule([send("t1", "laptop", [file("a", "running", { progressAt: suite.now - 10 * minute }), file("b", "queued")])]), [],
             "a stalled file borrows no slot: the next still waits");
        same(rules.schedule([send("t1", "laptop", [file("a", "running"), file("b", "queued"), file("c", "queued", { forced: true })])]), ["t1/2"],
             "a forced file starts beside the running one, before the files ahead of it");
        same(rules.schedule([send("t1", "laptop", [file("a", "running"), file("b", "running", { forced: true }), file("c", "queued")])]), [],
             "… and counts as running: the next waits for both");
        same(rules.schedule([send("t1", "laptop", [file("a", "running"), file("b", "sent", { forced: true }), file("c", "queued")])]), [],
             "… a forced file that ended frees nothing more than its own run");
        same(rules.schedule([send("t1", "laptop", [file("a", "sent"), file("b", "running", { forced: true }), file("c", "queued")])]), [],
             "the forced one alone still running: the pool's one file runs");
        const fourRunning = [];
        for (let i = 4; i >= 1; i--)
            fourRunning.push(send("t" + i, "device" + i, [file("a", "running")]));
        const past = [send("t5", "device5", [file("a", "queued", { forced: true }), file("b", "queued", { forced: true })])].concat(fourRunning);
        same(rules.schedule(past), ["t5/0", "t5/1"], "four sends running (the limit): forced files start anyway, both");
        same(rules.schedule([send("t6", "device6", [file("x", "queued")]), send("t5", "device5", [file("a", "running", { forced: true })])].concat(fourRunning.slice(1))),
             [], "… and count toward the limit for the others");
        same(rules.schedule([save("s1", [file("w1", "running"), file("w2", "queued"), file("w3", "queued", { forced: true })])]), ["s1/2"],
             "saves: \"Fetch now\" starts its file beside the running one");
        same(rules.schedule([]), [], "no transfers: nothing");
        same(rules.schedule(null), [], "no list: nothing");
    }

    function pools() {
        // Newest first, as the client keeps them
        const twoDevices = [send("t2", "phone", [file("a", "queued")]), send("t1", "laptop", [file("a", "queued")])];
        same(rules.schedule(twoDevices), ["t1/0", "t2/0"], "two devices: one file each at once, the older transfer first");

        const sameDevice = [send("t2", "laptop", [file("b", "queued")]), send("t1", "laptop", [file("a", "running")])];
        same(rules.schedule(sameDevice), [], "a second transfer to a busy device waits in its pool");
        same(rules.schedule([send("t2", "laptop", [file("b", "queued")]), send("t1", "laptop", [file("a", "sent")])]), ["t2/0"],
             "… and starts when the first is done");

        // The checks answer in any order: a send still checked holds its device's turn
        const checkedLate = [send("t2", "laptop", [file("b", "queued")]), send("t1", "laptop", [file("a", "queued")], { checking: true })];
        same(rules.schedule(checkedLate), [], "the second send's check answered first: it waits for the first, still checked");
        same(rules.schedule([send("t2", "laptop", [file("b", "queued")], { checking: true }), send("t1", "laptop", [file("a", "queued")])]), ["t1/0"],
             "the first checked, the second still checked: the first starts");
        same(rules.schedule([send("t2", "phone", [file("b", "queued")]), send("t1", "laptop", [file("a", "queued")], { checking: true })]), ["t2/0"],
             "a send checked holds its own device only");
        same(rules.schedule([send("t1", "laptop", [file("a", "queued", { forced: true })], { checking: true })]), [],
             "a file of a send still checked never starts, forced or not");

        const five = [];
        for (let i = 5; i >= 1; i--)
            five.push(send("t" + i, "device" + i, [file("a", "queued")]));
        same(rules.schedule(five), ["t1/0", "t2/0", "t3/0", "t4/0"], "five devices: four start, the fifth waits for maxParallel");
        const fourRunning = five.map((transfer, index) => index === 0 ? transfer : send(transfer.id, transfer.targetId, [file("a", "running")]));
        same(rules.schedule(fourRunning), [], "… while four run");
        fourRunning[4] = send("t1", "device1", [file("a", "sent")]);
        same(rules.schedule(fourRunning), ["t5/0"], "… and starts when one ends");
        same(rules.schedule(five, 2), ["t1/0", "t2/0"], "the limit is a parameter");

        const sendsFull = [save("s1", [file("w", "queued")])].concat(fourRunning.slice(1).map(transfer => send(transfer.id, transfer.targetId, [file("a", "running")])))
            .concat([send("t9", "device9", [file("a", "running")])]);
        same(rules.schedule(sendsFull), ["s1/0"], "four sends running do not hold a save back: its pool has its own limit");
        same(rules.schedule([save("s1", [file("w1", "running"), file("w2", "queued")])]), [], "saves: one at a time");
    }

    function sameName() {
        const clash = [send("t2", "laptop", [file("photo.jpg", "queued"), file("other.jpg", "queued")]),
                       send("t1", "laptop", [file("photo.jpg", "sent"), file("photo.jpg", "running")])];
        same(rules.schedule(clash.map(transfer => transfer.id === "t2" ? send("t2", "laptop", [file("photo.jpg", "queued", { forced: true }), file("other.jpg", "queued", { forced: true })])
                                                                       : transfer)),
             ["t2/1"], "the same name to the same device never runs twice, forced or not; the file behind it goes");
        const free = [send("t2", "laptop", [file("photo.jpg", "queued")]), send("t1", "laptop", [file("photo.jpg", "sent")])];
        same(rules.schedule(free), ["t2/0"], "the name free again: it starts");
        const otherDevice = [send("t2", "phone", [file("photo.jpg", "queued")]), send("t1", "laptop", [file("photo.jpg", "running")])];
        same(rules.schedule(otherDevice), ["t2/0"], "the same name to another device runs beside it");
        same(rules.schedule([send("t1", "laptop", [file("a", "running"), file("x", "queued", { forced: true }), file("x", "queued", { forced: true })])]),
             ["t1/1"], "two forced of one name: never started together");
        same(rules.schedule([send("t1", "laptop", [file("x", "queued", { forced: true }), file("x", "queued")])]), ["t1/0"],
             "a forced file and a queued one of its name: the forced one only");
    }

    function offers() {
        const offered = (transfers, key) => rules.fileOffers(transfers, key);
        const cancel = { action: "cancel", label: "×", available: true, tooltip: "Cancel this file", confirm: true, confirmLabel: "Cancel?" };
        const now = label => ({ action: "now", label: label, available: true, tooltip: "", confirm: false, confirmLabel: "" });
        const greyed = { action: "now", label: "Send now", available: false, tooltip: "A file of this name is going there", confirm: false, confirmLabel: "" };

        const sending = [send("t1", "laptop", [file("a", "running"), file("b", "queued")])];
        same(offered(sending, "t1/1"), [now("Send now"), cancel], "queued: \"Send now\" and the \"×\" that asks");
        same(offered(sending, "t1/0"), [cancel], "running (here stalled for 3 min): the \"×\" only, nothing borrowed");
        same(offered([send("t1", "laptop", [file("a", "running", { progressAt: suite.now + 3 * minute })])], "t1/0"), [cancel], "running, moving: the \"×\"");
        same(offered([send("t1", "laptop", [file("a", "starting"), file("b", "queued")])], "t1/0"), [cancel], "starting counts as running");
        same(offered([save("s1", [file("a", "running"), file("b", "queued")])], "s1/1"), [now("Fetch now"), cancel], "a save's queued file: \"Fetch now\"");
        same(offered([send("t1", "laptop", [file("a", "running")])], "t1/0"), [cancel], "one file: nothing waits, no \"Send now\"");
        same(offered([send("t2", "laptop", [file("b", "queued")]), send("t1", "laptop", [file("a", "running")])], "t2/0"), [now("Send now"), cancel],
             "a second transfer's file waiting for the device: \"Send now\"");
        const fullSends = [send("t5", "d5", [file("a", "queued")]), send("t1", "laptop", [file("a", "running")]), send("t2", "d2", [file("a", "running")]),
                           send("t3", "d3", [file("a", "running")]), send("t4", "d4", [file("a", "running")])];
        same(offered(fullSends, "t5/0"), [now("Send now"), cancel], "the limit of 4 reached: \"Send now\" still available");
        same(offered([send("t2", "laptop", [file("photo.jpg", "queued")]), send("t1", "laptop", [file("photo.jpg", "running")])], "t2/0"), [greyed, cancel],
             "a file of the same name going to that device: greyed, with why");
        same(offered([send("t2", "laptop", [file("photo.jpg", "queued")]), send("t1", "laptop", [file("photo.jpg", "sent")])], "t2/0"), [now("Send now"), cancel],
             "… the other one ended: available");
        same(offered([send("t2", "phone", [file("photo.jpg", "queued")]), send("t1", "laptop", [file("photo.jpg", "running")])], "t2/0"), [now("Send now"), cancel],
             "… going to another device: available");
        same(offered([save("s2", [file("photo.jpg", "queued")]), save("s1", [file("photo.jpg", "running")])], "s2/0"), [now("Fetch now"), cancel],
             "saves are not told apart by name: available");
        for (const state of ["sent", "saved", "left", "failed", "skipped", "cancelled"])
            same(offered([send("t1", "laptop", [file("a", state), file("b", "queued")])], "t1/0"), [], state + ": no buttons");
        same(offered(sending, "t9/0"), [], "no such transfer: none");
        same(offered(sending, "t1/5"), [], "no such file: none");
        same(offered(sending, "junk"), [], "not a key: none");

        same(rules.transferOffers(sending[0]), [{ action: "cancel", label: "×", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel?" }],
             "a running transfer: the \"×\" that asks, for all its files");
        same(rules.transferOffers(send("t1", "laptop", [file("a", "queued")], { checking: true }))[0].action, "cancel", "… being checked too");
        same(rules.transferOffers(send("t1", "laptop", [file("a", "sent"), file("b", "skipped")])),
             [{ action: "clear", label: "Clear", available: true, tooltip: "", confirm: false, confirmLabel: "" }], "an ended one: Clear, without asking");
        same(rules.transferOffers(null), [], "none: nothing");
    }

    // Each file in exactly one of the nine statuses, each status with its icon, kind and words
    function statuses() {
        same(rules.statusOrder, ["sending", "receiving", "saving", "inbox", "queued", "stalled", "failed", "cancelled", "done"], "nine statuses, in the pills' order");
        same(rules.statusOrder.map(status => rules.statuses[status].icon.codePointAt(0).toString(16)),
             ["f062", "f063", "f019", "f01c", "f017", "f071", "f057", "f05e", "f00c"], "one icon each: ↑ ↓ download tray clock ⚠ ✕ ⊘ ✓");
        same(rules.statusOrder.map(status => rules.statuses[status].kind),
             ["normal", "normal", "normal", "muted", "muted", "warning", "danger", "muted", "success"], "one kind each: failed in danger, stalled in warning");
        same(rules.offIcon.codePointAt(0).toString(16), "f011", "off: ⏻");
        const late = suite.now + rules.stallMs;
        const status = (transfer, state, at, known) => rules.fileStatus(file("a", state), transfer, at ?? suite.now + 1000, rules.stallMs, known);
        const sendTo = send("t1", "laptop", []);
        const saving = save("s1", []);
        same(rules.fileStates.map(state => status(sendTo, state)),
             ["queued", "sending", "sending", "done", "done", "inbox", "failed", "cancelled", "cancelled"], "a send's file in each state: one status");
        same(["starting", "running"].map(state => status(saving, state)), ["saving", "saving"], "a save's running file: saving");
        same([status(sendTo, "running", late - 1), status(sendTo, "running", late), status(saving, "running", late)], ["sending", "stalled", "stalled"],
             "no progress for stallMs (from progressAt): stalled, sends and saves");
        same([status(sendTo, "running", late, false), status(saving, "running", late, false)], ["sending", "stalled"],
             "… a send's progress unreadable: never stalled; a save's is always readable");
        same(rules.fileStatus(file("a", "running", { progressAt: suite.now }), sendTo, suite.now + 500, 300), "stalled", "a shortened stall time");
        same([rules.fileStatus(null, sendTo, suite.now), rules.fileStatus(file("a", "weird"), sendTo, suite.now)], ["", ""], "not a file: no status");
        same([rules.statusLine("queued", 3), rules.statusLine("inbox", 2), rules.statusLine("saving", 1), rules.statusLine("done", 5)],
             ["3 queued", "2 in Tailscale's inbox", "1 saving to the folder", "5 done"], "a status's line with its count");
        same(rules.statusLine("stalled", 2, { minutes: [5, 3] }), "2 with no progress for 3 min", "stalled: the shortest stall");
        same([rules.statusLine("failed", 1, { reasons: ["Not readable"] }), rules.statusLine("failed", 2, { reasons: ["Gone", "Gone"] }),
              rules.statusLine("failed", 2, { reasons: ["Gone", "Not readable"] }), rules.statusLine("failed", 1, { reasons: [""] })],
             ["1 failed · Not readable", "2 failed · Gone", "2 failed", "1 failed"], "failed: the shared reason, else none");
        same([rules.statusLine("queued", 0), rules.statusLine("nope", 2)], ["", ""], "no count or no status: nothing");
        same([rules.pillExpanded(true, [{ text: "1" }]), rules.pillExpanded(true, []), rules.pillExpanded(true, null),
              rules.pillExpanded(false, [{ text: "1" }]), rules.pillExpanded(undefined, [{ text: "1" }])],
             [true, false, false, false, false], "a pill stays expanded only while it has parts; its parts gone, it folds");
        // Waves only where the bar moves
        const row = (transfer, state, at) => rules.fileRow(transfer, file("a", state), at ?? suite.now + 1000);
        same([row(sendTo, "running").wave, row(saving, "running").wave, row(sendTo, "running", late).wave, row(sendTo, "queued").wave,
              row(sendTo, "sent").wave, row(sendTo, "failed").wave, rules.incomingRow({ name: "a", size: 10, received: 2 }).wave],
             [true, true, false, false, false, false, true], "a bar waves while sending, saving or receiving, never stalled or ended");
    }

    // The page's pills: Sending X/Y and Receiving X/Y with their statuses, the finished
    // variants, Taildrop off, "No transfers"
    function pills() {
        const options = { now: suite.now + 1000, stallMs: rules.stallMs, progressKnown: true };
        const pillsOf = (transfers, incoming, waiting, off, extra) => rules.statusPills(transfers, incoming ?? [], waiting === undefined ? [] : waiting, off ?? null,
                                                                                      Object.assign({}, options, extra ?? {}));
        const brief = result => result.pills.map(pill => [pill.key, pill.label, pill.kind, pill.parts.map(part => part.text + " " + part.kind + " " + part.tip)]);
        const stuck = { progressAt: suite.now - 3 * minute };
        const sends = [send("t2", "phone", [file("e", "queued"), file("f", "queued")]),
                       send("t1", "laptop", [file("a", "sent"), file("b", "running"), file("c", "running", stuck), file("d", "queued")])];
        const both = pillsOf(sends.concat([save("s1", [file("w1", "saved"), file("w2", "running"), file("w3", "queued")])]),
                             [{ name: "in.bin", size: 10, received: 2 }], [{ name: "w2" }, { name: "w3" }, { name: "x" }, { name: "y" }]);
        same(brief(both), [["send", "Sending 1/6", "normal", ["1 normal 1 sending", "3 muted 3 queued", "1 warning 1 with no progress for 3 min", "1 success 1 done"]],
                           ["receive", "Receiving 1/6", "normal", ["1 normal 1 receiving", "1 normal 1 saving to the folder", "2 muted 2 in Tailscale's inbox",
                                                                   "1 muted 1 queued", "1 success 1 done"]]],
             "sends across devices and the received files: X done of Y, each status once in its order; the save's files never counted again as in the inbox");
        same([both.pills[0].icon.codePointAt(0).toString(16), both.pills[1].icon.codePointAt(0).toString(16), both.none], ["f062", "f063", ""], "… ↑ and ↓ lead, no \"No transfers\"");
        same(both.pills[0].parts[2], { icon: rules.statuses.stalled.icon, text: "1", kind: "warning", tip: "1 with no progress for 3 min", line: "1 with no progress for 3 min" },
             "… a part: icon, count, kind, tip and line");
        for (const pill of both.pills) {
            const counted = pill.parts.reduce((sum, part) => sum + Number(part.text), 0);
            assertEqual(String(counted), pill.label.split("/")[1], pill.key + ": the parts add up to Y, no file twice");
        }
        same(brief(pillsOf([send("t1", "laptop", [file("a", "running", stuck)])], [], [], null, { progressKnown: false })),
             [["send", "Sending 0/1", "normal", ["1 normal 1 sending"]]], "a send's progress unreadable: sending, never stalled");
        same(brief(pillsOf([send("t1", "laptop", [file("a", "queued"), file("b", "queued")], { checking: true })])), [["send", "Sending 0/2", "normal", ["2 muted 2 queued"]]],
             "a send being checked: its files queued");

        // Finished
        const sentAll = pillsOf([send("t1", "laptop", [file("a", "sent"), file("b", "sent")]), send("t0", "phone", [file("c", "sent")])]);
        same(brief(sentAll), [["send", "Sent 3/3", "success", []]], "every file sent: \"Sent 3/3\" in success, no parts");
        same(sentAll.pills[0].icon, rules.statuses.done.icon, "… its lead ✓");
        same(brief(pillsOf([save("s1", [file("w1", "saved"), file("w2", "saved")])])), [["receive", "Saved 2/2", "success", []]], "every file saved: \"Saved 2/2\"");
        const oneFailed = pillsOf([send("t1", "laptop", [file("a", "sent"), file("b", "failed", { reason: "Not readable", problem: "Not readable" }), file("c", "sent")])]);
        same(brief(oneFailed), [["send", "Sent 2/3 ·", "normal", ["1 danger 1 failed · Not readable"]]], "finished with a failure: \"Sent 2/3 ·\" and the failure, its reason");
        same(oneFailed.pills[0].icon, "", "… the lead ↑");
        same(brief(pillsOf([send("t1", "laptop", [file("a", "failed", { reason: "Gone" }), file("b", "failed", { reason: "Gone" }), file("c", "cancelled")])])),
             [["send", "Sent 0/3 ·", "normal", ["2 danger 2 failed · Gone", "1 muted 1 cancelled"]]], "shared reason; a cancelled file too");
        same(brief(pillsOf([send("t1", "laptop", [file("a", "failed", { reason: "Gone" }), file("b", "failed", { reason: "Not readable" })])]))[0][3],
             ["2 danger 2 failed"], "mixed reasons: none said");
        same(brief(pillsOf([save("s1", [file("w1", "saved"), file("w2", "failed", { reason: "Disk full" })])])), [["receive", "Saved 1/2 ·", "normal", ["1 danger 1 failed · Disk full"]]],
             "a save finished with a failure");

        // What the page cleared, a pill that vanishes, nothing
        same(brief(pillsOf([send("t1", "laptop", [file("a", "sent")], { pageCleared: true }), save("s1", [file("w1", "running")])])),
             [["receive", "Receiving 0/1", "normal", ["1 normal 1 saving to the folder"]]], "sends cleared from the page: their pill vanishes");
        same(brief(pillsOf([], [], [{ name: "a" }, { name: "b" }])), [["receive", "Receiving 0/2", "normal", ["2 muted 2 in Tailscale's inbox"]]],
             "only files in the inbox: the receiving pill");
        same(pillsOf([save("s1", [file("w1", "skipped")], { pageCleared: true })], [], [{ name: "w1" }]).pills[0].parts.map(part => part.tip), ["1 in Tailscale's inbox"],
             "a cancelled save cleared from the page: its file back in the inbox count");
        same(brief(pillsOf([save("s1", [file("photo.jpg", "saved")])], [], [{ name: "photo.jpg" }])),
             [["receive", "Receiving 1/2", "normal", ["1 muted 1 in Tailscale's inbox", "1 success 1 done"]]],
             "a new file of a saved file's name: waiting, counted (the saved one left the inbox)");
        same(brief(pillsOf([save("s1", [file("w1", "saved"), file("w2", "skipped"), file("w3", "left")])], [], [{ name: "w2" }, { name: "w3" }])),
             [["receive", "Receiving 1/3", "normal", ["2 muted 2 in Tailscale's inbox", "1 success 1 done"]]],
             "a cancelled or left file still in the inbox: in the inbox, once");
        same(brief(pillsOf([save("s1", [file("w1", "skipped")])], [], [])), [["receive", "Saved 0/1 ·", "normal", ["1 muted 1 cancelled"]]],
             "… no longer in the inbox: cancelled");
        same(brief(pillsOf([save("s1", [file("w1", "failed", { reason: "Disk full" }), file("w2", "queued")])], [], [{ name: "w1" }, { name: "w2" }])),
             [["receive", "Receiving 0/2", "normal", ["1 muted 1 queued", "1 danger 1 failed · Disk full"]]], "queued and failed files: in their status, not again in the inbox");
        same(pillsOf([], [], []), { pills: [], none: "No transfers" }, "nothing: no pill, \"No transfers\"");
        same(pillsOf(null, null, null), { pills: [], none: "No transfers" }, "nothing read: the same");
        same(brief(pillsOf([], [], null, null, { busWaiting: true })), [["receive", "Receiving", "normal", [" muted Files in Tailscale's inbox"]]],
             "the inbox not readable while the event stream says files wait: the part without a count");

        // Taildrop off
        const off = count => pillsOf([send("t1", "laptop", [file("a", "running")])], [], [], TaildropRules.offState(false, count));
        same(off(2), { pills: [{ key: "off", icon: rules.offIcon, label: "Off · 2 in inbox", kind: "muted", parts: [] }], none: "" }, "off with 2 waiting: one muted pill in place of both");
        same(off(0).pills.map(pill => pill.label), ["Off"], "off, none waiting: \"Off\"");
        same(pillsOf([], [], [], TaildropRules.offState(true, 2)), { pills: [], none: "No transfers" }, "on: no off pill");
    }

    function words() {
        const late = suite.now + 3 * minute + 10000;
        const sendRow = (state, extra, at) => rules.fileRow(send("t1", "laptop", []), file("photo.jpg", state, extra), at ?? suite.now + 1000);
        const saveRow = (state, extra, at) => rules.fileRow(save("s1", []), file("photo.jpg", state, extra), at ?? suite.now + 1000);
        same(sendRow("running", { bytes: 400 }), { name: "photo.jpg", text: "Sending · 40 %", tone: "normal", bar: { kind: "normal", value: 0.4 }, status: "sending", wave: true },
             "running: its status word, percent and bar");
        same(saveRow("running", { bytes: 120 }), { name: "photo.jpg", text: "Saving · 12 %", tone: "normal", bar: { kind: "normal", value: 0.12 }, status: "saving", wave: true },
             "a save running: \"Saving · 12 %\"");
        same(sendRow("running", { bytes: 400 }, late), { name: "photo.jpg", text: "No progress for 3 min", tone: "warning", bar: { kind: "warning", value: 0.4 }, status: "stalled", wave: false },
             "stalled: the stall line in the warning tone, the bar where it stopped, in warning");
        same(sendRow("running", { size: -1 }), { name: "photo.jpg", text: "Sending…", tone: "normal", bar: { kind: "normal", value: -1 }, status: "sending", wave: true }, "size unknown: a bar of unknown length");
        same(saveRow("running", { size: -1 }), { name: "photo.jpg", text: "Saving…", tone: "normal", bar: { kind: "normal", value: -1 }, status: "saving", wave: true }, "a save, size unknown");
        same([saveRow("running", { size: -1 }, late).text, saveRow("running", { size: -1 }, late).bar], ["No progress for 3 min", { kind: "warning", value: -1 }],
             "a stalled save, size unknown");
        same(sendRow("queued"), { name: "photo.jpg", text: "Queued", tone: "muted", bar: null, status: "queued", wave: false }, "queued: muted, no bar");
        same(sendRow("sent"), { name: "photo.jpg", text: "Sent", tone: "success", bar: { kind: "success", value: 1 }, status: "done", wave: false }, "sent");
        same(saveRow("saved", { savedAs: "photo (1).jpg" }), { name: "photo.jpg", text: "Saved as photo (1).jpg", tone: "success", bar: { kind: "success", value: 1 }, status: "done", wave: false },
             "saved under another name");
        same(saveRow("saved", { savedAs: "photo.jpg" }).text, "Saved", "saved under its own name");
        same(sendRow("failed", { reason: rules.notStarted }), { name: "photo.jpg", text: "The program could not be started.", tone: "danger", bar: { kind: "danger", value: 1 }, status: "failed", wave: false },
             "failed: why, in danger (a stall stays warning)");
        same(sendRow("failed", { reason: "Link", problem: "Link" }).tone, "danger", "refused by the check: danger too");
        same(sendRow("failed").text, "Failed", "failed without a reason");
        same(sendRow("skipped"), { name: "photo.jpg", text: "Cancelled", tone: "muted", bar: null, status: "cancelled", wave: false }, "the file's own \"×\" (skipped): \"Cancelled\", no bar");
        same(sendRow("cancelled"), { name: "photo.jpg", text: "Cancelled", tone: "muted", bar: null, status: "cancelled", wave: false }, "cancelled: no bar");
        same(saveRow("left"), { name: "photo.jpg", text: "Left waiting · name taken", tone: "muted", bar: null, status: "inbox", wave: false }, "left");
        same(rules.fileRow(send("t1", "laptop", []), file("a‮jpg.exe", "sent"), suite.now).name, "a�jpg.exe", "a name for the screen: nothing invisible");
        same(rules.fileRow(null, null, suite.now), { name: "", text: "", tone: "normal", bar: null, status: "", wave: false }, "no file: nothing");
        same([rules.nowLabel("send"), rules.nowLabel("save")], ["Send now", "Fetch now"], "a waiting file's button per kind");
    }

    function transfers() {
        const mixed = send("t1", "laptop", [file("a", "sent", { size: 100 }), file("b", "running", { size: 300, bytes: 100 }), file("c", "queued", { size: 100 }),
                                             file("d", "skipped", { size: 5000 }), file("e", "failed", { size: 5000 })]);
        const counts = rules.totals(mixed);
        same([counts.count, counts.sent, counts.running, counts.queued, counts.skipped, counts.failed, counts.ended], [5, 1, 1, 1, 1, 1, 3], "the counts");
        same([counts.bytes, counts.size, counts.fraction], [200, 500, 0.4], "bytes of the files that can still arrive; a sent one counts whole");
        assertEqual(counts.position, 4, "the file worked on");
        assertEqual(rules.totals(send("t1", "laptop", [file("a", "running", { size: -1 }), file("b", "sent")])).fraction, -1, "a size unknown: fraction unknown");
        assertEqual(rules.totals(send("t1", "laptop", [file("a", "sent", { size: 0 })])).fraction, 1, "only empty files, sent: done");
        assertEqual(rules.totals(send("t1", "laptop", [file("a", "skipped")])).fraction, -1, "nothing left to count: unknown");
        same([rules.totals(save("s1", [file("a", "saved"), file("b", "running"), file("c", "queued"), file("d", "queued"), file("e", "queued")])).position,
              rules.totals(save("s1", [])).position], [2, 0], "\"2 of 5\"; none of none");

        same([rules.transferState(mixed), rules.transferState(send("t1", "x", [file("a", "sent"), file("b", "skipped")])),
              rules.transferState(send("t1", "x", [file("a", "sent"), file("b", "failed")])), rules.transferState(send("t1", "x", [file("a", "sent"), file("b", "cancelled")]))],
             ["running", "done", "failed", "cancelled"], "a transfer's state");
        same([rules.transferTitle(send("t1", "laptop", [file("a", "queued"), file("b", "queued"), file("c", "queued")])),
              rules.transferTitle(send("t1", "laptop", [file("a", "queued")])),
              rules.transferTitle(save("s1", [file("a", "queued"), file("b", "queued")]))],
             ["To laptop · 3 files", "To laptop · 1 file", "Saving 2 files"], "titles");
        same(rules.transferTitle(send("t1", "x", [], { targetName: "evil‮gpj" })), "To evil�gpj · 0 files", "a device name for the screen");
        same([rules.transferText(send("t1", "x", [file("a", "cancelled")])), rules.transferText(mixed)], ["Cancelled", ""], "the state line");

        const list = [send("live", "x", [file("a", "running")])];
        for (let i = 0; i < 25; i++)
            list.push(send("old" + i, "x", [file("a", "sent")]));
        const keptList = rules.kept(list);
        same([keptList.length, keptList[0].id, keptList[20].id], [21, "live", "old19"], "running ones and the newest 20 ended are kept");
    }

    function lateAnswers() {
        const current = file("a", "running", { token: 7 });
        assert(rules.answerCounts(current, 7), "the current run's answer counts");
        assert(!rules.answerCounts(current, 6), "a late token: dropped");
        assert(!rules.answerCounts(file("a", "skipped", { token: 7 }), 7), "an answer after Skip: dropped");
        assert(!rules.answerCounts(file("a", "cancelled", { token: 7 }), 7), "an answer after Cancel: dropped");
        assert(!rules.answerCounts(current, undefined) && !rules.answerCounts(null, 7), "no token or file: dropped");
        assert(rules.answerCounts(file("a", "skipped", { token: 7 }), 7, "saved"), "saved after a Skip of the same run: the save wins");
        assert(rules.answerCounts(file("a", "cancelled", { token: 7 }), 7, "saved"), "saved after a Cancel of the same run: the save wins");
        assert(!rules.answerCounts(file("a", "skipped", { token: 7 }), 6, "saved"), "saved from an older run: dropped");
        assert(!rules.answerCounts(file("a", "skipped", { token: 7 }), 7, "left") && !rules.answerCounts(file("a", "skipped", { token: 7 }), 7, "failed"),
               "left or failed after a Skip: the Skip stands");
        assert(!rules.answerCounts(file("a", "failed", { token: 7 }), 7, "saved"), "an ended file that was not stopped: dropped");
        assert(rules.answerCounts(current, 7, "progress"), "any answer of the current run counts while it runs");
    }

    function popup() {
        const mine = (id, targetId, files, extra) => send(id, targetId, files, Object.assign({ origin: "popup" }, extra ?? {}));
        assert(!rules.popupSplit([mine("t1", "laptop", [file("a", "running"), file("b", "queued")])]), "2 files: one panel");
        assert(rules.popupSplit([mine("t3", "d3", [file("a", "running")]), mine("t2", "d2", [file("a", "running")]), mine("t1", "d1", [file("a", "running")])]),
               "one file each to three devices: two panels");
        assert(!rules.popupSplit([mine("t3", "d3", [file("a", "sent")], { popupCleared: true }), mine("t2", "d2", [file("a", "running")]),
                                  mine("t1", "d1", [file("a", "sent")])]), "a transfer cleared from the popup is not counted");
        assert(rules.popupSplit([mine("t3", "d3", [file("a", "sent")]), mine("t2", "d2", [file("a", "running")]), mine("t1", "d1", [file("a", "sent")])]),
               "ended, not cleared: counted");
        assert(rules.popupSplit([mine("t3", "d3", [file("a", "running")], { popupCleared: true }), mine("t2", "d2", [file("a", "running")]),
                                 mine("t1", "d1", [file("a", "queued")])]), "a running one counts even when an earlier result was cleared");
        assert(rules.popupSplit([save("s1", [file("w1", "running"), file("w2", "queued")], { origin: "page" }), mine("t1", "laptop", [file("a", "running")])]),
               "a running save counted with the sends, wherever it was started");
        assert(rules.popupSplit([send("t2", "d2", [file("a", "running"), file("b", "queued")], { origin: "page" }), mine("t1", "d1", [file("a", "running")])]),
               "the page's sends counted with the popup's (the full list in the popup)");
        assert(rules.popupSplit([send("t1", "laptop", [file("a", "running"), file("b", "queued"), file("c", "queued")], { origin: "page" })]),
               "3 files sent from the page: two panels");
        assert(!rules.popupSplit([send("t1", "laptop", [file("a", "running"), file("b", "failed", { problem: "Link" }), file("c", "failed", { problem: "Not found" })],
                                       { origin: "popup" })]), "files the check refused: not counted");
        assert(!rules.popupSplit([send("t1", "laptop", [file("a", "sent")], { origin: "page", popupCleared: true })]) &&
               !rules.popupSplit([send("t1", "laptop", [file("a", "sent"), file("b", "sent"), file("c", "sent")], { origin: "page", popupCleared: true, pageCleared: false })]),
               "cleared from the popup (still on the page): not counted");
        assert(rules.popupSplit([mine("t1", "gone", [file("a", "sent")])], ["laptop", "phone"]), "a send to a device the popup does not list: two panels (its header there)");
        assert(!rules.popupSplit([mine("t1", "laptop", [file("a", "sent")])], ["laptop", "phone"]), "… to a listed one, 1 file: one panel");
        assert(!rules.popupSplit([]) && !rules.popupSplit(null), "nothing: one panel");
        assert(rules.popupSplit([], ["laptop"], true) && !rules.popupSplit([], ["laptop"], false), "opened for the files picked (popupFilesOpen): two panels");

        // The popup's sends to one device, read as one
        const options = { now: suite.now, stallMs: 2 * suite.minute, maxParallel: 4, progressKnown: true };
        same(rules.popupDevice([], "p1", options), null, "no send: nothing");
        same(rules.popupDevice([send("t1", "p1", [file("a", "running")], { origin: "page" })], "p1", options)?.cancelIds, ["t1"], "the page's send: on the device's line too, with its \"×\"");
        const first = mine("t1", "p1", [file("a", "running", { bytes: 400 })]);
        const queued = mine("t2", "p1", [file("b", "queued"), file("c", "queued")]);
        const both = rules.popupDevice([queued, first], "p1", options);
        same([both.state, both.files.map(item => item.name), both.cancelIds, both.clearIds], ["sending", ["a", "b", "c"], ["t2", "t1"], []],
             "a second send queued behind the first: both on the device's line, oldest files first; its \"×\" stops both");
        same(both.offers, [{ action: "cancel", label: "Cancel all", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel all?", ids: ["t2", "t1"] }],
             "… \"Cancel all\", which asks \"Cancel all?\", with what it stops");
        same([both.problem, both.problemKind, both.waiting], [false, "", { key: "t2/0", name: "b", text: "Queued",
                                                     offers: [{ action: "now", label: "Send now", available: true, tooltip: "", confirm: false, confirmLabel: "" }], status: "queued" }],
             "… no problem; the first waiting file with its \"Send now\"");
        same(both.files[0], { path: "/home/user/a", name: "a", ok: true, size: 1000, sent: 400, outcome: "sending", problem: "", status: "sending" }, "… a running file, its bytes");
        same(both.files.map(item => item.status), ["sending", "queued", "queued"], "… each line with its status");
        same(rules.popupDevice([mine("t1", "p1", [file("a", "queued")], { checking: true })], "p1", options).state, "checking", "checking");
        same(rules.popupDevice([queued, first], "p1", Object.assign({}, options, { progressKnown: false })).known, false, "the progress cannot be read: said");
        const done = mine("t0", "p1", [file("z", "sent")]);
        const withOld = rules.popupDevice([first, done], "p1", options);
        same([withOld.files.map(item => item.name), withOld.clearIds], [["a"], ["t0"]], "while one runs: only the running ones on the line; the ended one waits for its Clear");
        same([withOld.waiting, rules.popupDevice([done], "p1", options).offers],
             [null, [{ action: "clear", label: "Clear", available: true, tooltip: "", confirm: false, confirmLabel: "", ids: ["t0"] }]],
             "nothing waiting: no waiting line; ended: Clear, with what it clears");
        const device = (files, extra) => rules.popupDevice([mine("t1", "p1", files, extra)], "p1", options);
        same([device([file("a", "sent"), file("b", "failed", { problem: "Link", reason: "Link" })]).state, device([file("a", "sent"), file("b", "failed", { problem: "Link", reason: "Link" })]).problem],
             ["done", true], "a file the check refused does not make it failed, but it is a problem");
        same([device([file("a", "failed", { reason: "Gone" })]).problem, device([file("a", "sent")]).problem, device([file("a", "cancelled")]).problem], [true, false, false],
             "failed: a problem; sent or cancelled: none");
        same([device([file("a", "failed", { reason: "Gone" })]).problemKind, device([file("a", "failed", { reason: "Gone" })]).files[0].status], ["danger", "failed"],
             "… failed in danger, its line failed");
        same(rules.popupDevice([mine("t1", "p1", [file("a", "running", { progressAt: suite.now }), file("b", "queued", { problem: "Link" })])], "p1", options).problem, true,
             "a file refused by the check (`problem` set) in a running send: a problem");
        same([device([file("a", "failed", { reason: "Device can't receive files" })]).state, device([file("a", "failed", { reason: "Device can't receive files" })]).message],
             ["failed", "Device can't receive files"], "failed, with the file's reason");
        same(device([file("a", "failed", { problem: "Not found", reason: "Not found" })], { message: "Nothing to send" }).message, "Nothing to send", "… nothing passed the check");
        same([device([file("a", "cancelled")]).state, device([file("a", "cancelled")]).message, device([file("a", "skipped"), file("b", "cancelled")]).files.map(item => item.outcome)],
             ["cancelled", "Cancelled", ["not sent", "not sent"]], "cancelled; skipped and cancelled files not sent");
        same(rules.popupDevice([mine("t2", "p1", [file("b", "sent")]), mine("t1", "p1", [file("a", "failed", { reason: "Gone" })])], "p1", options).state, "failed",
             "two ended: one failed, the line says failed");
        const stalled = mine("t1", "p1", [file("a", "running", { bytes: 10, progressAt: suite.now - 3 * suite.minute }), file("b", "queued")]);
        const stalledDevice = rules.popupDevice([stalled], "p1", options);
        same(stalledDevice.stall, { key: "t1/0", name: "a", text: "No progress for 3 min",
                                    offers: [{ action: "cancel", label: "×", available: true, tooltip: "Cancel this file", confirm: true, confirmLabel: "Cancel?" }], status: "stalled" },
             "a stalled file: its line with its \"×\" only, no \"Send now\" on it");
        same([stalledDevice.problem, stalledDevice.problemKind, stalledDevice.files[0].status, stalledDevice.waiting?.key, stalledDevice.waiting?.offers.map(offer => offer.label)],
             [true, "warning", "stalled", "t1/1", ["Send now"]], "… a problem in warning (a stall); the file behind it has its \"Send now\"");
        const stalledAndFailed = rules.popupDevice([mine("t1", "p1", [file("a", "running", { progressAt: suite.now - 3 * suite.minute }), file("b", "failed", { reason: "Gone" }),
                                                                      file("c", "queued")])], "p1", options);
        same(stalledAndFailed.problemKind, "danger", "… a stall beside a failed file: danger, the worse one");
        same([rules.popupDevice([stalled], "p1", Object.assign({}, options, { progressKnown: false })).stall,
              rules.popupDevice([stalled], "p1", Object.assign({}, options, { progressKnown: false })).problem], [null, false], "… not while its progress cannot be read");
        same(rules.popupDevice([mine("t1", "p1", [file("a", "running")])], "p1", options).stall, null, "moving: no stall line");
        same(rules.popupTargets([mine("t3", "p2", [file("c", "sent")]), mine("t2", "p1", [file("b", "queued")]), mine("t1", "p1", [file("a", "sent")]),
                                 send("t0", "p3", [file("d", "sent")], { origin: "page" }), mine("tx", "p4", [file("e", "sent")], { popupCleared: true })]),
             ["p2", "p1", "p3"], "the devices with a send the popup shows (the page's too), each once");

        // The received part
        same(rules.popupSave([], options), null, "no save: no line");
        const saving = save("s1", [file("w1", "saved", { savedAs: "w1" }), file("w2", "running", { bytes: 500 }), file("w3", "queued"), file("w4", "queued"), file("w5", "queued")],
                            { origin: "page" });
        const part = rules.popupSave([saving], options);
        same([part.kind, part.text, part.tone, part.bar, part.offers.map(offer => [offer.action, offer.label, offer.ids]), part.problem, part.status],
             ["saving", "Saving 2 of 5", "normal", { kind: "normal", value: 0.3 }, [["cancel", "Cancel all", ["s1"]]], false, "saving"],
             "a save running: \"Saving 2 of 5\", the bytes so far, \"Cancel all\" (which asks)");
        same(part.waiting?.offers.map(offer => offer.label), ["Fetch now"], "… the first waiting file with \"Fetch now\"");
        same(rules.popupSave([saving], Object.assign({}, options, { split: true })).offers, [], "… two panels: no button on the line (the files panel's header has it)");
        same(rules.popupSave([save("s1", [file("w1", "running", { size: -1 })])], options).text, "Saving 1 file", "one file: \"Saving 1 file\"");
        same(rules.popupSave([save("s1", [file("w1", "running", { size: -1 })])], options).bar, { kind: "normal", value: -1 }, "… no size known: a bar of unknown length");
        const stuck = save("s1", [file("w1", "running", { progressAt: suite.now - 2 * suite.minute }), file("w2", "queued")]);
        const stuckPart = rules.popupSave([stuck], options);
        same([stuckPart.stall?.key, stuckPart.stall?.text, stuckPart.stall?.offers.map(offer => offer.action)], ["s1/0", "No progress for 2 min", ["cancel"]],
             "a stalled save: its line with its \"×\" only");
        same([stuckPart.problem, stuckPart.tone, stuckPart.bar.kind, stuckPart.status], [true, "warning", "warning", "stalled"], "… the line and its bar in warning, stalled");
        const failing = rules.popupSave([save("s1", [file("w1", "failed", { reason: "Disk full" }), file("w2", "running")])], options);
        same([failing.tone, failing.bar.kind, failing.status], ["danger", "danger", "failed"], "a file failed while the rest save: danger, failed");
        same([part.wave, stuckPart.wave, failing.wave, rules.popupSave([save("s1", [file("w1", "saved")])], options).wave], [true, false, false, false],
             "the bar waves while saving: not stalled, failed or ended");
        same([rules.popupSave([stuck], Object.assign({}, options, { split: true })).stall, rules.popupSave([stuck], Object.assign({}, options, { split: true })).problem],
             [null, true], "… two panels: the stall line in the files panel instead, the warning stays");
        const result = (files, extra) => rules.popupSave([save("s1", files, extra)], options);
        same([result([file("w1", "saved", { savedAs: "w1 (1)" })]).text, result([file("w1", "saved", { savedAs: "w1 (1)" })]).tone, result([file("w1", "saved")]).bar],
             ["Saved w1 (1)", "success", { kind: "success", value: 1 }], "one saved: under its new name, the bar full");
        same(result([file("w1", "saved"), file("w2", "saved")]).text, "Saved 2 files", "all saved: counted");
        same([result([file("w1", "saved"), file("w2", "failed", { reason: "Disk full" })]).text, result([file("w1", "saved"), file("w2", "failed")]).bar],
             ["Saved 1 of 2", { kind: "danger", value: 1 }], "one failed: \"Saved 1 of 2\", the bar in danger");
        same([result([file("w1", "saved"), file("w2", "failed")]).tone, result([file("w1", "saved"), file("w2", "failed")]).status], ["danger", "failed"], "… its line in danger, failed");
        same([result([file("w1", "saved")]).status, result([file("w1", "cancelled")]).status, result([file("w1", "left")]).status], ["done", "cancelled", "inbox"],
             "ended lines: done, cancelled, left waiting in the inbox");
        same(result([file("w1", "failed", { reason: "Disk full" })]).text, "Disk full", "none saved: why");
        same([result([file("w1", "cancelled")], { message: "Stopped: logged out" }).text, result([file("w1", "skipped")]).text], ["Stopped: logged out", "Cancelled"],
             "cancelled: the stop's words");
        same(result([file("w1", "left")]).text, "Left waiting · name taken", "left waiting");
        same([result([file("w1", "saved")]).offers.map(offer => [offer.action, offer.label, offer.ids]), result([file("w1", "saved")]).clearIds], [[["clear", "Clear", ["s1"]]], ["s1"]],
             "ended: Clear clears it from the popup");
        same(rules.popupSave([save("s1", [file("w1", "saved")], { popupCleared: true })], options), null, "cleared there: gone from the popup");

        // The file list: a header per device, the saves last, the rows by key
        const listed = [save("s2", [file("w1", "running")]), mine("t3", "p2", [file("x", "sent")], { targetName: "<b>desk</b>" }), queued, first,
                        send("t0", "p9", [file("p", "running")], { origin: "page", targetName: "laptop" })];
        const panel = rules.fileList(listed, "popup");
        same(panel.keys, ["send:p2", "t3/0", "send:p1", "t1/0", "t2/0", "t2/1", "send:p9", "t0/0", "save", "s2/0"],
             "headers, each with its files in sending order (the older send's first: t1's a before t2's queued b, c); the page's send too");
        same([panel.byKey["send:p9"].title, panel.byKey["send:p9"].offers],
             ["laptop", [{ action: "cancel", label: "Cancel all", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel all?", ids: ["t0"] }]],
             "… its header and \"Cancel all\", which asks \"Cancel all?\"");
        same([panel.byKey["send:p2"].title, panel.byKey["save"].title], ["<b>desk</b>", "Received files"], "a header names its device (shown as plain text)");
        same(panel.byKey["send:p1"].offers.map(offer => [offer.action, offer.ids]), [["cancel", ["t2", "t1"]]], "… \"Cancel all\" stops every running send to it");
        same(panel.byKey["send:p2"].offers, [{ action: "clear", label: "Clear", available: true, tooltip: "", confirm: false, confirmLabel: "", ids: ["t3"] }],
             "… Clear once they ended");
        same(["send:p2", "send:p1", "send:p9", "save"].map(key => panel.byKey[key].rule), [false, true, true, true], "a rule above every header but the first");
        same(panel.byKey["t2/1"], { kind: "file", transferId: "t2", index: 1 }, "a row's key names its transfer and file");
        const page = rules.fileList(listed.concat([mine("t8", "p8", [file("y", "sent")], { pageCleared: true })]), "page");
        same(["send:p1", "send:p9", "save"].map(key => page.byKey[key].title), ["To p1 · 3 files", "To laptop · 1 file", "Saving · 1 file"],
             "the page's titles: \"To laptop · 3 files\", the saves' (no folder known: \"Saving · 1 file\")");
        same(page.keys, ["save", "s2/0", "send:p2", "t3/0", "send:p1", "t1/0", "t2/0", "t2/1", "send:p9", "t0/0"],
             "the page: the saves first (under the files coming in), then the devices");
        same(["save", "send:p2"].map(key => page.byKey[key].rule), [false, true], "… the rule above every header but the first there too");
        const into = (folder, name) => file(name ?? "a", "queued", { folder: folder });
        same([rules.saveGroupTitle([into("/home/user/Downloads"), into("/home/user/Downloads", "b")]), rules.saveGroupTitle([into("/home/user/Downloads/")]),
              rules.saveGroupTitle([into("/home/user/Downloads"), into("/srv/in", "b")]), rules.saveGroupTitle([into("")]), rules.saveGroupTitle([into("/")]),
              rules.saveGroupTitle([into("/tmp/<b>x\n‮y")]), rules.saveGroupTitle(null)],
             ["Saving to Downloads · 2 files", "Saving to Downloads · 1 file", "Saving · 2 files", "Saving · 1 file", "Saving to / · 1 file",
              "Saving to <b>x��y · 1 file", "Saving · 0 files"],
             "the saves' title: the folder's last part (plain, for the screen), \"Saving\" alone for several folders or none known");
        same(rules.saveGroupTitle([into("/x/" + "a".repeat(200))]).length, "Saving to ".length + 111 + " · 1 file".length, "… a long folder name capped");
        same(rules.fileList([save("s5", [into("/home/user/Downloads"), into("/home/user/Downloads", "b")])], "page").byKey["save"].title,
             "Saving to Downloads · 2 files", "… as the page's list titles it");
        same([page.keys.includes("send:p8"), panel.keys.length], [false, 10], "… what the page cleared is not on its list");
        same([rules.fileList(null, "popup"), rules.fileList([], "page")], [{ keys: [], byKey: {} }, { keys: [], byKey: {} }], "nothing: empty");

        // The files picked in the popup, not sent yet: after the device's transfers' files, or
        // under a header of their own (no button), never on the page
        const choices = { p1: ["/home/u/c.txt", "/home/u/d.txt", "/home/u/c.txt"], p5: ["/srv/<b>e<i>.txt", "/srv/f.txt"], p6: [] };
        const withChosen = rules.fileList(listed, "popup", { choices: choices, names: { p5: "<i>tablet</i>" } });
        const chosen = (id, path) => rules.chosenKey(id, path);
        same(withChosen.keys, ["send:p2", "t3/0", "send:p1", "t1/0", "t2/0", "t2/1", chosen("p1", "/home/u/c.txt"), chosen("p1", "/home/u/d.txt"), "send:p9", "t0/0",
                               "send:p5", chosen("p5", "/srv/<b>e<i>.txt"), chosen("p5", "/srv/f.txt"), "save", "s2/0"],
             "picked files after their device's files (each once), a device with only picked files its own header before the saves; none picked: nothing");
        same([withChosen.byKey["send:p5"].title, withChosen.byKey["send:p5"].offers, withChosen.byKey["send:p1"].offers.map(offer => offer.action)],
             ["<i>tablet</i>", [], ["cancel"]], "… its header names the device (plain text), no button; a device's \"Cancel all\" still for its sends only");
        same(withChosen.byKey[chosen("p1", "/home/u/d.txt")], { kind: "chosen", deviceId: "p1", path: "/home/u/d.txt" }, "… a picked file's key names its device and path");
        assert(rules.parseKey(chosen("p1", "/home/u/d.txt")) === null, "… never taken for a transfer's file");
        same(rules.fileList(listed, "page", { choices: choices }).keys, page.keys.filter(key => key !== "send:p8"), "the page: no picked files");
        same(rules.fileList([], "popup", { choices: { p7: ["/x/g.txt"] } }).byKey["send:p7"].title, "", "no name known: an empty title");
        same(rules.chosenRow("/srv/<b>e<i>.txt"), { name: "<b>e<i>.txt", text: "Not sent", tone: "normal", bar: null, status: "", wave: false },
             "a picked file's capsule: its name (plain text), \"Not sent\", no bar");
        same(rules.chosenOffers(), [{ action: "drop", label: "×", available: true, tooltip: "Drop", confirm: false, confirmLabel: "" }], "… its \"×\", which does not ask");
    }

    function sending() {
        const entry = (id, peerId, name, started, extra) => Object.assign({ id: id, peerId: peerId, name: name, started: started, size: 1000, sent: 0,
                                                                            finished: false, succeeded: false }, extra ?? {});
        const old = entry("e-old", "laptop", "a.bin", suite.now - 60000, { sent: 900 });
        const mine = entry("e1", "laptop", "a.bin", suite.now + 50, { sent: 100 });
        const other = entry("e2", "phone", "a.bin", suite.now + 80, { sent: 700 });
        const runningOn = (id, target, extra) => send(id, target, [file("a.bin", "running", Object.assign({ runStartedAt: suite.now, busId: "" }, extra ?? {}))]);
        same(rules.assignBus([old, mine, other], [runningOn("t1", "laptop")]), { "t1/0": "e1" }, "its own run's entry, for its own peer");
        same(rules.assignBus([old, other], [runningOn("t1", "laptop")]), {}, "an earlier run's entry, or another device's, never counts");
        same(rules.assignBus([old, mine, other], [runningOn("t2", "phone"), runningOn("t1", "laptop")]), { "t1/0": "e1", "t2/0": "e2" },
             "two devices at once: each its own peer's entry");
        same(rules.assignBus([entry("e3", "laptop", "a.bin", suite.now - 800)], [runningOn("t1", "laptop")]), { "t1/0": "e3" },
             "Started cut to whole seconds: up to busSlackMs before the run counts");
        same(rules.assignBus([mine], [send("t1", "laptop", [file("a.bin", "running", { runStartedAt: suite.now, busId: "e1" })]), runningOn("t2", "laptop")]), {},
             "an entry a file holds is never given to another");
        same(rules.assignBus([mine], [send("t1", "laptop", [file("b.bin", "running", { runStartedAt: suite.now })])]), {}, "another name: none");
        same(rules.assignBus([entry("e4", "laptop", "a.bin", suite.now, { finished: true, succeeded: true, sent: 1000 })], [runningOn("t1", "laptop")]), {},
             "a running file never takes a finished entry it did not see run");
        // A short /a/x.txt ends before its bus lines are seen; /b/x.txt to the same device
        // starts within busSlackMs and holds: a's entry stays a's, b takes only its own
        const shortThenHeld = [send("t1", "laptop", [file("x.txt", "sent", { path: "/a/x.txt", runStartedAt: suite.now, endedAt: suite.now + 300 }),
                                                      file("x.txt", "running", { path: "/b/x.txt", runStartedAt: suite.now + 400 })])];
        const entryA = entry("ea", "laptop", "x.txt", suite.now - 500, { size: 10, sent: 0 });
        const entryAdone = entry("ea", "laptop", "x.txt", suite.now - 500, { size: 10, sent: 10, finished: true, succeeded: true });
        const entryB = entry("eb", "laptop", "x.txt", suite.now, { size: 5000, sent: 0 });
        same(rules.assignBus([entryA], shortThenHeld), { "t1/0": "ea" }, "the ended short run takes its late entry (not finished yet)");
        same(rules.assignBus([entryAdone], shortThenHeld), { "t1/0": "ea" }, "… or finished: never the held run");
        same(rules.assignBus([entryAdone, entryB], shortThenHeld), { "t1/0": "ea", "t1/1": "eb" }, "… and the held run takes its own");
        same(rules.assignBus([entryB, entryA], shortThenHeld), { "t1/0": "ea", "t1/1": "eb" }, "… in whatever order the bus lists them");
        same(rules.assignBus([entryB], [send("t1", "laptop", [file("x.txt", "skipped", { runStartedAt: suite.now - 5000, endedAt: suite.now - 2000 }),
                                                             file("x.txt", "running", { runStartedAt: suite.now })])]), { "t1/1": "eb" },
             "an ended file never takes an entry that started after it ended");
        same(rules.assignBus([entryB], [send("t1", "laptop", [file("x.txt", "queued", { runStartedAt: 0 })])]), {}, "a file that never ran: none");
        same(rules.mergeOutgoing([old, mine], [Object.assign({}, mine, { sent: 500 }), other]).map(item => item.id + ":" + item.sent),
             ["e-old:900", "e1:500", "e2:700"], "the bus's entries merged by id, the newest data kept");

        const stuck = file("a.bin", "running", { progressAt: suite.now });
        assertEqual(rules.stalledFor(stuck, suite.now + 10 * minute, undefined, false), 0, "progress not readable (the event stream down, no curl): never stalled");
        assertEqual(rules.stalledFor(stuck, suite.now + 10 * minute, undefined, true), 10, "… readable: stalled");
        same(rules.fileRow(send("t1", "laptop", [stuck]), file("a.bin", "running", { progressAt: suite.now, bytes: 400 }), suite.now + 10 * minute, undefined, false),
             { name: "a.bin", text: "Sending…", tone: "normal", bar: { kind: "normal", value: -1 }, status: "sending", wave: true }, "… the row says \"Sending…\", a bar of unknown length, no old percent");
        const devices = [{ id: "p1", name: "laptop", available: true }, { id: "p2", name: "phone", available: true },
                         { id: "p3", name: "tablet", available: true }, { id: "p4", name: "desk", available: false }];
        const sendOf = (label, available, targetIds) => ({ action: "send", label: label, available: available, tooltip: "", confirm: false, confirmLabel: "",
                                                           targetIds: targetIds, cancelIds: [] });
        same(rules.sendButton(devices, [], 2), sendOf("Send", false, []), "Send: no device picked → off");
        same(rules.sendButton(devices, ["p2"], 2), sendOf("Send to phone", true, ["p2"]), "… one device, files chosen: to it");
        same(rules.sendButton(devices, ["p3", "p1", "p2"], 2), sendOf("Send to 3 devices", true, ["p1", "p2", "p3"]),
             "… three devices: one label, the action to all three");
        same(rules.sendButton(devices, ["p1", "p4"], 2), sendOf("Send to laptop", true, ["p1"]),
             "… one of two unavailable: it drops out of the label and of the action");
        same(rules.sendButton(devices, ["p4"], 2), sendOf("Send", false, []), "… only an unavailable one: off");
        same(rules.sendButton(devices, ["gone", "p1"], 2).targetIds, ["p1"], "… a device gone from the tailnet: nothing sent to it");
        same(rules.sendButton(devices, ["p1", "p2"], 0), sendOf("Send to 2 devices", false, ["p1", "p2"]),
             "… nothing chosen (they moved into the transfers): off");
        same(rules.sendButton(null, ["p1"], 2), sendOf("Send", false, []), "… no targets read: off");
        const pageSends = [send("t3", "p3", [file("a", "sent")], { origin: "page" }), send("t2", "p2", [file("a", "running")], { origin: "page" }),
                           send("t1", "p1", [file("a", "queued")], { origin: "page", checking: true }), send("t0", "p1", [file("a", "running")], { origin: "popup" })];
        same(rules.sendButton(devices, ["p1", "p2"], 0, pageSends),
             { action: "cancel", label: "×", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel?", targetIds: ["p1", "p2"], cancelIds: ["t2", "t1"] },
             "the page's sends running, nothing chosen: the \"×\" that asks, stopping them (not the popup's, not the ended one)");
        same(rules.sendButton(devices, ["p1"], 1, pageSends).label, "Send to laptop", "… files chosen again: Send");
        same(rules.sendButton(devices, ["p1"], 0, [pageSends[0], pageSends[3]]).action, "send", "… only the popup's or ended sends: Send");
        same(rules.keptTargets(devices, ["p1", "p2"], ""), ["p1", "p2"], "the choice kept: the devices there and available");
        same(rules.keptTargets(devices, ["p2", "p4", "gone", "p1"], ""), ["p1", "p2"], "… one offline and one gone from the tailnet drop out");
        const phoneOffline = devices.map(device => device.id === "p2" ? Object.assign({}, device, { available: false }) : device);
        const kept = rules.keptTargets(phoneOffline, ["p1", "p2"], "");
        same([kept, rules.keptTargets(devices, kept, ""), rules.sendButton(devices, kept, 2).label], [["p1"], ["p1"], "Send to laptop"],
             "… the phone offline drops out and stays out when it is back: nothing sent to it unasked");
        for (const operation of rules.accountOperations)
            same(rules.keptTargets(devices, ["p1", "p2"], operation), [], "… none while the account changes: " + operation);
        same(rules.keptTargets(devices, ["p1"], "disconnect"), ["p1"], "… a Disconnect keeps it (the same account's devices)");
        same(rules.toggleTarget(devices, ["p1"], "p3"), ["p1", "p3"], "a pill: added");
        same(rules.toggleTarget(devices, ["p1", "p3"], "p1"), ["p3"], "… taken out");
        same(rules.toggleTarget(devices, ["p1"], "p4"), ["p1"], "… an unavailable one never added");
        same(rules.toggleTarget(devices, ["gone", "p4", "p1"], "p2"), ["p1", "p2"], "… what dropped out stays out");

        same(rules.sendReason({ ok: false, failedToStart: true, code: -1, stderr: "", error: "" }), rules.notStarted, "a program that cannot start: the sentence");
        same(rules.sendReason({ ok: false, failedToStart: false, code: -1, stderr: "", error: "argv" }), rules.notStarted, "… one the runner would not run as well");
        same(rules.sendReason({ ok: false, failedToStart: false, code: 1, stderr: "can't send to 100.64.0.9: cannot send files: no", error: "" }),
             "Device can't receive files", "the CLI's refusal, in a few words");
        same(rules.notStarted, "The program could not be started.", "the module's words");

        const line = (files, extra) => rules.transferText(send("t1", "laptop", files, extra));
        same(line([file("a", "queued")], { checking: true }), "Checking…", "the state line: being checked");
        same([line([file("a", "running"), file("b", "queued")]), line([file("a", "sent"), file("b", "sent")]), line([file("a", "sent"), file("b", "skipped")])],
             ["", "", ""], "… running, done, a file skipped: nothing (the files say it)");
        same(line([file("a", "cancelled")]), "Cancelled", "… Cancel");
        same(line([file("a", "cancelled")], { message: "Stopped: disconnected" }), "Stopped: disconnected", "… a stop says why");
        same(line([file("a", "failed", { problem: "Not found", reason: "Not found" })], { message: "Nothing to send" }), "Nothing to send", "… nothing passed the check");
        same(line([file("a", "failed", { reason: rules.notStarted })]), "", "… failed: its file says why");
        same(line([file("a", "cancelled")], { message: "<b>x</b>\n‮y" }), "<b>x</b>��y", "… a message for the screen (shown as plain text)");
        same(rules.transferText(null), "", "… no transfer: nothing");

        same(rules.incomingRow({ name: "a.bin", size: 1000, received: 400 }), { name: "a.bin", text: "Receiving · 40 %", tone: "normal", bar: { kind: "normal", value: 0.4 }, status: "receiving", wave: true },
             "a file coming in: its share and bar");
        same([rules.incomingTitle(1), rules.incomingTitle(0), rules.incomingTitle(undefined)], ["Receiving", "", ""],
             "the header over files coming in: \"Receiving\" while one comes in, none otherwise");
        same(rules.incomingRow({ name: "a.bin", size: -1, received: 400 }), { name: "a.bin", text: "Receiving…", tone: "normal", bar: { kind: "normal", value: -1 }, status: "receiving", wave: true },
             "… its size unknown: a bar of unknown length");
        same(rules.incomingRow({ name: "evil‮gpj", size: 10, received: 20 }).name, "evil�gpj", "… a name for the screen");
        same(rules.incomingRow({ name: "a", size: 10, received: 20 }).bar.value, 1, "… never past full");
        same(rules.incomingRow(null), { name: "", text: "", tone: "normal", bar: null, status: "", wave: false }, "… none: nothing");

        const ended = send("t1", "laptop", [file("a", "sent")], { origin: "popup" });
        assert(rules.shownIn(ended, "page") && rules.shownIn(ended, "popup"), "an ended send from the popup: in both views");
        assert(!rules.shownIn(Object.assign({}, ended, { popupCleared: true }), "popup") && rules.shownIn(Object.assign({}, ended, { popupCleared: true }), "page"),
               "the popup's \"×\": gone there only");
        assert(rules.cleared(Object.assign({}, ended, { popupCleared: true, pageCleared: true })), "cleared in both: gone");
        assert(rules.shownIn(Object.assign({}, ended, { origin: "page" }), "popup"), "the page's send: in the popup too");
        assert(!rules.cleared(Object.assign({}, ended, { origin: "page", pageCleared: true })) && rules.cleared(Object.assign({}, ended, { origin: "page", pageCleared: true, popupCleared: true })),
               "… gone once cleared in both");
        assert(rules.shownIn(send("t1", "laptop", [file("a", "running")], { origin: "popup", popupCleared: true, pageCleared: true }), "popup"),
               "a running send always shows");
        const saved = save("s1", [file("w", "saved")], { origin: "page" });
        assert(rules.shownIn(saved, "popup") && rules.shownIn(saved, "page"), "a save from the page: in both views (the popup's received part)");
        assert(!rules.cleared(Object.assign({}, saved, { pageCleared: true })) && rules.cleared(Object.assign({}, saved, { pageCleared: true, popupCleared: true })),
               "… gone once cleared in both");
    }

    function saveArgv() {
        const options = { curl: "/run/bin/curl", socket: "/run/tailscale/tailscaled.sock", policy: "rename", folder: "/home/user/Downloads/",
                          file: { escaped: "a%20b.jpg", saveAs: "a b.jpg" } };
        const good = rules.saveFileArgv(options);
        same([good.ok, good.argv.slice(0, 2), good.argv.slice(3)],
             [true, ["sh", "-c"], ["sh", "/run/bin/curl", "/run/tailscale/tailscaled.sock", "rename", "/home/user/Downloads", "a%20b.jpg", "a b.jpg", "30"]],
             "one file: the script, then its values as arguments, the folder without its trailing /, the inbox removal's 30 s");
        same([rules.saveFileArgv(Object.assign({}, options, { deleteSeconds: 2 })).argv[10], rules.saveFileArgv(Object.assign({}, options, { deleteSeconds: 0 })).argv[10],
              rules.saveFileArgv(Object.assign({}, options, { deleteSeconds: 1e9 })).argv[10], rules.saveFileArgv(Object.assign({}, options, { deleteSeconds: "x" })).argv[10]],
             ["2", "1", "3600", "30"], "the removal's limit: whole seconds from 1 to 3600, 30 when not a number");
        assertEqual(good.argv[2], rules.saveFileScript, "the script itself");
        assert(!/timeout/.test(rules.saveFileScript), "no time limit in the script");
        assert(rules.saveFileScript.indexOf("-X DELETE") > rules.saveFileScript.indexOf("mv -n -T"), "the inbox copy is deleted only after the rename");
        const script = rules.saveFileScript;
        assert(script.indexOf("trap 'exit 143'") < script.indexOf("mktemp"), "a stop right after mktemp removes the staging folder too");
        assert(script.indexOf("trap 'stopped=1'") > script.indexOf("fetch\\\\n") && script.indexOf("trap 'stopped=1'") < script.indexOf("mv -f -T"),
               "a stop during the rename is noted, not taken mid-rename");
        assert(script.indexOf("trap 'printf \"saved-kept") < script.indexOf("-X DELETE"), "a stop during the DELETE still reports the file saved");
        assert(/--max-time "\$removal" [^\n]*-X DELETE/.test(script), "the DELETE alone has a limit (curl's --max-time)");
        assertEqual(script.split("--max-time").length, 2, "… the fetch has none");
        const bad = changes => rules.saveFileArgv(Object.assign({}, options, changes));
        same(bad({ curl: "curl" }).error, "Needs curl", "curl by a relative name: refused");
        same(bad({ socket: "" }).error, "Needs curl", "no socket: refused");
        same(bad({ policy: "delete" }).error, "Bad setting", "an unknown policy: refused");
        same(bad({ folder: "Downloads" }).error, "Folder not usable", "a relative folder: refused");
        same(bad({ folder: "/home/user/../root" }).error, "Folder not usable", "\"..\" in the folder: refused");
        same(bad({ file: null }).error, "Nothing waiting", "no file: refused");
        for (const escaped of ["", ".", "..", "a/b", "a\nb"])
            same(bad({ file: { escaped: escaped, saveAs: "a" } }).error, "Bad file name", "escaped name " + JSON.stringify(escaped) + ": refused");
        for (const saveAs of [".bashrc", "-rf", "a/b", "a‮b", 7])
            same(bad({ file: { escaped: "x", saveAs: saveAs } }).error, "Bad file name", "save as " + JSON.stringify(saveAs) + ": refused");
        same(bad({ policy: "skip" }).argv[6], "skip", "\"Leave waiting\" passed on");
    }

    function saveLines() {
        const folder = "/home/user/Downloads";
        same(rules.parseSaveLine("progress\t4096", folder), { kind: "progress", bytes: 4096 }, "progress");
        same(rules.parseSaveLine("progress\t0\n", folder), { kind: "progress", bytes: 0 }, "progress with its newline");
        same(rules.parseSaveLine("saved\tphoto.jpg\tphoto (1).jpg", folder),
             { kind: "outcome", state: "saved", rawName: "photo.jpg", name: "photo.jpg", savedAs: "photo (1).jpg", path: "/home/user/Downloads/photo (1).jpg", kept: false, reason: "" },
             "saved");
        same([rules.parseSaveLine("saved-kept\ta\ta", folder).state, rules.parseSaveLine("saved-kept\ta\ta", folder).kept], ["saved", true],
             "saved, the inbox copy kept");
        same(rules.parseSaveLine("left\tphoto.jpg", folder),
             { kind: "outcome", state: "left", rawName: "photo.jpg", name: "photo.jpg", savedAs: "", path: "", kept: true, reason: "name taken" }, "left waiting");
        same(["bad-name", "fetch", "not-placed", "other"].map(reason => rules.parseSaveLine("failed\ta\t" + reason, folder).reason),
             ["Bad name", "Not fetched", "No free name", "Failed"], "failed and why");
        same(rules.parseSaveLine("failed\ta", folder).reason, "Failed", "failed without a reason");
        same(["not-absolute", "not-a-folder", "not-yours", "not-writable", "no-staging", "odd"].map(error => rules.parseSaveLine("error\t" + error, folder).error),
             ["Folder not usable", "Folder not found", "Not your folder", "Folder not writable", "Can't write here", "Folder not usable"], "the folder's errors");
        same(rules.parseSaveLine("saved\ta‮b\tx", folder).name, "a�b", "a name for the screen");
        for (const junk of ["", "progress", "progress\t", "progress\t-1", "progress\t12abc", "progress\t1e5", "progress\t1\t2", "progress\t9999999999999999",
                            "saved\ta", "saved\ta\t", "left", "failed", "error", "skipped\ta", "curl: (7) Failed to connect", "PROGRESS\t1", null, undefined])
            same(rules.parseSaveLine(junk, folder), null, "junk " + JSON.stringify(junk) + ": not a line");
    }

    // A save's progress is its own script's lines: readable while it runs, whatever the event
    // stream does; why a save run ended without its outcome
    function saveProgress() {
        same(rules.saveOffer(2, ""), { available: true, reason: "" }, "Save offered with files waiting");
        same(rules.saveOffer(0, "").available, false, "… not with none");
        same(rules.saveOffer(-1, "").available, false, "… nor with the list unknown");
        for (const operation of ["account", "login", "logout", "addAccount"])
            same(rules.saveOffer(2, operation), { available: false, reason: "Account is changing" }, "not while " + operation + " runs");
        same(rules.saveOffer(2, "disconnect").available, true, "… a Disconnect leaves it on");
        // The save buttons, one rule for the notification, the popup and the panel
        const actions = offers => offers.map(offer => [offer.action, offer.label, offer.available]);
        same(actions(rules.saveOffers(false, 2, "", true)), [["save", "Save", true], ["saveIn", "Save in…", true]], "auto-save off: Save and Save in…");
        same(actions(rules.saveOffers(true, 2, "", true)), [["save", "Save", true]], "auto-save on: only Save (for what it left)");
        same([rules.saveOffers(true, 0, "", true), rules.saveOffers(true, -1, "", true), rules.saveOffers(true, 0, "", undefined)], [[], [], []],
             "… and nothing waiting (or the count unknown): no button at all, not a greyed Save");
        same(actions(rules.saveOffers(true, 0, "", false)), [["save", "Save", false], ["saveIn", "Save in…", false]], "… Taildrop off: both stay, greyed");
        same(actions(rules.saveOffers(true, 2, "", false)), [["save", "Save", true], ["saveIn", "Save in…", true]], "Taildrop off (nothing saves by itself): both");
        same(actions(rules.saveOffers(false, 2, "", false)), [["save", "Save", true], ["saveIn", "Save in…", true]], "… off with auto-save off: both");
        same(actions(rules.saveOffers(false, 2, "", undefined)), [["save", "Save", true], ["saveIn", "Save in…", true]], "… `enabled` not given: on");
        same(actions(rules.saveOffers(false, 0, "", true)), [["save", "Save", false], ["saveIn", "Save in…", false]], "nothing waiting: both shown, neither available");
        same(actions(rules.saveOffers(false, -1, "", true)), [["save", "Save", false], ["saveIn", "Save in…", false]], "… nor with the list unknown");
        same(rules.saveInOffer(false, "", true, false), { available: true, reason: "" }, "Save in… pressed while offered: acts");
        same(rules.saveInOffer(true, "", true, false), { available: false, reason: "Saved automatically" }, "… not offered now (auto-save on): refused, said why");
        same(rules.saveInOffer(true, "", true, true), { available: true, reason: "" }, "… offered when its notification was built: acts");
        same(rules.saveInOffer(true, "", false, false), { available: true, reason: "" }, "… Taildrop off: offered, acts");
        same(rules.saveInOffer(false, "logout", true, true), { available: false, reason: "Account is changing" }, "… the account changing: never");
        same(rules.saveOffers(false, 2, "account", true).map(offer => [offer.available, offer.reason]), [[false, "Account is changing"], [false, "Account is changing"]],
             "the account changing: neither, with the reason");
        same([rules.progressReadable(save("s1", []), false), rules.progressReadable(send("t1", "laptop", []), false),
              rules.progressReadable(send("t1", "laptop", []), true), rules.progressReadable(send("t1", "laptop", []), undefined)],
             [true, false, true, true], "readable: a save always, a send only while the stream is up");
        const stuck = file("a.bin", "running", { progressAt: suite.now, bytes: 400 });
        same(rules.fileRow(save("s1", [stuck]), stuck, suite.now + 3 * minute + 10000, undefined, false),
             { name: "a.bin", text: "No progress for 3 min", tone: "warning", bar: { kind: "warning", value: 0.4 }, status: "stalled", wave: false }, "a save stalls with the event stream down");
        same(rules.fileRow(save("s1", [stuck]), stuck, suite.now + 1000, undefined, false).text, "Saving · 40 %", "… and shows its percent");
        same(rules.saveReason({ ok: false, failedToStart: true, code: -1, error: "" }), rules.notStarted, "a save that cannot start: the sentence");
        same(rules.saveReason({ ok: false, failedToStart: false, code: -1, error: "argv" }), rules.notStarted, "… one the runner would not run");
        same(rules.saveReason({ ok: false, failedToStart: false, code: 143, error: "" }), "Not saved", "ended without saying how: not saved");
        same(rules.saveReason(null), rules.notStarted, "no result: the sentence");
    }

    // A transfer's progress notification: none before notifyAfterMs, its words ("b.jpg · 2 of
    // 3"), Skip (the stalled file's, never "Send now") on a stall, the
    // toast per mode, announced on a stall, done and failed only
    function notifications() {
        const started = suite.now;
        const at = (ms) => started + ms;
        const sending = () => send("t1", "laptop", [file("a.jpg", "running", { size: 1000, bytes: 250, progressAt: at(2500) }), file("b.jpg", "queued", { size: 1000 }),
                                                   file("c.jpg", "queued", { size: 1000 })], { startedAt: started });
        const ask = (transfer, ms, mode, previous, extra) => rules.notification(transfer, at(ms), mode,
            Object.assign({ previous: previous ?? null, transfers: [transfer] }, extra ?? {}));

        same(rules.notifyAfterMs, 3000, "after 3 s");
        assert(!ask(sending(), 2999, "stay").wanted, "none before 3 s");
        const first = ask(sending(), 3000, "stay");
        same([first.wanted, first.summary, first.body, first.progress, first.state, first.actions, first.toast, first.announce],
             [true, "Sending 3 files to laptop", "a.jpg · 1 of 3", 8, "running", [], "whileRunning", false],
             "at 3 s: the device and the count, the current file and its place, the share of bytes, no announce (the toast itself is the start)");
        const second = send("t1", "laptop", [file("a.jpg", "sent"), file("b.jpg", "running", { progressAt: at(2500) }), file("c.jpg", "queued")], { startedAt: started });
        same(ask(second, 4000, "stay").body, "b.jpg · 2 of 3", "the second file under way: \"2 of 3\"");
        const forcedLater = send("t1", "laptop", [file("a.jpg", "running", { runStartedAt: at(100), progressAt: at(2500) }), file("b.jpg", "queued"),
                                                  file("c.jpg", "running", { runStartedAt: at(2000), progressAt: at(2500), forced: true })], { startedAt: started });
        same(ask(forcedLater, 4000, "stay").body, "c.jpg · 3 of 3", "two running (one started at once): the latest started");
        same(ask(Object.assign({}, forcedLater, { files: [file("a.jpg", "sent"), file("b.jpg", "queued"), forcedLater.files[2]] }), 4000, "stay").body, "c.jpg · 3 of 3",
             "… the running one, not a queued one before it");
        const refusedFirst = send("t1", "laptop", [file("a.jpg", "failed", { problem: "Link", reason: "Link" }), file("b.jpg", "running", { progressAt: at(2500) }),
                                                   file("c.jpg", "queued")], { startedAt: started });
        same(ask(refusedFirst, 4000, "stay").body, "b.jpg · 1 of 2", "… a file the check refused is not counted");
        same(ask(sending(), 3000, "brief").toast, "brief", "\"brief\": a brief toast");
        same([ask(sending(), 3000, "").toast, ask(sending(), 3000, "loud").toast], ["whileRunning", "whileRunning"], "no mode or an unknown one: the default, on screen");
        same([rules.notificationMode("brief"), rules.notificationMode("stay"), rules.notificationMode(undefined), rules.notificationMode(3)],
             ["brief", "stay", "stay", "stay"], "the setting read as a mode, \"stay\" by default");
        same(rules.notificationModes.map(mode => mode.value), ["stay", "brief"], "two modes");

        const one = send("t1", "laptop", [file("a.jpg", "running", { size: -1 })], { startedAt: started });
        same([ask(one, 4000, "stay").summary, ask(one, 4000, "stay").progress], ["Sending 1 file to laptop", -1], "one file, its size unknown: -1");
        same(ask(sending(), 4000, "stay", null, { progressKnown: false }).progress, -1, "the event stream down: -1, never an old share");
        const checking = Object.assign(sending(), { checking: true });
        same([ask(checking, 3000, "stay").wanted, ask(checking, 3000, "stay").summary], [true, "Sending 3 files to laptop"], "a send still checked counts as running");
        const saving = save("s1", [file("x.pdf", "saved", { size: 500 }), file("y.pdf", "running", { size: 500, bytes: 0, progressAt: at(2000) })], { startedAt: started });
        same([ask(saving, 3000, "stay").summary, ask(saving, 3000, "stay").body, ask(saving, 3000, "stay").progress], ["Saving 2 files", "y.pdf · 2 of 2", 50],
             "a save: \"Saving 2 files\", the file being saved and its place");
        same(ask(one, 4000, "stay").body, "a.jpg", "one file: its name alone");
        assert(!ask(Object.assign(sending(), { files: sending().files.map(item => Object.assign({}, item, { state: "sent" })) }), 5000, "stay").wanted,
               "a short send that ended without one: none at its end");

        // A stall: its line and Skip on the stalled file only (never "Send now"), announced once
        const stallAt = 2500 + rules.stallMs + 60000;
        const stalled = ask(sending(), stallAt, "stay", first);
        same([stalled.body, stalled.stallKey, stalled.announce], ["a.jpg: No progress for 3 min", "t1/0", true], "a file stalls: its line, announced");
        same(stalled.actions, [{ action: "skip", label: "Skip", key: "t1/0" }], "… Skip for that file only, though files wait behind it");
        const lone = send("t1", "laptop", [file("a.jpg", "running", { progressAt: started })], { startedAt: started });
        const behind = send("t2", "laptop", [file("b.jpg", "queued")], { startedAt: started });
        same(rules.notification(lone, at(rules.stallMs + 1000), "stay", { previous: rules.notification(lone, at(3000), "stay", { transfers: [behind, lone] }),
                                                                          transfers: [behind, lone] }).actions.map(action => action.label), ["Skip"],
             "… a separate send to the same device waiting: still Skip only");
        same(ask(sending(), stallAt + 60000, "stay", stalled).announce, false, "still stalled a minute on: not announced again");
        same(ask(sending(), stallAt + 60000, "stay", stalled).body, "a.jpg: No progress for 4 min", "… the minutes move");
        const moving = send("t1", "laptop", [file("a.jpg", "running", { size: 1000, bytes: 600, progressAt: at(stallAt) }), file("b.jpg", "queued", { size: 1000 }),
                                            file("c.jpg", "queued", { size: 1000 })], { startedAt: started });
        const again = ask(moving, stallAt + 1000, "stay", stalled);
        same([again.body, again.actions, again.announce, again.stallKey], ["a.jpg · 1 of 3", [], false, ""], "moving again: the name back, no actions, nothing announced");
        const saveStall = save("s1", [file("y.pdf", "running", { progressAt: started }), file("z.pdf", "queued")], { startedAt: started });
        const saveStalled = ask(saveStall, rules.stallMs + 1000, "stay", ask(saveStall, 3000, "stay"));
        same([saveStalled.body, saveStalled.actions.map(action => action.label)], ["y.pdf: No progress for 2 min", ["Skip"]], "a save's stall: its line, Skip only (no \"Fetch now\")");
        const alone = send("t1", "laptop", [file("a.jpg", "running", { progressAt: started })], { startedAt: started });
        same(ask(alone, rules.stallMs + 1000, "stay", ask(alone, 3000, "stay")).actions.map(action => action.label), ["Skip"],
             "nothing waits behind it: Skip only");
        same(ask(alone, rules.stallMs + 1000, "stay", ask(alone, 3000, "stay"), { progressKnown: false }).stallKey, "",
             "a send's progress unknown: never stalled");

        // Skip: the next file goes on, nothing announced
        const skipped = send("t1", "laptop", [file("a.jpg", "skipped"), file("b.jpg", "running", { progressAt: at(stallAt) }), file("c.jpg", "queued")], { startedAt: started });
        const afterSkip = ask(skipped, stallAt + 1000, "stay", stalled);
        same([afterSkip.body, afterSkip.actions, afterSkip.announce, afterSkip.state], ["b.jpg · 2 of 3", [], false, "running"], "Skip: the next file named, nothing announced");

        // The end
        const done = send("t1", "laptop", [file("a.jpg", "sent"), file("b.jpg", "sent")], { startedAt: started });
        const ended = ask(done, 9000, "stay", first);
        same([ended.wanted, ended.summary, ended.body, ended.progress, ended.state, ended.actions, ended.announce],
             [true, "Sent to laptop", "", 100, "done", [], true], "done: \"Sent to laptop\", full, announced");
        same(ask(done, 9000, "stay", ended).announce, false, "… once");
        const savedAll = save("s1", [file("x.pdf", "saved"), file("y.pdf", "saved")], { startedAt: started });
        same([ask(savedAll, 9000, "brief", first).summary, ask(savedAll, 9000, "brief", first).toast], ["Saved 2 files", "brief"], "a save done: \"Saved 2 files\"");
        const failed = send("t1", "laptop", [file("a.jpg", "sent"), file("b.jpg", "failed", { reason: "the peer went away" }), file("c.jpg", "sent")], { startedAt: started });
        same([ask(failed, 9000, "stay", first).summary, ask(failed, 9000, "stay", first).state, ask(failed, 9000, "stay", first).announce],
             ["1 of 3 not sent · the peer went away", "failed", true], "failed: how many and why, announced");
        const saveFailed = save("s1", [file("x.pdf", "failed", { reason: "Not saved" })], { startedAt: started });
        same(ask(saveFailed, 9000, "stay", first).summary, "1 of 1 not saved · Not saved", "a save failed: \"not saved\"");
        const cancelled = send("t1", "laptop", [file("a.jpg", "cancelled"), file("b.jpg", "cancelled"), file("c.jpg", "cancelled")], { startedAt: started });
        const stopped = ask(cancelled, 9000, "stay", stalled);
        same([stopped.summary, stopped.body, stopped.state, stopped.actions, stopped.announce], ["Sending 3 files to laptop", "Cancelled", "cancelled", [], false],
             "Cancel: cancelled, said in the body, nothing announced");
        const stoppedBy = ask(Object.assign({}, cancelled, { message: "Stopped: disconnected" }), 9000, "stay", first);
        same([stoppedBy.body, stoppedBy.state, stoppedBy.announce], ["Stopped: disconnected", "cancelled", true], "a stop not by Cancel: says why, announced");
        same(ask(Object.assign({}, cancelled, { message: "Stopped" }), 9000, "stay", stoppedBy).announce, false, "… once");

        // Announced once per file that stalls: not again when it stalls again, when its
        // progress could not be read for a while, or when Skip leaves another stalled file
        const restalled = ask(sending(), stallAt + 5 * minute, "stay", again);
        same([restalled.stallKey, restalled.announce, restalled.stalled], ["t1/0", false, ["t1/0"]], "the same file stalls again after moving: not announced again");
        const unknown = ask(sending(), stallAt + 60000, "stay", stalled, { progressKnown: false });
        same([unknown.stallKey, unknown.announce, unknown.stalled], ["", false, ["t1/0"]], "progress unknown for a while: no stall, nothing forgotten");
        same(ask(sending(), stallAt + 2 * minute, "stay", unknown).announce, false, "… readable again: not announced again");
        const both = send("t1", "laptop", [file("a.jpg", "running", { progressAt: started }), file("b.jpg", "running", { progressAt: started }),
                                           file("c.jpg", "queued")], { startedAt: started });
        const bothStalled = ask(both, rules.stallMs + minute, "stay", first);
        same([bothStalled.stallKey, bothStalled.stalled, bothStalled.announce], ["t1/0", ["t1/0", "t1/1"], true], "two files stall: the first's actions, both remembered, announced once");
        const skipA = send("t1", "laptop", [file("a.jpg", "skipped"), file("b.jpg", "running", { progressAt: started }), file("c.jpg", "queued")], { startedAt: started });
        const afterSkipA = ask(skipA, rules.stallMs + minute + 1000, "stay", bothStalled);
        same([afterSkipA.stallKey, afterSkipA.body.startsWith("b.jpg: No progress"), afterSkipA.announce], ["t1/1", true, false],
             "Skip on the first: the other stalled one shown, nothing announced");
        const laterB = send("t1", "laptop", [file("a.jpg", "skipped"), file("b.jpg", "running", { progressAt: at(stallAt) }), file("c.jpg", "queued")], { startedAt: started });
        same(ask(laterB, stallAt + rules.stallMs + 1000, "stay", afterSkip).announce, true, "a file that had not stalled before stalls: announced");
        same(ask(null, 9000, "stay").wanted, false, "no transfer: none");
        same(ask(send("t1", "<b>lap</b>\u202e", [file("a\u202e.jpg", "running")], { startedAt: started }), 4000, "stay").body, "a\ufffd.jpg",
             "names as plain, safe text");
    }

    // Taildrop turned off: the send files not started cancelled, the running ones and the saves
    // left alone
    function offStop() {
        const file = (name, state) => ({ name: name, state: state, size: 4, bytes: 0, progressAt: 0, token: 0, forced: false, reason: "", endedAt: 0 });
        const running = { id: "send-1", kind: "send", checking: false, message: "", files: [file("a", "running"), file("b", "queued"), file("c", "sent")] };
        const checking = { id: "send-2", kind: "send", checking: true, message: "", files: [file("d", "queued")] };
        const ended = { id: "send-3", kind: "send", checking: false, message: "", files: [file("e", "sent")] };
        const saving = { id: "save-1", kind: "save", message: "", files: [file("f", "running"), file("g", "queued")] };
        const result = rules.offStop([checking, running, ended, saving]);
        same(result[1].files.map(item => item.state), ["running", "cancelled", "sent"], "off: the running file goes on, the queued one cancelled, the sent one kept");
        same([result[1].message, rules.transferState(result[1])], ["Stopped: Taildrop off", "running"], "… its line says why once the running file ends");
        same([result[0].checking, result[0].files[0].state, rules.transferText(result[0])], [false, "cancelled", "Stopped: Taildrop off"], "a send being checked: cancelled whole");
        assert(result[2] === ended && result[3] === saving, "an ended send and the saves: the same objects");
        same(rules.offStop(null), [], "no list: none");
    }
}
