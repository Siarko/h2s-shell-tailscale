import QtQuick
import qs.api
import qs.tests
import ".."

// The page's list of transfers (TaildropSection) on a stand-in client: a title per transfer
// with Cancel while it runs and Clear once it ended, a row per file for every state (its
// text, its bar, Skip, a send's "Send now", a save's "Fetch now"), each button calling the
// client with its transfer and file; files still coming in as rows without buttons; a row
// keeps its identity when transfers come and go around it (the model is keys); names from
// other people's devices as plain text; the device pills as toggles, Send's label and the
// devices it sends to from one rule; the transfers' notification setting. Then the bar popup on transfers (popup()): one panel or
// two, the files panel's headers and rows, the rows under the devices.
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop's transfers on the page and in the popup"

    readonly property string crafted: "<b>x</b><img src=\"http://example.invalid/\">"
    readonly property real now: 1800000000000
    readonly property real minute: 60000

    property Component _section: Component {
        TaildropSection {
            width: 600
        }
    }
    property Component _popup: Component {
        TailscalePopup {
            width: implicitWidth
        }
    }

    function same(actual, expected, message) {
        assertEqual(JSON.stringify(actual), JSON.stringify(expected), message);
    }

    function findAll(item, name) {
        const found = [];
        const walk = node => {
            if (!node)
                return;
            if (node.objectName === name)
                found.push(node);
            for (const child of node.children ?? [])
                walk(child);
        };
        walk(item);
        return found;
    }

    function shown(item) {
        if (!item)
            return false;
        for (let node = item; node; node = node.parent)
            if (node.visible === false)
                return false;
        return true;
    }

    function file(name, state, extra) {
        return Object.assign({ name: name, path: "/home/user/" + name, size: 1000, bytes: 0, state: state, progressAt: suite.now, token: 1,
                               forced: false, reason: "", problem: "", savedAs: "", busId: "", runStartedAt: 0, endedAt: 0 }, extra ?? {});
    }
    function send(id, targetName, files, extra) {
        return Object.assign({ id: id, kind: "send", targetId: "p-" + targetName, targetName: targetName, targetArgument: "100.64.0.9", origin: "page",
                               checking: false, message: "", pageCleared: false, popupCleared: false, files: files }, extra ?? {});
    }
    function save(id, files, extra) {
        return Object.assign({ id: id, kind: "save", targetId: "", targetName: "", origin: "page", message: "", pageCleared: false, popupCleared: false,
                               files: files }, extra ?? {});
    }

    // A client with what the section reads; its taildrop a plain object whose calls are recorded
    function fakeClient() {
        return Qt.createQmlObject("import QtQuick\nQtObject { property string cli: \"present\"; property bool busy: false; property string operation: \"\"; "
            + "property string userName: \"tester\"; property var view: ({ phase: \"running\" }); property var taildrop: null; property var module: null }", suite, "fakeClient");
    }
    function taildropOf(calls, transfers, extra) {
        const record = name => (...args) => {
            calls.push([name].concat(args));
            return true;
        };
        return Object.assign({
            isOperator: true, canSave: true, targets: [], targetIds: [], sendButton: TaildropTransferRules.sendButton([], [], 0), chosen: [], inputProblems: [], sendError: "",
            waitingCount: 0, waiting: [], busWaiting: false, incoming: [], saveError: "", folder: "/home/user/Downloads", folderIsDefault: true,
            folderNote: "", conflict: "rename", autoSave: false, now: suite.now, stallMs: 2 * suite.minute, maxParallel: 4, progressKnown: true,
            transfers: transfers,
            skipFile: record("skip"), nowFile: record("now"), cancelTransfer: record("cancel"), dismissTransfer: record("clear"),
            toggleTarget: record("toggle"), sendFiles: record("send")
        }, extra ?? {});
    }

    // The delegate shown for `key`, null none
    function itemOf(section, key) {
        return findAll(section, "taildropTransferItem").find(item => item.modelData === key && shown(item)) ?? null;
    }
    // A file's row by its key → { text, bar, buttons [label…], button(label) }
    function rowOf(section, key) {
        const item = itemOf(section, key);
        if (item === null)
            return null;
        const bar = findAll(item, "taildropFileBar")[0];
        const buttons = findAll(item, "taildropNow").concat(findAll(item, "taildropFileCancel")).filter(button => shown(button));
        return {
            name: findAll(item, "taildropFileName")[0].text,
            text: findAll(item, "taildropFileState")[0].text,
            bar: shown(bar) ? [bar.kind, Math.round(bar.value * 100) / 100] : null,
            buttons: buttons.map(button => button.label),
            button: label => buttons.find(button => button.label === label) ?? null
        };
    }
    function titleOf(section, key) {
        const item = itemOf(section, key);
        if (item === null)
            return null;
        const state = findAll(item, "taildropTransferState")[0];
        const buttons = findAll(item, "taildropTransferCancel").concat(findAll(item, "taildropTransferClear")).filter(button => shown(button));
        return { title: findAll(item, "taildropTransferTitle")[0].text, state: shown(state) ? state.text : "", buttons: buttons.map(button => button.label),
                 button: label => buttons.find(button => button.label === label) ?? null };
    }

    function run() {
        const calls = [];
        const fake = fakeClient();
        const sending = send("send-2", "laptop", [
            file("a.txt", "sent"),
            file("b.txt", "running", { bytes: 400, progressAt: suite.now - 3 * suite.minute - 5000 }),
            file("c.txt", "queued"),
            file("d.txt", "failed", { reason: "Not readable" }),
            file("e.txt", "skipped")
        ]);
        const saving = save("save-1", [
            file("f.bin", "saved", { savedAs: "f (1).bin" }),
            file("g.bin", "left"),
            file("h.bin", "running", { bytes: 0, progressAt: suite.now - 2 * suite.minute }),
            file("i.bin", "queued")
        ]);
        const done = send("send-1", "phone", [file("j.txt", "sent"), file("k.txt", "cancelled")], { message: "Stopped: disconnected" });
        fake.taildrop = taildropOf(calls, [sending, saving, done], { incoming: [{ name: "l.iso", size: 2000, received: 500 }] });
        const section = _section.createObject(null, { client: fake });

        // --- the titles: Cancel while running, Clear once ended ---
        const keys = findAll(section, "taildropTransferItem").filter(item => shown(item)).map(item => item.modelData);
        same(keys, ["send-2", "send-2/0", "send-2/1", "send-2/2", "send-2/3", "send-2/4", "save-1", "save-1/0", "save-1/1", "save-1/2", "save-1/3",
                    "send-1", "send-1/0", "send-1/1"], "one list, newest first: a title, then its files");
        const titles = ["send-2", "save-1", "send-1"].map(key => titleOf(section, key));
        same(titles.map(title => [title.title, title.state, title.buttons]),
             [["To laptop · 5 files", "", ["×"]], ["Saving 4 files", "", ["×"]], ["To phone · 2 files", "Stopped: disconnected", ["Clear"]]],
             "titles, the stop's words, the \"×\" or Clear");
        same([titles[0].button("×").confirm, titles[0].button("×").confirmLabel, titles[0].button("×").tooltip, titles[2].button("Clear").confirm],
             [true, "Cancel?", "Cancel all files", false], "… the \"×\" asks \"Cancel?\" first; Clear does not");

        // --- the rows: texts, bars, buttons with their words ---
        const rows = key => {
            const row = rowOf(section, key);
            return row === null ? null : [row.name, row.text, row.bar, row.buttons];
        };
        same(rows("send-2/0"), ["a.txt", "Sent", ["success", 1], []], "sent: full, green, no button");
        same(rows("send-2/1"), ["b.txt", "No progress for 3 min", ["warning", 0.4], ["×"]], "stalled send: the stall line, the bar in warning, its \"×\" only");
        same(rows("send-2/2"), ["c.txt", "Queued", null, ["Send now", "×"]], "queued: no bar, \"Send now\" and the \"×\"");
        same(rows("send-2/3"), ["d.txt", "Not readable", ["warning", 1], []], "failed: why, the bar in warning");
        same(rows("send-2/4"), ["e.txt", "Cancelled", null, []], "its own \"×\" taken: \"Cancelled\", no bar, no button");
        const fileCancel = rowOf(section, "send-2/2").button("×");
        same([fileCancel.confirm, fileCancel.confirmLabel, fileCancel.tooltip, fileCancel.kind], [true, "Cancel?", "Cancel this file", "danger"],
             "… a file's \"×\" asks \"Cancel?\" first");
        same([String(findAll(itemOf(section, "send-2/1"), "taildropFileState")[0].color), String(findAll(itemOf(section, "send-2/0"), "taildropFileState")[0].color)],
             [String(Api.theme.warning), String(Api.theme.success)], "… the stall's text in the warning tone, \"Sent\" in success");
        same(rows("save-1/0"), ["f.bin", "Saved as f (1).bin", ["success", 1], []], "saved under another name");
        same(rows("save-1/1"), ["g.bin", "Left waiting · name taken", null, []], "left waiting");
        same(rows("save-1/2"), ["h.bin", "No progress for 2 min", ["warning", 0], ["×"]], "stalled save: its \"×\" only");
        same(rows("save-1/3"), ["i.bin", "Queued", null, ["Fetch now", "×"]], "a queued save: \"Fetch now\"");
        same(rows("send-1/1"), ["k.txt", "Cancelled", null, []], "cancelled");

        // Files still coming in: rows without buttons
        const incoming = findAll(section, "taildropIncoming").filter(item => shown(item));
        same(incoming.map(item => [findAll(item, "taildropFileName")[0].text, findAll(item, "taildropFileState")[0].text,
                                   findAll(item, "taildropFileCancel").concat(findAll(item, "taildropNow")).filter(button => shown(button)).length]),
             [["l.iso", "Receiving · 25 %", 0]], "a file coming in: its share, no button");

        // --- every button calls the client with its transfer and file ---
        rowOf(section, "send-2/1").button("×").clicked();
        rowOf(section, "send-2/2").button("Send now").clicked();
        rowOf(section, "save-1/3").button("Fetch now").clicked();
        rowOf(section, "send-2/2").button("×").clicked();
        titleOf(section, "save-1").button("×").clicked();
        titleOf(section, "send-1").button("Clear").clicked();
        same(calls, [["skip", "send-2", 1], ["now", "send-2", 2], ["now", "save-1", 3], ["skip", "send-2", 2], ["cancel", "save-1"], ["clear", "send-1", "page"]],
             "a file's \"×\", \"Send now\", \"Fetch now\", a transfer's \"×\", Clear: each on its own transfer and file");

        // --- a row keeps its identity while the list changes around it ---
        const before = { title: itemOf(section, "send-2"), stalled: itemOf(section, "send-2/1"), saveRow: itemOf(section, "save-1/2") };
        const moved = send("send-2", "laptop", sending.files.map((item, index) => index === 1 ? Object.assign({}, item, { bytes: 900, progressAt: suite.now }) : item));
        const fresh = send("send-3", "desk", [file("m.txt", "queued")]);
        fake.taildrop = taildropOf(calls, [fresh, moved, saving], { incoming: [] });
        same(findAll(section, "taildropTransferItem").filter(item => shown(item)).map(item => item.modelData).slice(0, 4), ["send-3", "send-3/0", "send-2", "send-2/0"],
             "a new transfer on top; the cleared one gone");
        assert(itemOf(section, "send-1") === null && itemOf(section, "send-1/0") === null, "… its title and rows gone with it");
        assert(itemOf(section, "send-2") === before.title && itemOf(section, "send-2/1") === before.stalled && itemOf(section, "save-1/2") === before.saveRow,
               "… the others keep their rows (the same delegates)");
        same(rows("send-2/1"), ["b.txt", "90 %", ["normal", 0.9], ["×"]], "… and show their file's news: moving again, out of warning");
        same(rows("send-3/0"), ["m.txt", "Queued", null, ["Send now", "×"]], "the new transfer's row");
        same(findAll(section, "taildropIncoming").filter(item => shown(item)).length, 0, "the file that came in: its row gone");

        // A send's progress unknown (the event stream down): "Sending…" and a bar of unknown length
        fake.taildrop = taildropOf(calls, [moved], { progressKnown: false });
        same(rows("send-2/1"), ["b.txt", "Sending…", ["normal", -1], ["×"]], "no progress readable: \"Sending…\", never a stall");
        // Being checked: "Checking…", and the "×"
        fake.taildrop = taildropOf(calls, [send("send-4", "laptop", [file("n.txt", "queued")], { checking: true })]);
        same(["state", "buttons"].map(field => titleOf(section, "send-4")[field]), ["Checking…", ["×"]], "being checked: said, the \"×\" offered");

        // --- names from other people's devices: plain text ---
        fake.taildrop = taildropOf(calls, [send("send-5", crafted, [file(crafted, "running", { bytes: 10 })])],
                                   { incoming: [{ name: crafted, size: -1, received: 0 }] });
        const texts = [];
        const walk = node => {
            if (!node)
                return;
            if (node instanceof Text && shown(node) && String(node.text).indexOf("<img") >= 0)
                texts.push(node);
            for (const child of node.children ?? [])
                walk(child);
        };
        walk(section);
        assert(texts.length >= 3, "the crafted device and file names shown: title, row, incoming (" + texts.length + ")");
        for (const text of texts)
            assert(text.textFormat === Text.PlainText && text.text.indexOf(crafted) >= 0, "… as plain text, kept literally: " + String(text.text).slice(0, 60));

        // Cleared from the page: not listed
        fake.taildrop = taildropOf(calls, [send("send-6", "laptop", [file("o.txt", "sent")], { pageCleared: true, origin: "popup" })]);
        same(findAll(section, "taildropTransferItem").filter(item => shown(item)).length, 0, "cleared on the page (still in the popup): not listed");

        // --- several devices: the pills are toggles, Send's label and devices one decision ---
        const devices = [{ id: "p1", name: "laptop", note: "", available: true, argument: "100.64.0.1" },
                         { id: "p2", name: "phone", note: "", available: true, argument: "100.64.0.2" },
                         { id: "p3", name: "tablet", note: "", available: true, argument: "100.64.0.3" },
                         { id: "p4", name: "desk", note: "offline", available: false, argument: "100.64.0.4" }];
        const chosenOnce = ["/home/user/a.txt", "/home/user/b.txt"];
        const pickedState = picked => taildropOf(calls, [], { targets: devices, targetIds: picked, chosen: chosenOnce,
                                                              sendButton: TaildropTransferRules.sendButton(devices, picked, chosenOnce.length) });
        const pills = () => findAll(section, "taildropTarget").filter(pill => shown(pill));
        const sendButton = () => findAll(section, "taildropSend").find(button => shown(button));
        calls.length = 0;
        fake.taildrop = pickedState([]);
        same(pills().map(pill => [pill.label, pill.picked, pill.enabled]),
             [["laptop", false, true], ["phone", false, true], ["tablet", false, true], ["desk · offline", false, false]], "a pill per device, none picked, the offline one off");
        same([sendButton().label, sendButton().available], ["Send", false], "… Send: no device, off");
        pills()[0].clicked();
        pills()[2].clicked();
        same(calls, [["toggle", "p1"], ["toggle", "p3"]], "a pill's click toggles its device in the client");
        fake.taildrop = pickedState(["p2"]);
        same([sendButton().label, pills().map(pill => pill.picked)], ["Send to phone", [false, true, false, false]], "one picked: \"Send to phone\"");
        fake.taildrop = pickedState(["p1", "p2", "p3"]);
        same([sendButton().label, sendButton().available, pills().map(pill => pill.picked)], ["Send to 3 devices", true, [true, true, true, false]],
             "three picked: \"Send to 3 devices\", three pills lit");
        calls.length = 0;
        sendButton().clicked();
        same(calls, [["send"]], "… one click, one request for all three: the client sends the files chosen once to sendButton's devices");
        same(fake.taildrop.sendButton.targetIds, ["p1", "p2", "p3"], "… which are the three the label counts");
        // The pills' model is the devices' ids: a read that rebuilds every device keeps each pill
        const pillsBefore = pills();
        const reread = devices.map(device => Object.assign({}, device, device.id === "p3" ? { available: false, note: "offline" } : {}));
        fake.taildrop = taildropOf(calls, [], { targets: reread, targetIds: ["p1"], chosen: chosenOnce, sendButton: TaildropTransferRules.sendButton(reread, ["p1"], 2) });
        assert(pills().every((pill, index) => pill === pillsBefore[index]), "the devices read again (new objects): the same pills");
        same(pills().map(pill => [pill.label, pill.picked, pill.enabled]),
             [["laptop", true, true], ["phone", false, true], ["tablet · offline", false, false], ["desk · offline", false, false]], "… showing each its own device's news");
        fake.taildrop = pickedState(["p1", "p4"]);
        same([sendButton().label, pills().map(pill => pill.picked)], ["Send to laptop", [true, false, false, false]], "an unavailable device drops out of the label and the pills");
        // The page's sends running, nothing chosen: Send becomes the "×" that asks and stops them
        const runningSends = [send("send-12", "phone", [file("a.txt", "running")]), send("send-11", "laptop", [file("a.txt", "running")], { origin: "popup" })];
        fake.taildrop = taildropOf(calls, runningSends, { targets: devices, targetIds: ["p1"], chosen: [],
                                                         sendButton: TaildropTransferRules.sendButton(devices, ["p1"], 0, runningSends) });
        same([sendButton().label, sendButton().confirm, sendButton().confirmLabel, sendButton().available], ["×", true, "Cancel?", true],
             "the page's sends running, nothing chosen: Send turns into the \"×\" that asks");
        calls.length = 0;
        sendButton().clicked();
        same(calls, [["cancel", "send-12"]], "… answered: it stops the page's sends (not the popup's)");
        fake.taildrop = pickedState(["p1"]);
        same([sendButton().label, sendButton().confirm], ["Send to laptop", false], "… files chosen again: Send, without asking");
        fake.taildrop = taildropOf(calls, [send("send-7", "laptop", [file("a.txt", "queued")]), send("send-8", "phone", [file("a.txt", "queued")]),
                                           send("send-9", "tablet", [file("a.txt", "queued")])]);
        same(findAll(section, "taildropTransferTitle").filter(title => shown(title)).map(title => title.text),
             ["To laptop · 1 file", "To phone · 1 file", "To tablet · 1 file"], "three transfers from one Send: a title each");

        section.destroy();
        fake.destroy();
        notificationSetting();
        popup();
    }

    // The setting row for the transfers' notifications: its two choices, the module's value
    // shown (the default when none), a choice written through the module's handle
    function notificationSetting() {
        const written = [];
        const fake = fakeClient();
        fake.taildrop = taildropOf([], []);
        const moduleWith = stored => ({ value: key => key === "taildropNotifications" ? stored : undefined,
                                        setValue: (key, value) => { written.push([key, value]); return ""; } });
        fake.module = moduleWith(undefined);
        let section = _section.createObject(null, { client: fake });
        let dropdown = findAll(section, "taildropNotifications")[0];
        assert(shown(dropdown), "the setting's row on the page");
        same(dropdown.options.map(option => option.label), ["On screen until done", "Briefly, then in the notification list"], "… its two choices");
        assertEqual(dropdown.value, "stay", "none set: on screen until done");
        dropdown.picked("brief");
        same(written, [["taildropNotifications", "brief"]], "a choice written as the module's setting");
        section.destroy();
        fake.module = moduleWith("brief");
        section = _section.createObject(null, { client: fake });
        assertEqual(findAll(section, "taildropNotifications")[0].value, "brief", "the setting's value shown");
        section.destroy();
        fake.destroy();
    }

    // A client with what the bar popup reads; its taildrop as taildropOf's
    function popupClient() {
        return Qt.createQmlObject("import QtQuick\nQtObject { property string cli: \"present\"; property bool busy: false; property bool canChange: true; "
            + "property string operation: \"\"; property string authUrl: \"\"; property var view: ({ phase: \"running\", exitNode: null, attention: null }); "
            + "property var entry: ({ state: \"activated\", status: \"Tailnet only\", attention: null }); property var currentAccount: ({ loginName: \"\", tailnet: \"\" }); "
            + "property var device: null; property var exitNodes: ({ own: [], countries: [], current: null, suggested: null, count: 0 }); "
            + "property var devices: []; property var taildrop: null }", suite, "popupClient");
    }

    // The bar popup on transfers: one panel with 2 files or fewer (the rows under the device,
    // the stall line with Skip and "Send now"), two with more (the device rows only their
    // one-line state, the files panel with a header per device and its rows), back to one when
    // a transfer is cleared; the files panel's rows keep their identity; names as plain text;
    // the popup at its widest still fits a 1366-px screen.
    function popup() {
        const calls = [];
        const fake = popupClient();
        const device = (id, name) => ({ id: id, name: name, online: true, ipv4: "100.64.0.9", canReceiveFiles: true });
        fake.devices = [device("p-laptop", "laptop"), device("p-phone", "phone"), device("p-desk", "desk")];
        const popupExtra = extra => Object.assign({ popupChoices: {}, popupNotes: {}, popupKept: [], statusText: "", waitingCount: 0,
                                                    chooseForPopup: () => true, sendChoice: () => true, dropChoice: () => {}, dropPopupNote: () => {},
                                                    save: () => true }, extra ?? {});
        const mine = (id, targetName, files, extra) => send(id, targetName, files, Object.assign({ origin: "popup" }, extra ?? {}));
        const stalled = file("a.txt", "running", { bytes: 400, progressAt: suite.now - 3 * suite.minute });

        // --- 2 files to one device: one panel, the line under the device ---
        fake.taildrop = taildropOf(calls, [mine("send-2", "laptop", [file("b.txt", "queued")]), mine("send-1", "laptop", [stalled])], popupExtra());
        const view = _popup.createObject(null, { client: fake, _ready: true });
        const sendRow = id => findAll(view, "tailscalePopupSendRow").find(row => row.deviceId === id) ?? null;
        const inside = (item, name) => findAll(item, name).filter(found => shown(found));
        const panelShown = () => shown(findAll(view, "taildropFilesPanel")[0]);
        const mainWidth = Api.theme.popupWidth("tailscale", 320);
        same([view.split, panelShown(), view.implicitWidth], [false, false, mainWidth], "2 files: one panel, the popup's own width");
        const laptop = sendRow("p-laptop");
        same([inside(laptop, "taildropPopupSent")[0]?.text, inside(laptop, "taildropPopupState")[0]?.text, inside(laptop, "taildropPopupCancel").length],
             ["2 files", "20 %", 1], "… under the device: both sends on one line (the second queued behind the first is there), the share, the \"×\"");
        same(inside(laptop, "taildropPopupStall")[0]?.text, "a.txt · No progress for 3 min", "… the stalled file's line");
        same(inside(laptop, "taildropPopupFileCancel").concat(inside(laptop, "taildropPopupNow")).map(button => button.label), ["×"], "… with its \"×\" only");
        same([inside(laptop, "taildropPopupCancel")[0].label, inside(laptop, "taildropPopupCancel")[0].confirm, inside(laptop, "taildropPopupFileCancel")[0].confirm],
             ["×", true, true], "… both \"×\" ask first");
        calls.length = 0;
        inside(laptop, "taildropPopupFileCancel")[0].clicked();
        inside(laptop, "taildropPopupCancel")[0].clicked();
        same(calls, [["skip", "send-1", 0], ["cancel", "send-2"], ["cancel", "send-1"]],
             "the stalled file's \"×\" stops it; the line's \"×\" stops both sends to the device");
        same([sendRow("p-phone").visible, sendRow("p-desk").visible], [false, false], "… nothing under the other devices");

        // The received part: "Saving 1 of 2", its bar, a stalled file's "Fetch now"
        fake.taildrop = taildropOf(calls, [save("save-1", [file("g.bin", "running", { progressAt: suite.now - 2 * suite.minute }), file("h.bin", "queued")])],
                                   popupExtra({ waitingCount: 1, statusText: "1 file received" }));
        const saved = findAll(view, "tailscalePopupSaved")[0];
        same([view.split, inside(saved, "taildropPopupState")[0]?.text, shown(findAll(saved, "taildropPopupProgress")[0]), inside(saved, "taildropPopupCancel").length],
             [false, "Saving 1 of 2", true, 1], "a save of 2 files: one panel, \"Saving 1 of 2\", the bar, the \"×\"");
        same(findAll(saved, "taildropPopupProgress")[0].kind, "warning", "… a file stalled: the bar in warning");
        same(inside(saved, "taildropPopupStall")[0]?.text, "g.bin · No progress for 2 min", "… a stalled file's line");
        same(inside(saved, "taildropPopupFileCancel").concat(inside(saved, "taildropPopupNow")).map(button => button.label), ["×"], "… its \"×\"");
        fake.taildrop = taildropOf(calls, [save("save-1", [file("f.bin", "saved"), file("g.bin", "saved", { savedAs: "g (1).bin" })])], popupExtra());
        calls.length = 0;
        same([inside(saved, "taildropPopupState")[0]?.text, inside(saved, "taildropPopupClear").map(button => button.label)], ["Saved 2 files", ["Clear"]], "… ended: how it went, Clear");
        inside(saved, "taildropPopupClear")[0].clicked();
        same(calls, [["clear", "save-1", "popup"]], "… which clears it from the popup");

        // --- one file each to three devices: two panels ---
        const three = [mine("send-5", "desk", [file("c.txt", "queued")]), mine("send-4", "phone", [file("b.txt", "running", { bytes: 100 })]),
                       mine("send-3", "laptop", [stalled])];
        fake.taildrop = taildropOf(calls, three, popupExtra());
        const filesWidth = Api.theme.popupWidth("tailscaleTransfers", 300);
        same([view.split, panelShown()], [true, true], "one file each to three devices: two panels");
        assert(view.implicitWidth >= mainWidth + 1 + filesWidth, "… the popup as wide as both and the rule (" + view.implicitWidth + ")");
        const panel = findAll(view, "taildropFilesPanel")[0];
        const titles = () => inside(panel, "taildropPanelTitle").map(text => text.text);
        same(titles(), ["desk", "phone", "laptop"], "… a header per device");
        const panelItem = key => findAll(panel, "taildropPanelItem").find(item => item.modelData === key && shown(item)) ?? null;
        same(findAll(panel, "taildropPanelItem").filter(item => shown(item)).map(item => item.modelData),
             ["send:p-desk", "send-5/0", "send:p-phone", "send-4/0", "send:p-laptop", "send-3/0"], "… each with its file's row under it");
        same([findAll(panelItem("send-3/0"), "taildropFileState")[0].text, inside(panelItem("send-3/0"), "taildropFileCancel").length, inside(panelItem("send-3/0"), "taildropNow").length],
             ["No progress for 3 min", 1, 0], "… the stalled file's row: its line and its \"×\", no \"Send now\"");
        same([inside(panelItem("send-5/0"), "taildropNow").length, inside(panelItem("send-5/0"), "taildropFileCancel").length], [1, 1],
             "… a queued file's row: \"Send now\" and its \"×\"");
        const laptopSplit = sendRow("p-laptop");
        same([inside(laptopSplit, "taildropPopupSent")[0]?.text, inside(laptopSplit, "taildropPopupState")[0]?.text, inside(laptopSplit, "taildropPopupStall").length,
              inside(laptopSplit, "taildropPopupFileCancel").length, inside(laptopSplit, "taildropPopupCancel").length],
             ["a.txt", "40 %", 0, 0, 0], "the device rows show only their one-line state: no stall line, no button");
        same(findAll(laptopSplit, "taildropPopupProgress")[0].kind, "warning", "… a stalled file's device: its bar in warning");
        same([inside(panelItem("send:p-phone"), "taildropPanelCancel")[0].subject, inside(panelItem("send:p-laptop"), "taildropPanelCancel")[0].subject], ["send-4", "send-3"],
             "a header's \"×\" asks about the sends it stops (their ids): one started meanwhile drops the question");
        calls.length = 0;
        inside(panelItem("send:p-phone"), "taildropPanelCancel")[0].clicked();
        inside(panelItem("send-3/0"), "taildropFileCancel")[0].clicked();
        inside(panelItem("send-5/0"), "taildropNow")[0].clicked();
        same(calls, [["cancel", "send-4"], ["skip", "send-3", 0], ["now", "send-5", 0]],
             "a header's \"×\" stops its device's sends; a row's \"×\" its file; \"Send now\" its file");

        // The files panel's rows keep their identity (keys) while the transfers are read anew
        const before = [panelItem("send:p-laptop"), panelItem("send-3/0"), panelItem("send-4/0")];
        const moved = three.map(transfer => Object.assign({}, transfer, { files: transfer.files.map(item => Object.assign({}, item, { bytes: item.bytes + 50 })) }));
        fake.taildrop = taildropOf(calls, [mine("send-6", "laptop", [file("d.txt", "queued")])].concat(moved), popupExtra());
        assert(panelItem("send:p-laptop") === before[0] && panelItem("send-3/0") === before[1] && panelItem("send-4/0") === before[2],
               "the transfers read anew, one more added: the same rows (delegates)");
        same(findAll(panelItem("send-4/0"), "taildropFileState")[0].text, "15 %", "… showing their file's news");
        same(findAll(panel, "taildropPanelItem").filter(item => shown(item)).map(item => item.modelData).slice(0, 3), ["send:p-laptop", "send-6/0", "send-3/0"],
             "… the new send under its device's header");

        // A transfer cleared: back to one panel
        fake.taildrop = taildropOf(calls, [mine("send-5", "desk", [file("c.txt", "sent")], { popupCleared: true }), mine("send-4", "phone", [file("b.txt", "sent")]),
                                           mine("send-3", "laptop", [file("a.txt", "running")])], popupExtra());
        same([view.split, panelShown(), view.implicitWidth], [false, false, mainWidth], "a transfer cleared from the popup: 2 files left, back to one panel");
        same(inside(sendRow("p-phone"), "taildropPopupState")[0]?.text, "Sent", "… the rows under the devices again");

        // 3 files sent from the page: two panels, laptop's header and rows, Cancel there
        fake.taildrop = taildropOf(calls, [send("send-10", "laptop", [file("p.txt", "running", { bytes: 100 }), file("q.txt", "queued"), file("r.txt", "queued")])],
                                   popupExtra());
        same([view.split, panelShown(), titles()], [true, true, ["laptop"]], "3 files sent from the page: two panels, laptop's header");
        same(findAll(panel, "taildropPanelItem").filter(item => shown(item)).map(item => item.modelData), ["send:p-laptop", "send-10/0", "send-10/1", "send-10/2"],
             "… its rows");
        calls.length = 0;
        inside(panelItem("send:p-laptop"), "taildropPanelCancel")[0].clicked();
        same(calls, [["cancel", "send-10"]], "… its \"×\" there stops it");
        same(inside(sendRow("p-laptop"), "taildropPopupState")[0]?.text, "3 %", "… and laptop's line shows it");
        // A send to a device the popup no longer lists: in the files panel, under its name
        fake.taildrop = taildropOf(calls, [mine("send-11", "tablet", [file("s.txt", "sent")])], popupExtra());
        same([view.split, titles(), inside(panelItem("send:p-tablet"), "taildropPanelClear").length], [true, ["tablet"], 1],
             "a send to a device gone from the list: two panels, its header with Clear");

        // The widest popup still fits a small screen: at 1366 px it takes at most half
        fake.taildrop = taildropOf(calls, three, popupExtra());
        assert(view.implicitWidth <= 1366 / 2, "two panels: " + view.implicitWidth + " px, at most half of a 1366-px screen");

        // Names from other people's devices: plain text in both panels
        fake.devices = [device("p-" + crafted, crafted)];
        fake.taildrop = taildropOf(calls, [mine("send-7", crafted, [file(crafted, "running", { bytes: 10 })]), mine("send-8", "phone", [file("x.txt", "queued")]),
                                           mine("send-9", "desk", [file("y.txt", "queued")])], popupExtra());
        const texts = [];
        const walk = node => {
            if (!node)
                return;
            if (node instanceof Text && shown(node) && String(node.text).indexOf("<img") >= 0)
                texts.push(node);
            for (const child of node.children ?? [])
                walk(child);
        };
        walk(panel);
        assert(texts.length >= 2, "the crafted device and file names in the files panel: header and row (" + texts.length + ")");
        walk(sendRow("p-" + crafted));
        assert(texts.length >= 3, "… and the file's name on its device's line (" + texts.length + ")");
        for (const text of texts)
            assert(text.textFormat === Text.PlainText && text.text.indexOf(crafted) >= 0, "… as plain text, kept literally: " + String(text.text).slice(0, 60));

        view.destroy();
        fake.destroy();
    }
}
