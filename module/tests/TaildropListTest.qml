import QtQuick
import Quickshell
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
// two, the files panel's headers and rows, the rows under the devices; the one-panel line
// under a device (onePanel()): a single file's name alone, a stalled file's two warning lines
// with only its "×", a waiting file's "Send now" (greyed beside a file of its name), the
// asking "×" about its ids, Clear once ended. Then the one file list
// (capsules()): a capsule per file in every state, the warning tone, a rule between groups,
// the "×" that asks (per file and per group), "Send now", capsules kept by key; and, in a
// window (geometry()), a long name whole at the popup's width beside a long state and buttons,
// the same gap above and below a group's rule, a capsule's own width in a content-sized holder.
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop's transfers on the page and in the popup"
    asynchronous: true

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
    property Component _list: Component {
        TaildropFileList {
            width: 300
            ready: true
        }
    }

    // A window for what needs layout: the popup laid out at its own width
    property var _window: FloatingWindow {
        visible: false
        implicitWidth: 800
        implicitHeight: 600
        color: Api.theme.popupBackground

        Item {
            id: _stage
            anchors.fill: parent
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
        onePanel();
        capsules();
    }

    function runAsync() {
        run();
        geometry();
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
        same([inside(laptop, "taildropPopupStallName")[0]?.text, inside(laptop, "taildropPopupStall")[0]?.text], ["a.txt", "No progress for 3 min"], "… the stalled file's lines");
        same(inside(laptop, "taildropPopupFileCancel").map(button => button.label), ["×"], "… with its \"×\"");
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
        same([inside(saved, "taildropPopupStallName")[0]?.text, inside(saved, "taildropPopupStall")[0]?.text], ["g.bin", "No progress for 2 min"], "… a stalled file's lines");
        same(inside(saved, "taildropPopupFileCancel").map(button => button.label), ["×"], "… its \"×\"");
        same([inside(saved, "taildropPopupWaiting")[0]?.text, inside(saved, "taildropPopupNow").map(button => button.label)], ["h.bin · Queued", ["Fetch now"]],
             "… the waiting file's line, its \"Fetch now\"");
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
        const titles = () => inside(panel, "taildropListTitle").map(text => text.text);
        same(titles(), ["desk", "phone", "laptop"], "… a header per device");
        const panelItem = key => findAll(panel, "taildropListItem").find(item => item.modelData === key && shown(item)) ?? null;
        same(findAll(panel, "taildropListItem").filter(item => shown(item)).map(item => item.modelData),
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
        same([inside(panelItem("send:p-phone"), "taildropListCancel")[0].subject, inside(panelItem("send:p-laptop"), "taildropListCancel")[0].subject], ["send-4", "send-3"],
             "a header's \"×\" asks about the sends it stops (their ids): one started meanwhile drops the question");
        calls.length = 0;
        inside(panelItem("send:p-phone"), "taildropListCancel")[0].clicked();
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
        same(findAll(panel, "taildropListItem").filter(item => shown(item)).map(item => item.modelData).slice(0, 3), ["send:p-laptop", "send-6/0", "send-3/0"],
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
        same(findAll(panel, "taildropListItem").filter(item => shown(item)).map(item => item.modelData), ["send:p-laptop", "send-10/0", "send-10/1", "send-10/2"],
             "… its rows");
        calls.length = 0;
        inside(panelItem("send:p-laptop"), "taildropListCancel")[0].clicked();
        same(calls, [["cancel", "send-10"]], "… its \"×\" there stops it");
        same(inside(sendRow("p-laptop"), "taildropPopupState")[0]?.text, "3 %", "… and laptop's line shows it");
        // A send to a device the popup no longer lists: in the files panel, under its name
        fake.taildrop = taildropOf(calls, [mine("send-11", "tablet", [file("s.txt", "sent")])], popupExtra());
        same([view.split, titles(), inside(panelItem("send:p-tablet"), "taildropListClear").length], [true, ["tablet"], 1],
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

    // The one-panel popup's line under a device: one file — its name alone, its text and "×"
    // under it; stalled, that text in warning (no second line); two files — the stalled one's
    // name alone, "No progress for N min" in warning with only its "×", the waiting one's
    // "b.txt · Queued" with "Send now" (greyed with why while a file of its name goes there);
    // the line's "×" asks about the ids it cancels; ended: Clear.
    function onePanel() {
        const calls = [];
        const fake = popupClient();
        fake.devices = [{ id: "p-laptop", name: "laptop", online: true, ipv4: "100.64.0.9", canReceiveFiles: true }];
        const extra = { popupChoices: {}, popupNotes: {}, popupKept: [], statusText: "", waitingCount: 0, chooseForPopup: () => true, sendChoice: () => true,
                        dropChoice: () => {}, dropPopupNote: () => {}, save: () => true };
        const mine = (id, files, changes) => send(id, "laptop", files, Object.assign({ origin: "popup" }, changes ?? {}));
        const stalled = name => file(name, "running", { bytes: 400, progressAt: suite.now - 3 * suite.minute });
        const view = _popup.createObject(null, { client: fake, _ready: true });
        const row = () => findAll(view, "tailscalePopupSendRow").find(item => item.deviceId === "p-laptop") ?? null;
        const inside = name => findAll(row(), name).filter(found => shown(found));
        const text = name => inside(name)[0]?.text;

        // One file: its name alone, the share and "×" under it
        fake.taildrop = taildropOf(calls, [mine("send-1", [file("a.txt", "running", { bytes: 400 })])], extra);
        same([view.split, inside("taildropPopupSent").length, text("taildropPopupSent"), text("taildropPopupState"), inside("taildropPopupCancel").map(button => button.label)],
             [false, 1, "a.txt", "40 %", ["×"]], "one file: its name, its share and \"×\"");
        const sent = inside("taildropPopupSent")[0];
        assert(sent.parent !== inside("taildropPopupState")[0].parent && sent.parent !== inside("taildropPopupCancel")[0].parent,
               "… its name alone on its line, nothing beside it");
        same([inside("taildropPopupStallName").length, inside("taildropPopupWaiting").length, inside("taildropPopupNow").length], [0, 0, 0],
             "… nothing waiting: no file line, no \"Send now\"");

        // That file stalled: the line's own text says so, in warning, the bar in warning
        fake.taildrop = taildropOf(calls, [mine("send-1", [stalled("a.txt")])], extra);
        same([text("taildropPopupSent"), text("taildropPopupState"), inside("taildropPopupState")[0].color === Api.theme.warning,
              findAll(row(), "taildropPopupProgress")[0].kind, inside("taildropPopupStall").length, inside("taildropPopupFileCancel").length + inside("taildropPopupNow").length],
             ["a.txt", "No progress for 3 min", true, "warning", 0, 0], "one stalled file: \"No progress for 3 min\" under its name in warning, a warning bar, no second line");
        same(inside("taildropPopupCancel").map(button => button.label), ["×"], "… only its \"×\"");

        // A stalled file and one waiting behind it
        fake.taildrop = taildropOf(calls, [mine("send-2", [file("b.txt", "queued")]), mine("send-1", [stalled("a.txt")])], extra);
        same([text("taildropPopupSent"), text("taildropPopupStallName"), text("taildropPopupStall"),
              inside("taildropPopupStallName")[0].color === Api.theme.warning, inside("taildropPopupStall")[0].color === Api.theme.warning],
             ["2 files", "a.txt", "No progress for 3 min", true, true], "a stall and a queued file: the stalled file's name alone, then its line, both in warning");
        assert(inside("taildropPopupStallName")[0].parent !== inside("taildropPopupStall")[0].parent, "… its name on a line of its own");
        same(findAll(row(), "taildropPopupProgress")[0].kind, "warning", "… the bar in warning");
        const stallButtons = findAll(inside("taildropPopupStall")[0].parent, "taildropPopupFileCancel").concat(findAll(inside("taildropPopupStall")[0].parent, "taildropPopupNow"))
            .filter(button => shown(button));
        same(stallButtons.map(button => [button.label, button.confirm]), [["×", true]], "… the stalled file: only its \"×\", asking first");
        const now = inside("taildropPopupNow");
        same([text("taildropPopupWaiting"), now.map(button => [button.label, button.available])], ["b.txt · Queued", [["Send now", true]]],
             "… the waiting file: \"b.txt · Queued\" and its \"Send now\"");
        calls.length = 0;
        click(now[0]);
        same(calls, [["now", "send-2", 0]], "… which starts it at once");

        // A waiting file of the same name as the one going: greyed, with why
        fake.taildrop = taildropOf(calls, [mine("send-2", [file("a.txt", "queued")]), mine("send-1", [stalled("a.txt")])], extra);
        const greyed = inside("taildropPopupNow")[0];
        same([text("taildropPopupWaiting"), greyed.available, greyed.tooltip], ["a.txt · Queued", false, "A file of this name is going there"],
             "a waiting file named as the one going there: \"Send now\" greyed, with why");

        // The line's "×" asks about the sends it cancels
        fake.taildrop = taildropOf(calls, [mine("send-2", [file("b.txt", "queued")]), mine("send-1", [stalled("a.txt")])], extra);
        const cancel = inside("taildropPopupCancel")[0];
        same([cancel.label, cancel.confirm, cancel.subject], ["×", true, "send-2 send-1"], "the line's \"×\" asks, about the ids it cancels");
        calls.length = 0;
        click(cancel);
        same([cancel.asking, calls], [true, []], "… the first click asks, nothing stopped");
        fake.taildrop = taildropOf(calls, [mine("send-3", [file("c.txt", "queued")]), mine("send-2", [file("b.txt", "running", { bytes: 100 })]),
                                           mine("send-1", [file("a.txt", "sent")], { popupCleared: true })], extra);
        same([view.split, cancel.subject, cancel.asking], [false, "send-3 send-2", false], "… the sends it would cancel changed meanwhile: the question dropped");
        click(cancel);
        click(cancel);
        same(calls, [["cancel", "send-3"], ["cancel", "send-2"]], "… asked again and confirmed: every send to the device stopped");

        // Ended: how it went, Clear
        fake.taildrop = taildropOf(calls, [mine("send-1", [file("a.txt", "sent")])], extra);
        same([text("taildropPopupState"), inside("taildropPopupClear").map(button => [button.label, button.confirm]), inside("taildropPopupCancel").length],
             ["Sent", [["Clear", false]], 0], "ended: \"Sent\", Clear without asking");
        calls.length = 0;
        click(inside("taildropPopupClear")[0]);
        same(calls, [["clear", "send-1", "popup"]], "… which clears it from the popup");
        view.destroy();
        fake.destroy();
    }

    // ---- the one file list ----

    // Every MouseArea under a button, in order: its face first, the question's "×" after
    function areasOf(button) {
        const found = [];
        const walk = node => {
            if (!node)
                return;
            if (node instanceof MouseArea)
                found.push(node);
            for (const child of node.children ?? [])
                walk(child);
        };
        walk(button);
        return found;
    }
    // A click on a button's face; on its question's "×" (it takes the question back)
    function click(button) {
        areasOf(button)[0].clicked(null);
    }
    function takeBack(button) {
        const areas = areasOf(button).filter(area => shown(area));
        assert(areas.length >= 2, "a question's \"×\" beside " + button.objectName);
        areas[areas.length - 1].clicked(null);
    }

    // The list's delegate for `key`, its capsule, and a capsule's parts
    function listItem(list, key) {
        return findAll(list, "taildropListItem").find(item => item.modelData === key && shown(item)) ?? null;
    }
    function cardOf(list, key) {
        return findAll(listItem(list, key), "taildropFileCard").find(card => shown(card)) ?? null;
    }
    function partsOf(card) {
        const bar = findAll(card, "taildropFileBar")[0];
        const state = findAll(card, "taildropFileState")[0];
        const buttons = findAll(card, "taildropNow").concat(findAll(card, "taildropFileCancel")).filter(button => shown(button));
        return { name: findAll(card, "taildropFileName")[0], state: state, bar: shown(bar) ? bar : null, buttons: buttons,
                 button: label => buttons.find(button => button.label === label) ?? null };
    }

    // The one file list (TaildropFileList, as the popup's files panel and the side panel use
    // it): a capsule per file, every state; the warning tone; headers with their "×" or
    // Clear, a rule above all but the first; the "×" that asks, per file and per group;
    // "Send now"; capsules keep their identity by key
    function capsules() {
        const calls = [];
        const fake = fakeClient();
        const toLaptop = send("send-2", "laptop", [
            file("a.txt", "sent"),
            file("b.txt", "running", { bytes: 400 }),
            file("c.txt", "running", { bytes: 200, progressAt: suite.now - 4 * suite.minute }),
            file("d.txt", "queued"),
            file("e.txt", "failed", { reason: "Not readable" }),
            file("f.txt", "skipped")
        ], { origin: "popup" });
        const toPhone = send("send-1", "phone", [file("g.txt", "queued"), file("h.txt", "running", { bytes: 100 })], { origin: "popup" });
        const saving = save("save-1", [file("i.bin", "running", { bytes: 500 }), file("j.bin", "queued")], { origin: "popup" });
        fake.taildrop = taildropOf(calls, [toLaptop, toPhone, saving]);
        // The client after the list is made: given to createObject, its lists would arrive as
        // the engine's own lists, not arrays
        const list = _list.createObject(null);
        list.taildrop = fake.taildrop;

        // --- a capsule per file, its parts inside it ---
        same(findAll(list, "taildropListItem").filter(item => shown(item)).map(item => item.modelData),
             ["send:p-laptop", "send-2/0", "send-2/1", "send-2/2", "send-2/3", "send-2/4", "send-2/5", "send:p-phone", "send-1/0", "send-1/1", "save", "save-1/0", "save-1/1"],
             "one list: a header per device and for the saves, each file under it");
        const card = cardOf(list, "send-2/2");
        same([card !== null, card?.radius, String(card?.color)], [true, Api.theme.row.radius, String(Api.theme.surface)],
             "a file's capsule: rounded as the theme's rows, on the surface colour");
        assert(["send:p-laptop", "send:p-phone", "save"].every(key => cardOf(list, key) === null), "… headers have none");
        const look = key => {
            const parts = partsOf(cardOf(list, key));
            return [parts.name.text, parts.state.text, parts.bar ? [parts.bar.kind, Math.round(parts.bar.value * 100) / 100] : null, parts.buttons.map(button => button.label)];
        };
        same(look("send-2/0"), ["a.txt", "Sent", ["success", 1], []], "sent: its capsule, full green bar, no button");
        same(look("send-2/1"), ["b.txt", "40 %", ["normal", 0.4], ["×"]], "running: its share, its bar, its \"×\"");
        same(look("send-2/2"), ["c.txt", "No progress for 4 min", ["warning", 0.2], ["×"]], "stalled: the stall line, the bar in warning, its \"×\" only");
        same(look("send-2/3"), ["d.txt", "Queued", null, ["Send now", "×"]], "queued: no bar, \"Send now\" and its \"×\"");
        same(look("send-2/4"), ["e.txt", "Not readable", ["warning", 1], []], "failed: why, the bar full in warning");
        same(look("send-2/5"), ["f.txt", "Cancelled", null, []], "cancelled by its \"×\": no bar, no button");
        same(look("save-1/1"), ["j.bin", "Queued", null, ["Fetch now", "×"]], "a queued save: \"Fetch now\"");
        const tone = key => String(partsOf(cardOf(list, key)).state.color);
        same([tone("send-2/2"), tone("send-2/4"), tone("send-2/0"), tone("send-2/3"), tone("send-2/1")],
             [String(Api.theme.warning), String(Api.theme.warning), String(Api.theme.success), String(Api.theme.textMuted), String(Api.theme.textSecondary)],
             "the text's tone: a stall and a failure in warning, sent in success, queued muted, running plain");
        const stalledParts = partsOf(cardOf(list, "send-2/2"));
        assert(stalledParts.name.parent !== stalledParts.state.parent && stalledParts.state.parent === stalledParts.buttons[0].parent,
               "the name on a line of its own; the state and the buttons on the next");

        // --- headers: their "×", a rule between groups ---
        const header = key => listItem(list, key);
        const rule = key => shown(findAll(header(key), "taildropListRule")[0]);
        same([rule("send:p-laptop"), rule("send:p-phone"), rule("save")], [false, true, true], "a rule between groups, none above the first");
        same(findAll(list, "taildropListTitle").filter(title => shown(title)).map(title => title.text), ["laptop", "phone", "Received files"], "the headers' titles");
        assert(["send-2/0", "send-2/3", "send-1/0"].every(key => !shown(findAll(listItem(list, key), "taildropListRule")[0])), "… files have none");
        const laptopCancel = findAll(header("send:p-laptop"), "taildropListCancel")[0];
        same([laptopCancel.label, laptopCancel.confirm, laptopCancel.confirmLabel, laptopCancel.tooltip, laptopCancel.subject],
             ["×", true, "Cancel?", "Cancel all files", "send-2"], "a header's \"×\" asks \"Cancel?\", about the ids it cancels");

        // --- a file's "×": asks first, the question's "×" takes it back, the second click stops that file only ---
        calls.length = 0;
        const fileCancel = partsOf(cardOf(list, "send-2/1")).button("×");
        click(fileCancel);
        same([fileCancel.asking, calls], [true, []], "a file's \"×\": the first click asks, nothing stopped");
        takeBack(fileCancel);
        same([fileCancel.asking, calls], [false, []], "… the question's \"×\" takes it back, nothing stopped");
        click(fileCancel);
        click(fileCancel);
        same(calls, [["skip", "send-2", 1]], "… asked again and answered: only that file stopped");
        // The question dropped when its file ends
        calls.length = 0;
        const queuedCancel = partsOf(cardOf(list, "send-1/0")).button("×");
        click(queuedCancel);
        assert(queuedCancel.asking, "a queued file's \"×\" asked");
        const phoneEnded = send("send-1", "phone", [file("g.txt", "sent"), file("h.txt", "running", { bytes: 100 })], { origin: "popup" });
        fake.taildrop = taildropOf(calls, [toLaptop, phoneEnded, saving]);
        list.taildrop = fake.taildrop;
        same([partsOf(cardOf(list, "send-1/0")).buttons.length, calls], [0, []], "… its file ended: the question gone with its button, nothing stopped");

        // --- a group's "×": asks, then stops every running transfer under it ---
        const saveCancel = findAll(header("save"), "taildropListCancel")[0];
        click(saveCancel);
        same([saveCancel.asking, calls], [true, []], "the saves' \"×\": the first click asks, nothing stopped");
        takeBack(saveCancel);
        same([saveCancel.asking, calls], [false, []], "… taken back");
        const twoToLaptop = [send("send-3", "laptop", [file("k.txt", "queued")], { origin: "popup" }), toLaptop, phoneEnded, saving];
        fake.taildrop = taildropOf(calls, twoToLaptop);
        list.taildrop = fake.taildrop;
        same(laptopCancel.subject, "send-3 send-2", "a second send to laptop: its header's \"×\" now asks about both");
        click(laptopCancel);
        click(laptopCancel);
        same(calls, [["cancel", "send-3"], ["cancel", "send-2"]], "… answered: it stops every send to laptop");

        // --- "Send now" on a queued capsule starts it ---
        calls.length = 0;
        partsOf(cardOf(list, "send-2/3")).button("Send now").clicked();
        partsOf(cardOf(list, "save-1/1")).button("Fetch now").clicked();
        same(calls, [["now", "send-2", 3], ["now", "save-1", 1]], "\"Send now\" and \"Fetch now\" start their own file");

        // --- capsules keep their identity by key ---
        const before = { header: header("send:p-laptop"), stalled: cardOf(list, "send-2/2"), save: cardOf(list, "save-1/0") };
        const moved = send("send-2", "laptop", toLaptop.files.map((item, index) => index === 2 ? Object.assign({}, item, { bytes: 900, progressAt: suite.now }) : Object.assign({}, item)),
                           { origin: "popup" });
        fake.taildrop = taildropOf(calls, [send("send-4", "desk", [file("l.txt", "queued")], { origin: "popup" }), moved, Object.assign({}, saving)]);
        list.taildrop = fake.taildrop;
        assert(header("send:p-laptop") === before.header && cardOf(list, "send-2/2") === before.stalled && cardOf(list, "save-1/0") === before.save,
               "the transfers read anew, a device added, one gone: the same capsules");
        same(look("send-2/2"), ["c.txt", "90 %", ["normal", 0.9], ["×"]], "… showing their file's news: moving again, out of warning");
        same([rule("send:p-desk"), rule("send:p-laptop"), listItem(list, "send:p-phone")], [false, true, null],
             "… the new first group without a rule, the next with one; the phone's group gone");

        list.destroy();
        fake.destroy();
    }

    // ---- in a window: the popup laid out ----

    property var _steps: []
    property Timer _clock: Timer {
        interval: 20
        repeat: true
        property real until: 0
        onTriggered: {
            const step = suite._steps[0];
            if (!step) {
                stop();
                return;
            }
            const ready = step.condition();
            if (!ready && Date.now() < until)
                return;
            suite._steps.shift();
            until = Date.now() + 5000;
            if (!ready)
                suite.fail("could not be checked within 5 s: " + step.what);
            else
                step.then();
            if (suite._steps.length === 0) {
                stop();
                suite.finish();
            }
        }
    }
    function then(what, condition, action) {
        _steps.push({ what: what, condition: condition, then: action });
        if (!_clock.running) {
            _clock.until = Date.now() + 5000;
            _clock.start();
        }
    }

    // At the popup's own width, two panels: a 40-character name stays whole in its capsule
    // beside a stall line with its "×", and beside "Send now" with its "×" — they stand under it
    function geometry() {
        const fake = popupClient();
        fake.devices = [{ id: "p-laptop", name: "laptop", online: true, ipv4: "100.64.0.9", canReceiveFiles: true }];
        const longStalled = "holiday-video-from-the-beach-2026-01.mp4";
        const longQueued = "holiday-video-from-the-beach-2026-02.mp4";
        assert(longStalled.length === 40 && longQueued.length === 40, "two 40-character names");
        fake.taildrop = taildropOf([], [send("send-1", "laptop", [
            file(longStalled, "running", { bytes: 400, progressAt: suite.now - 13 * suite.minute }),
            file(longQueued, "queued"),
            file("c.txt", "queued")
        ], { origin: "popup" })], { popupChoices: {}, popupNotes: {}, popupKept: [], statusText: "", waitingCount: 0, save: () => true });
        _window.visible = true;
        const view = _popup.createObject(_stage, { client: fake, _ready: true });
        const panel = () => findAll(view, "taildropFilesPanel")[0];
        const cardNamed = name => findAll(panel(), "taildropFileCard").find(card => shown(card) && findAll(card, "taildropFileName")[0].text === name) ?? null;
        const laidOut = () => view.split && [longStalled, longQueued].every(name => {
            const card = cardNamed(name);
            return card !== null && card.width > 0 && findAll(card, "taildropFileName")[0].width > 0 && partsOf(card).buttons.every(button => button.width > 0);
        });
        then("the popup laid out in two panels", laidOut, () => {
            assertEqual(view.width, view.implicitWidth, "the popup at its own width (" + view.width + " px)");
            for (const [name, expected] of [[longStalled, ["No progress for 13 min", ["×"]]], [longQueued, ["Queued", ["Send now", "×"]]]]) {
                const card = cardNamed(name);
                const parts = partsOf(card);
                same([parts.state.text, parts.buttons.map(button => button.label)], expected, name.slice(-6) + ": " + expected[0] + ", its buttons");
                assert(!parts.name.truncated && parts.name.width + 0.5 >= parts.name.implicitWidth,
                       "… the 40-character name whole (" + Math.round(parts.name.implicitWidth) + " of " + Math.round(parts.name.width) + " px)");
                const nameBottom = parts.name.mapToItem(card, 0, parts.name.height).y;
                assert(parts.buttons.every(button => button.mapToItem(card, 0, 0).y >= nameBottom) && parts.state.mapToItem(card, 0, 0).y >= nameBottom,
                       "… its state and buttons under it, nothing beside it");
                const right = card.mapToItem(panel(), card.width, 0).x;
                assert(right <= panel().width + 0.5, "… the capsule inside the panel (" + Math.round(right) + " of " + panel().width + " px)");
            }
            view.destroy();
            fake.destroy();
            _window.visible = false;
        });
        groupRule();
    }

    // In a window: the gap above a rule between groups is the gap below it; a capsule in a
    // holder sized by its content gets its own width, not 0
    function groupRule() {
        const holder = Qt.createQmlObject("import QtQuick\nRow {}", _stage, "holder");
        const list = _list.createObject(_stage);
        list.taildrop = taildropOf([], [send("send-2", "phone", [file("b.txt", "queued")]), send("send-1", "laptop", [file("a.txt", "sent")])]);
        const card = Qt.createComponent("../TaildropFileCard.qml").createObject(holder, { row: { name: "a.txt", text: "Sent", tone: "success", bar: null }, offers: [] });
        const rule = () => findAll(list, "taildropListRule").find(item => shown(item)) ?? null;
        then("the list laid out with a rule", () => {
            _window.visible = true;
            return rule() !== null && rule().width > 0 && list.height > 0;
        }, () => {
            const ruleItem = rule();
            const top = ruleItem.mapToItem(list, 0, 0).y;
            const above = cardOf(list, "send-2/0");
            const aboveBottom = above.mapToItem(list, 0, above.height).y;
            const title = findAll(listItem(list, ruleItem.parent.modelData), "taildropListTitle")[0].parent;
            const below = title.mapToItem(list, 0, 0).y - (top + ruleItem.height);
            assert(Math.abs((top - aboveBottom) - below) <= 0.5, "the gap above the rule (" + (top - aboveBottom) + " px) as below it (" + below + " px)");
            assert(card.implicitWidth > 0 && card.width > 0 && holder.width > 0, "a capsule in a holder sized by its content: its own width (" + card.width + " px)");
            list.destroy();
            holder.destroy();
            _window.visible = false;
        });
    }
}
