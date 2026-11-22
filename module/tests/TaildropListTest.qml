import QtQuick
import Quickshell
import qs.api
import qs.tests
import ".."

// The page's side panel (TaildropPanel) on a stand-in client: the page's transfers in the one
// file list (a header per device and for the saves with its "Cancel all" or Clear, files in
// sending order, a capsule per file in every state, each button calling the client with its transfer and file), files still
// coming in as capsules without buttons, capsules keeping their identity (the model is keys),
// names from other people's devices as plain text, the device pills as toggles, Send's label
// and the devices it sends to from one rule; the transfers' notification setting. The page in
// the settings window's frame (ModuleTestKit.pageFrame, pageFrame()): its summary row of
// StatusPills built from the rules (each part's tooltip, a click expanding and a second
// collapsing, a pill kept by key, "Files…" on the first line, the variants), no file of its own, "Files…" opening the panel with the list, Close and a click beside
// it closing it with the page left working, files dropped on the row joining the send list,
// every setting's control at the right end of its row. Then the bar popup on transfers
// (popup()): one panel or two, the files panel's headers and rows, the rows under the devices;
// the one-panel line under a device (onePanel()): a single file's name alone, a stalled file's
// two warning lines with only its "×", a waiting file's "Send now" (greyed beside a file of
// its name), the asking "Cancel all" about its ids, Clear once ended; several files picked
// (popupChosen()): "N files" opening and closing the files panel, each file there with its "×". Then the one file list
// (capsules()): a capsule per file in every state, its status icon and colour, the wave only on
// bars that move, the warning tone, a rule between groups,
// the "×" (per file) and "Cancel all" (per group) that ask, "Send now", capsules kept by key; and, in a
// window (geometry()), a long name whole at the popup's width beside a long state and buttons,
// the same gap above and below a group's rule, a capsule's own width in a content-sized holder.
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop's transfers on the page and in the popup"
    asynchronous: true

    readonly property string crafted: "<b>x</b><img src=\"http://example.invalid/\">"
    readonly property real now: 1800000000000
    readonly property real minute: 60000
    readonly property var statuses: TaildropTransferRules.statuses

    property Component _section: Component {
        TaildropSection {
            width: 600
        }
    }
    property Component _panel: Component {
        TaildropPanel {
            width: 500
        }
    }
    // The page's section as a page: laid out by the frame
    property Component _page: Component {
        TaildropSection {}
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

    // `first` stands before `second` in the same row
    function standsBefore(first, second) {
        const children = Array.from(first?.parent?.children ?? []);
        return first.parent === second?.parent && children.indexOf(first) < children.indexOf(second);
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

    // The panel's list item for `key` → { title, buttons [label…], button(label) } for a header,
    // { name, text, bar, buttons, button(label) } for a file; null none
    function headerOf(panel, key) {
        const item = listItem(panel, key);
        if (item === null)
            return null;
        const buttons = findAll(item, "taildropListCancel").concat(findAll(item, "taildropListClear")).filter(button => shown(button));
        return { title: findAll(item, "taildropListTitle")[0].text, buttons: buttons.map(button => button.label),
                 button: label => buttons.find(button => button.label === label) ?? null };
    }
    function rowOf(panel, key) {
        const card = cardOf(panel, key);
        if (card === null)
            return null;
        const parts = partsOf(card);
        return { name: parts.name.text, text: parts.state.text, bar: parts.bar ? [parts.bar.kind, Math.round(parts.bar.value * 100) / 100] : null,
                 buttons: parts.buttons.map(button => button.label), button: parts.button };
    }
    // The panel, its file list built (in the page its Repeater comes a tick later)
    function makePanel(fake) {
        const panel = _panel.createObject(null, { client: fake });
        findAll(panel, "taildropFileList")[0].ready = true;
        return panel;
    }
    function keysIn(panel) {
        return findAll(panel, "taildropListItem").filter(item => shown(item)).map(item => item.modelData);
    }

    // The page's side panel (TaildropPanel) on a stand-in client: the page's transfers in the
    // one file list — a header per device and for the saves with its "Cancel all" or Clear, a
    // capsule per file in every state, in sending order, each button calling the client with its transfer and file;
    // files still coming in as capsules without buttons; capsules keep their identity; names
    // from other people's devices as plain text; the device pills as toggles, Send's label and
    // the devices it sends to from one rule, Send turning into the asking "×"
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
        ].map(item => Object.assign(item, { folder: "/home/user/Downloads" })));
        const done = send("send-1", "phone", [file("j.txt", "sent"), file("k.txt", "cancelled")], { message: "Stopped: disconnected" });
        fake.taildrop = taildropOf(calls, [sending, saving, done], { incoming: [{ name: "l.iso", size: 2000, received: 500 }] });
        const panel = makePanel(fake);

        // --- the headers: the "×" while running, Clear once ended ---
        same(keysIn(panel), ["save", "save-1/0", "save-1/1", "save-1/2", "save-1/3", "send:p-laptop", "send-2/0", "send-2/1", "send-2/2", "send-2/3", "send-2/4",
                             "send:p-phone", "send-1/0", "send-1/1"], "one list: the saves first, then a header per device, each with its files");
        const headers = ["send:p-laptop", "send:p-phone", "save"].map(key => headerOf(panel, key));
        same(headers.map(header => [header.title, header.buttons]), [["To laptop · 5 files", ["Cancel all"]], ["To phone · 2 files", ["Clear"]], ["Saving to Downloads · 4 files", ["Cancel all"]]],
             "the page's titles, \"Cancel all\" or Clear");
        same([headers[0].button("Cancel all").confirm, headers[0].button("Cancel all").confirmLabel, headers[0].button("Cancel all").tooltip, headers[1].button("Clear").confirm],
             [true, "Cancel all?", "Cancel all files", false], "… \"Cancel all\" asks \"Cancel all?\" first; Clear does not");

        // --- the capsules: texts, bars, buttons ---
        const rows = key => {
            const row = rowOf(panel, key);
            return row === null ? null : [row.name, row.text, row.bar, row.buttons];
        };
        same(rows("send-2/0"), ["a.txt", "Sent", ["success", 1], []], "sent: full, green, no button");
        same(rows("send-2/1"), ["b.txt", "No progress for 3 min", ["warning", 0.4], ["×"]], "stalled send: the stall line, the bar in warning, its \"×\" only");
        same(rows("send-2/2"), ["c.txt", "Queued", null, ["Send now", "×"]], "queued: no bar, \"Send now\" and the \"×\"");
        const outlined = button => findAll(button, "confirmButtonOutline").some(item => shown(item));
        same([outlined(rowOf(panel, "send-2/2").button("Send now")), outlined(rowOf(panel, "send-2/2").button("×"))], [true, false],
             "… \"Send now\" with its face drawn on the card (the \"×\" has its own border)");
        same(rows("send-2/3"), ["d.txt", "Not readable", ["danger", 1], []], "failed: why, the bar in danger");
        same(rows("send-2/4"), ["e.txt", "Cancelled", null, []], "its own \"×\" taken: \"Cancelled\", no bar, no button");
        same(rows("save-1/0"), ["f.bin", "Saved as f (1).bin", ["success", 1], []], "saved under another name");
        same(rows("save-1/1"), ["g.bin", "Left waiting · name taken", null, []], "left waiting");
        same(rows("save-1/2"), ["h.bin", "No progress for 2 min", ["warning", 0], ["×"]], "stalled save: its \"×\" only");
        same(rows("save-1/3"), ["i.bin", "Queued", null, ["Fetch now", "×"]], "a queued save: \"Fetch now\"");
        same(rows("send-1/1"), ["k.txt", "Cancelled", null, []], "cancelled");

        // Files still coming in: capsules without buttons, above the list
        const incoming = findAll(panel, "taildropIncoming").filter(item => shown(item));
        same(incoming.map(item => [findAll(item, "taildropFileName")[0].text, findAll(item, "taildropFileState")[0].text,
                                   findAll(item, "taildropFileCancel").concat(findAll(item, "taildropNow")).filter(button => shown(button)).length]),
             [["l.iso", "Receiving · 25 %", 0]], "a file coming in: its share, no button");
        const incomingTitle = findAll(panel, "taildropIncomingTitle")[0];
        same([shown(incomingTitle), incomingTitle.text, incomingTitle.textFormat], [true, "Receiving", Text.PlainText], "… under a \"Receiving\" header");
        same(incoming.map(item => [findAll(item, "taildropStatusIcon")[0].text, String(findAll(item, "taildropStatusIcon")[0].color), findAll(item, "taildropFileBar")[0].wave]),
             [[statuses.receiving.icon, String(Api.theme.accent), true]], "… the receiving icon in the accent, its bar waving");
        same(findAll(panel, "taildropPanelRule").filter(item => shown(item)).length, 2, "a rule under the send part and under the receive part");

        // --- every button calls the client with its transfer and file ---
        rowOf(panel, "send-2/1").button("×").clicked();
        rowOf(panel, "send-2/2").button("Send now").clicked();
        rowOf(panel, "save-1/3").button("Fetch now").clicked();
        headerOf(panel, "save").button("Cancel all").clicked();
        headerOf(panel, "send:p-phone").button("Clear").clicked();
        same(calls, [["skip", "send-2", 1], ["now", "send-2", 2], ["now", "save-1", 3], ["cancel", "save-1"], ["clear", "send-1", "page"]],
             "a file's \"×\", \"Send now\", \"Fetch now\", a group's \"Cancel all\", Clear: each on its own transfer and file, Clear for the page");

        // --- capsules keep their identity while the list changes around them ---
        const before = { header: listItem(panel, "send:p-laptop"), stalled: cardOf(panel, "send-2/1"), saveRow: cardOf(panel, "save-1/2") };
        const moved = send("send-2", "laptop", sending.files.map((item, index) => index === 1 ? Object.assign({}, item, { bytes: 900, progressAt: suite.now }) : item));
        const fresh = send("send-3", "desk", [file("m.txt", "queued")]);
        fake.taildrop = taildropOf(calls, [fresh, moved, saving], { incoming: [] });
        same(keysIn(panel).slice(5, 9), ["send:p-desk", "send-3/0", "send:p-laptop", "send-2/0"], "a new device's group on top of the devices (under the saves); the cleared one gone");
        assert(listItem(panel, "send:p-phone") === null && listItem(panel, "send-1/0") === null, "… its header and capsules gone with it");
        assert(listItem(panel, "send:p-laptop") === before.header && cardOf(panel, "send-2/1") === before.stalled && cardOf(panel, "save-1/2") === before.saveRow,
               "… the others keep their capsules (the same delegates)");
        same(rows("send-2/1"), ["b.txt", "Sending · 90 %", ["normal", 0.9], ["×"]], "… and show their file's news: moving again, out of warning");
        same(findAll(panel, "taildropIncoming").filter(item => shown(item)).length, 0, "the file that came in: its capsule gone");
        assert(!shown(findAll(panel, "taildropIncomingTitle")[0]), "… and the \"Receiving\" header with it");

        // A send's progress unknown (the event stream down): "Sending…" and a bar of unknown length
        fake.taildrop = taildropOf(calls, [moved], { progressKnown: false });
        same(rows("send-2/1"), ["b.txt", "Sending…", ["normal", -1], ["×"]], "no progress readable: \"Sending…\", never a stall");
        // Being checked: "Cancel all" offered
        fake.taildrop = taildropOf(calls, [send("send-4", "laptop", [file("n.txt", "queued")], { checking: true })]);
        same(headerOf(panel, "send:p-laptop").buttons, ["Cancel all"], "being checked: \"Cancel all\" offered");
        // Two sends to one device: in sending order, the older send's files first
        fake.taildrop = taildropOf(calls, [send("send-7", "laptop", [file("b.txt", "queued")]), send("send-6", "laptop", [file("a.txt", "running"), file("c.txt", "queued")])]);
        same(keysIn(panel), ["send:p-laptop", "send-6/0", "send-6/1", "send-7/0"], "two sends to one device: the older send's files first");

        // --- names from other people's devices: plain text ---
        fake.taildrop = taildropOf(calls, [send("send-5", crafted, [file(crafted, "running", { bytes: 10 })], { targetId: "p-x" })],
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
        walk(panel);
        assert(texts.length >= 3, "the crafted device and file names shown: header, capsule, incoming (" + texts.length + ")");
        for (const text of texts)
            assert(text.textFormat === Text.PlainText && text.text.indexOf(crafted) >= 0, "… as plain text, kept literally: " + String(text.text).slice(0, 60));

        // Cleared from the page: not listed
        fake.taildrop = taildropOf(calls, [send("send-6", "laptop", [file("o.txt", "sent")], { pageCleared: true, origin: "popup" })]);
        same(keysIn(panel), [], "cleared on the page (still in the popup): not listed");
        same(findAll(panel, "taildropPanelRule").filter(item => shown(item)).length, 1, "… nothing listed: no rule under the receive part");

        // --- several devices: the pills are toggles, Send's label and devices one decision ---
        const devices = [{ id: "p1", name: "laptop", note: "", available: true, argument: "100.64.0.1" },
                         { id: "p2", name: "phone", note: "", available: true, argument: "100.64.0.2" },
                         { id: "p3", name: "tablet", note: "", available: true, argument: "100.64.0.3" },
                         { id: "p4", name: "desk", note: "offline", available: false, argument: "100.64.0.4" }];
        const chosenOnce = ["/home/user/a.txt", "/home/user/b.txt"];
        const pickedState = picked => taildropOf(calls, [], { targets: devices, targetIds: picked, chosen: chosenOnce,
                                                              sendButton: TaildropTransferRules.sendButton(devices, picked, chosenOnce.length) });
        const pills = () => findAll(panel, "taildropTarget").filter(pill => shown(pill));
        const sendButton = () => findAll(panel, "taildropSend").find(button => shown(button));
        calls.length = 0;
        fake.taildrop = pickedState([]);
        same(pills().map(pill => [pill.label, pill.picked, pill.enabled]),
             [["laptop", false, true], ["phone", false, true], ["tablet", false, true], ["desk · offline", false, false]], "a pill per device, none picked, the offline one off");
        same(findAll(panel, "taildropChosen").filter(line => shown(line)).map(line => line.text), chosenOnce, "the chosen files listed");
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
        same(findAll(panel, "taildropListTitle").filter(title => shown(title)).map(title => title.text),
             ["To laptop · 1 file", "To phone · 1 file", "To tablet · 1 file"], "three transfers from one Send: a header each");

        panel.destroy();
        fake.destroy();
        notificationSetting();
        popup();
        onePanel();
        popupChosen();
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
             ["2 files", "No progress", 1], "… under the device: both sends on one line (the second queued behind the first is there), why it is in warning, \"Cancel all\"");
        same([inside(laptop, "taildropPopupStallName")[0]?.text, inside(laptop, "taildropPopupStall")[0]?.text], ["a.txt", "No progress for 3 min"], "… the stalled file's lines");
        same(inside(laptop, "taildropPopupFileCancel").map(button => button.label), ["×"], "… with its \"×\"");
        same([inside(laptop, "taildropPopupCancel")[0].label, inside(laptop, "taildropPopupCancel")[0].confirm, inside(laptop, "taildropPopupFileCancel")[0].confirm],
             ["Cancel all", true, true], "… \"Cancel all\" and the file's \"×\" both ask first");
        calls.length = 0;
        inside(laptop, "taildropPopupFileCancel")[0].clicked();
        inside(laptop, "taildropPopupCancel")[0].clicked();
        same(calls, [["skip", "send-1", 0], ["cancel", "send-2"], ["cancel", "send-1"]],
             "the stalled file's \"×\" stops it; the line's \"Cancel all\" stops both sends to the device");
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
             ["a.txt", "No progress", 0, 0, 0], "the device rows show only their one-line state (a stall: \"No progress\"): no stall line, no button");
        same(findAll(laptopSplit, "taildropPopupProgress")[0].kind, "warning", "… a stalled file's device: its bar in warning");
        same([inside(panelItem("send:p-phone"), "taildropListCancel")[0].subject, inside(panelItem("send:p-laptop"), "taildropListCancel")[0].subject], ["send-4", "send-3"],
             "a header's \"Cancel all\" asks about the sends it stops (their ids): one started meanwhile drops the question");
        calls.length = 0;
        inside(panelItem("send:p-phone"), "taildropListCancel")[0].clicked();
        inside(panelItem("send-3/0"), "taildropFileCancel")[0].clicked();
        inside(panelItem("send-5/0"), "taildropNow")[0].clicked();
        same(calls, [["cancel", "send-4"], ["skip", "send-3", 0], ["now", "send-5", 0]],
             "a header's \"Cancel all\" stops its device's sends; a row's \"×\" its file; \"Send now\" its file");

        // The files panel's rows keep their identity (keys) while the transfers are read anew
        const before = [panelItem("send:p-laptop"), panelItem("send-3/0"), panelItem("send-4/0")];
        const moved = three.map(transfer => Object.assign({}, transfer, { files: transfer.files.map(item => Object.assign({}, item, { bytes: item.bytes + 50 })) }));
        fake.taildrop = taildropOf(calls, [mine("send-6", "laptop", [file("d.txt", "queued")])].concat(moved), popupExtra());
        assert(panelItem("send:p-laptop") === before[0] && panelItem("send-3/0") === before[1] && panelItem("send-4/0") === before[2],
               "the transfers read anew, one more added: the same rows (delegates)");
        same(findAll(panelItem("send-4/0"), "taildropFileState")[0].text, "Sending · 15 %", "… showing their file's news");
        same(findAll(panel, "taildropListItem").filter(item => shown(item)).map(item => item.modelData).slice(0, 3), ["send:p-laptop", "send-3/0", "send-6/0"],
             "… the new send under its device's header, after the older send's file");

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

    // Several files picked for a device: "N files" on its row opens the files panel, which
    // lists each under the device with its "×" (dropping that file alone); a click again closes
    // it; the files sent or dropped close it, and the next ones picked do not open it; one file:
    // its name, nothing to click
    function popupChosen() {
        const calls = [];
        const fake = popupClient();
        fake.devices = [{ id: "p-laptop", name: "laptop", online: true, ipv4: "100.64.0.9", canReceiveFiles: true }];
        const targets = [{ id: "p-laptop", name: "laptop", online: true, available: true, note: "", argument: "100.64.0.9" }];
        const withChoices = choices => taildropOf(calls, [], {
            popupChoices: choices, popupNotes: {}, popupKept: Object.keys(choices), statusText: "", waitingCount: 0, targets: targets,
            chooseForPopup: () => true, sendChoice: () => true, dropChoice: () => {}, dropPopupNote: () => {}, save: () => true,
            dropChosenFile: (deviceId, path) => calls.push(["dropChosen", deviceId, path])
        });
        // A crafted name without a slash: a path's last part is the name shown
        const craftedName = "<b>x<img src=\"x.png\">";
        const paths = ["/home/u/one.txt", "/home/u/" + craftedName, "/home/u/three.txt"];
        fake.taildrop = withChoices({ "p-laptop": paths });
        const view = _popup.createObject(null, { client: fake, _ready: true });
        const row = () => findAll(view, "tailscalePopupSendRow").find(item => item.deviceId === "p-laptop") ?? null;
        const label = () => findAll(row(), "taildropPopupFiles")[0];
        const area = () => findAll(row(), "taildropPopupFilesArea")[0];
        const panel = () => findAll(view, "taildropFilesPanel")[0];
        const shownKeys = () => findAll(panel(), "taildropListItem").filter(item => shown(item)).map(item => item.modelData);

        same([label().text, area().enabled, view.split, shown(panel())], ["3 files", true, false, false], "3 files picked: \"3 files\" on the row, one panel");
        area().clicked(null);
        same([view.split, shown(panel())], [true, true], "\"3 files\" clicked: the files panel beside the popup");
        same(shownKeys(), ["send:p-laptop"].concat(paths.map(path => TaildropTransferRules.chosenKey("p-laptop", path))),
             "… the device's header, then each picked file");
        same(findAll(listItem(panel(), "send:p-laptop"), "taildropListTitle")[0].text, "laptop", "… the header names the device");
        const card = cardOf(panel(), TaildropTransferRules.chosenKey("p-laptop", paths[1]));
        const parts = partsOf(card);
        same([parts.name.text, parts.name.textFormat, parts.state.text, parts.bar], [craftedName, Text.PlainText, "Not sent", null],
             "… a picked file's capsule: its name as plain text, \"Not sent\", no bar");
        const drop = findAll(card, "taildropChosenDrop").filter(button => shown(button));
        same([drop.length, drop[0].label, drop[0].confirm], [1, "×", false], "… its \"×\", which does not ask");
        drop[0].clicked();
        same(calls, [["dropChosen", "p-laptop", paths[1]]], "… which drops that file from the device's choice");

        // Read anew with one file fewer: the panel stays, that file gone from it
        fake.taildrop = withChoices({ "p-laptop": [paths[0], paths[2]] });
        same([label().text, view.split, shownKeys().length], ["2 files", true, 3], "one dropped: \"2 files\", the panel with the two left");
        area().clicked(null);
        same([view.split, shown(panel())], [false, false], "\"2 files\" clicked again: back to one panel");
        area().clicked(null);
        assert(view.split, "… and again: open");

        // Sent or dropped: closed, and the next files picked do not open it by themselves
        fake.taildrop = withChoices({});
        same([view.split, view.filesOpen], [false, false], "the files sent or dropped: one panel");
        fake.taildrop = withChoices({ "p-laptop": paths });
        same([label().text, view.split], ["3 files", false], "… files picked again: \"3 files\", one panel until clicked");

        // One file: its name, not a control
        fake.taildrop = withChoices({ "p-laptop": [paths[0]] });
        same([label().text, area().enabled, label().font.underline], ["one.txt", false, false], "one file picked: its name, nothing to click");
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
             [false, 1, "a.txt", "40 %", ["Cancel all"]], "one file: its name, its share and \"Cancel all\"");
        const sent = inside("taildropPopupSent")[0];
        assert(sent.parent !== inside("taildropPopupState")[0].parent && sent.parent !== inside("taildropPopupCancel")[0].parent,
               "… its name alone on its line, nothing beside it");
        same([inside("taildropPopupStallName").length, inside("taildropPopupWaiting").length, inside("taildropPopupNow").length], [0, 0, 0],
             "… nothing waiting: no file line, no \"Send now\"");
        const stateIcon = () => inside("taildropPopupStateIcon")[0] ?? null;
        same([stateIcon()?.text, String(stateIcon()?.color), String(inside("taildropPopupState")[0].color), findAll(row(), "taildropPopupProgress")[0].wave],
             [statuses.sending.icon, String(Api.theme.accent), String(Api.theme.textSecondary), true],
             "… the sending icon in the accent before the share (the text secondary), the bar waving");
        assert(standsBefore(stateIcon(), inside("taildropPopupState")[0]), "… the icon before the state text, on its line");

        // That file stalled: the line's own text says so, in warning, the bar in warning
        fake.taildrop = taildropOf(calls, [mine("send-1", [stalled("a.txt")])], extra);
        same([text("taildropPopupSent"), text("taildropPopupState"), inside("taildropPopupState")[0].color === Api.theme.warning,
              findAll(row(), "taildropPopupProgress")[0].kind, inside("taildropPopupStall").length, inside("taildropPopupFileCancel").length + inside("taildropPopupNow").length],
             ["a.txt", "No progress for 3 min", true, "warning", 0, 0], "one stalled file: \"No progress for 3 min\" under its name in warning, a warning bar, no second line");
        same(inside("taildropPopupCancel").map(button => button.label), ["Cancel all"], "… only the line's \"Cancel all\"");
        same([stateIcon()?.text, String(stateIcon()?.color), findAll(row(), "taildropPopupProgress")[0].wave], [statuses.stalled.icon, String(Api.theme.warning), false],
             "… the stalled icon in warning, the bar not waving");

        // A stalled file and one waiting behind it
        fake.taildrop = taildropOf(calls, [mine("send-2", [file("b.txt", "queued")]), mine("send-1", [stalled("a.txt")])], extra);
        same([text("taildropPopupSent"), text("taildropPopupStallName"), text("taildropPopupStall"),
              inside("taildropPopupStallName")[0].color === Api.theme.warning, inside("taildropPopupStall")[0].color === Api.theme.warning],
             ["2 files", "a.txt", "No progress for 3 min", true, true], "a stall and a queued file: the stalled file's name alone, then its line, both in warning");
        assert(inside("taildropPopupStallName")[0].parent !== inside("taildropPopupStall")[0].parent, "… its name on a line of its own");
        same(findAll(row(), "taildropPopupProgress")[0].kind, "warning", "… the bar in warning");
        same([inside("taildropPopupStallIcon")[0]?.text, String(inside("taildropPopupStallIcon")[0]?.color), inside("taildropPopupWaitingIcon")[0]?.text,
              String(inside("taildropPopupWaitingIcon")[0]?.color)], [statuses.stalled.icon, String(Api.theme.warning), statuses.queued.icon, String(Api.theme.textMuted)],
             "… the stalled file's line with its icon in warning, the waiting file's with the queued icon, muted");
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

        // The line's "Cancel all" asks about the sends it cancels
        fake.taildrop = taildropOf(calls, [mine("send-2", [file("b.txt", "queued")]), mine("send-1", [stalled("a.txt")])], extra);
        const cancel = inside("taildropPopupCancel")[0];
        same([cancel.label, cancel.confirm, cancel.confirmLabel, cancel.subject], ["Cancel all", true, "Cancel all?", "send-2 send-1"],
             "the line's \"Cancel all\" asks \"Cancel all?\", about the ids it cancels");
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
        same([stateIcon()?.text, String(stateIcon()?.color), String(inside("taildropPopupState")[0].color), findAll(row(), "taildropPopupProgress")[0].wave],
             [statuses.done.icon, String(Api.theme.success), String(Api.theme.success), false], "… the done icon and the text in success, no wave");

        // Failed: the line, its icon and its bar in danger
        fake.taildrop = taildropOf(calls, [mine("send-1", [file("a.txt", "failed", { reason: "Not readable" })])], extra);
        same([stateIcon()?.text, String(stateIcon()?.color), String(inside("taildropPopupState")[0].color), findAll(row(), "taildropPopupProgress")[0].kind,
              findAll(row(), "taildropPopupProgress")[0].wave],
             [statuses.failed.icon, String(Api.theme.error), String(Api.theme.error), "danger", false], "failed: the icon, the line and the bar in danger (the error colour)");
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
        same(look("send-2/1"), ["b.txt", "Sending · 40 %", ["normal", 0.4], ["×"]], "running: its share, its bar, its \"×\"");
        same(look("send-2/2"), ["c.txt", "No progress for 4 min", ["warning", 0.2], ["×"]], "stalled: the stall line, the bar in warning, its \"×\" only");
        same(look("send-2/3"), ["d.txt", "Queued", null, ["Send now", "×"]], "queued: no bar, \"Send now\" and its \"×\"");
        same(look("send-2/4"), ["e.txt", "Not readable", ["danger", 1], []], "failed: why, the bar full in danger");
        same(look("send-2/5"), ["f.txt", "Cancelled", null, []], "cancelled by its \"×\": no bar, no button");
        same(look("save-1/1"), ["j.bin", "Queued", null, ["Fetch now", "×"]], "a queued save: \"Fetch now\"");
        const tone = key => String(partsOf(cardOf(list, key)).state.color);
        same([tone("send-2/2"), tone("send-2/4"), tone("send-2/0"), tone("send-2/3"), tone("send-2/1")],
             [String(Api.theme.warning), String(Api.theme.error), String(Api.theme.success), String(Api.theme.textMuted), String(Api.theme.textSecondary)],
             "the text's tone: a stall in warning, a failure in the error colour, sent in success, queued muted, running plain");
        // The status icon before the state text, in the status's colour; the bar waves only while it moves
        const icon = key => findAll(cardOf(list, key), "taildropStatusIcon")[0] ?? null;
        const statusOf = key => [icon(key)?.text, String(icon(key)?.color), partsOf(cardOf(list, key)).bar?.wave ?? null];
        same(["send-2/0", "send-2/1", "send-2/2", "send-2/3", "send-2/4", "send-2/5", "save-1/0", "save-1/1"].map(statusOf),
             [[statuses.done.icon, String(Api.theme.success), false], [statuses.sending.icon, String(Api.theme.accent), true],
              [statuses.stalled.icon, String(Api.theme.warning), false], [statuses.queued.icon, String(Api.theme.textMuted), null],
              [statuses.failed.icon, String(Api.theme.error), false], [statuses.cancelled.icon, String(Api.theme.textMuted), null],
              [statuses.saving.icon, String(Api.theme.accent), true], [statuses.queued.icon, String(Api.theme.textMuted), null]],
             "each capsule's icon and its colour by status (sent, sending, stalled, queued, failed, cancelled, saving, queued); the wave only on bars that move");
        assert(standsBefore(icon("send-2/1"), partsOf(cardOf(list, "send-2/1")).state), "… the icon before the state text, on its line");
        same(String(partsOf(cardOf(list, "send-2/4")).bar.kind), "danger", "… a failed file's bar in danger");
        const stalledParts = partsOf(cardOf(list, "send-2/2"));
        assert(stalledParts.name.parent !== stalledParts.state.parent && stalledParts.state.parent === stalledParts.buttons[0].parent,
               "the name on a line of its own; the state and the buttons on the next");

        // --- headers: their "Cancel all", a rule between groups ---
        const header = key => listItem(list, key);
        const rule = key => shown(findAll(header(key), "taildropListRule")[0]);
        same([rule("send:p-laptop"), rule("send:p-phone"), rule("save")], [false, true, true], "a rule between groups, none above the first");
        same(findAll(list, "taildropListTitle").filter(title => shown(title)).map(title => title.text), ["laptop", "phone", "Received files"], "the headers' titles");
        assert(["send-2/0", "send-2/3", "send-1/0"].every(key => !shown(findAll(listItem(list, key), "taildropListRule")[0])), "… files have none");
        const laptopCancel = findAll(header("send:p-laptop"), "taildropListCancel")[0];
        same([laptopCancel.label, laptopCancel.confirm, laptopCancel.confirmLabel, laptopCancel.tooltip, laptopCancel.subject],
             ["Cancel all", true, "Cancel all?", "Cancel all files", "send-2"], "a header's \"Cancel all\" asks \"Cancel all?\", about the ids it cancels");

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
        same(look("send-2/2"), ["c.txt", "Sending · 90 %", ["normal", 0.9], ["×"]], "… showing their file's news: moving again, out of warning");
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
        pageFrame();
        offPanel();
    }

    // ---- the page in the settings window's frame ----

    // The page's section as the settings window shows it (ModuleTestKit.pageFrame): its
    // summary row (the warning tone on a problem, "No transfers" muted when nothing happens),
    // no file of its own; "Files…" opens the side panel with the list, whose capsules keep
    // their identity by key; Close and a click on the dimmed page close it, the page left
    // working (the lock is the core's SidePanelTest's: locking the kit's session would reach
    // the live suites running beside this one); files dropped on the row join the send list and open it (the drop's
    // URLs: a test cannot make a drop that carries URLs); every setting's control at the
    // right end of its row; the frame going with the panel open
    function pageFrame() {
        const calls = [];
        const record = name => (...args) => {
            calls.push([name].concat(args));
            return 1;
        };
        const fake = fakeClient();
        const stalledSend = send("send-1", "laptop", [file("a.txt", "running", { bytes: 400, progressAt: suite.now - 3 * suite.minute }), file("b.txt", "queued")]);
        const extra = { waitingCount: 1, waiting: [{ shown: "f.bin" }], folderIsDefault: false, addPaths: record("add"), chooseFolder: record("chooseFolder"),
                        resetFolder: record("resetFolder"), setConflict: record("conflict"), setAutoSave: record("autoSave"), save: record("save"),
                        openFolder: record("openFolder") };
        fake.taildrop = taildropOf(calls, [stalledSend], extra);
        let frame = null;
        let section = null;
        const host = () => frame.sidePanelHost;
        const summary = () => findAll(section, "taildropSummary")[0];
        // The summary as shown: "No transfers", or its StatusPills — each its icon, label,
        // kind and parts (icon, count, kind, tip)
        const summaryLine = () => findAll(section, "taildropSummaryLine")[0];
        const pills = () => findAll(section, "taildropSummaryPill").filter(pill => shown(pill));
        const looks = () => pills().map(pill => [pill.icon, pill.label, pill.kind, Array.from(pill.parts).map(part => [part.icon, part.text, part.kind, part.tip])]);
        // The tooltip of each part as the pill shows it (the tooltip's own showing on hover is
        // the core's StatusPillTest)
        const tipsOf = pill => findAll(pill, "part").filter(part => shown(part)).map(part => part.part?.tip ?? null);
        const linesOf = pill => findAll(pill, "line").filter(line => shown(line)).map(line => line.children.map(child => child.text ?? "").filter(text => text !== "").join(" "));
        const sent = (name, extra) => file(name, "sent", extra);
        const built = () => findAll(host(), "taildropPanel")[0] ?? null;
        const filesButton = () => findAll(section, "taildropFilesButton")[0];
        const closeButton = () => {
            const found = [];
            const walk = node => {
                if (!node)
                    return;
                if (node.label === "Close" && typeof node.clicked === "function" && shown(node))
                    found.push(node);
                for (const child of node.children ?? [])
                    walk(child);
            };
            walk(host());
            return found[0] ?? null;
        };
        // The dimmed page beside the panel: the click area as wide as the frame
        const outside = () => {
            const found = [];
            const walk = node => {
                if (!node)
                    return;
                if (node instanceof MouseArea && node.enabled && Math.abs(node.width - frame.width) < 1)
                    found.push(node);
                for (const child of node.children ?? [])
                    walk(child);
            };
            walk(host());
            return found[0] ?? null;
        };
        const listed = () => built() !== null && keysIn(host()).length > 0 && findAll(host(), "taildropFileCard").some(card => shown(card) && card.width > 0);
        // A setting's control: its right edge on the page
        const rightEdge = item => item.mapToItem(section, item.width, 0).x;
        const controls = () => [findAll(section, "taildropDefaultFolder")[0], findAll(section, "taildropConflict")[0], findAll(section, "taildropAutoSave")[0],
                                findAll(section, "taildropNotifications")[0]];

        then("the page laid out in its frame", () => {
            _window.visible = true;
            if (frame === null) {
                frame = ModuleTestKit.pageFrame.createObject(_stage, { width: 600, height: 500 });
                section = _page.createObject(frame.body, { client: fake });
            }
            return section.width > 0 && summary().width > 0 && controls().every(item => item.width > 0);
        }, () => {
            // --- the summary row: the status pills ---
            const icons = TaildropTransferRules;
            same(looks(), [[statuses.sending.icon, "Sending 0/2", "normal",
                            [[statuses.queued.icon, "1", "muted", "1 queued"], [statuses.stalled.icon, "1", "warning", "1 with no progress for 3 min"]]],
                           [statuses.receiving.icon, "Receiving 0/1", "normal", [[statuses.inbox.icon, "1", "muted", "1 in Tailscale's inbox"]]]],
                 "the summary: the sends' pill (queued, the stall) and the received files' (the inbox), each status an icon and its count in its kind");
            same(pills().map(pill => tipsOf(pill)), [["1 queued", "1 with no progress for 3 min"], ["1 in Tailscale's inbox"]], "… each part with its tooltip");
            same(shown(summaryLine()), false, "… no \"No transfers\"");
            const sendPill = pills()[0];
            same([sendPill.expanded, linesOf(sendPill)], [false, []], "folded at first");
            const pillTop = () => sendPill.mapToItem(section, 0, 0).y;
            const foldedHeight = sendPill.height;
            click(sendPill);
            same([sendPill.expanded, linesOf(sendPill)], [true, [statuses.queued.icon + " 1 queued", statuses.stalled.icon + " 1 with no progress for 3 min"]],
                 "a click on the pill expands it: one status per line, its icon and its line");
            assert(sendPill.implicitHeight > foldedHeight, "… it grows down (" + foldedHeight + " → " + sendPill.implicitHeight + " px)");
            assert(Math.abs(filesButton().mapToItem(section, 0, 0).y - pillTop()) <= 1, "… \"Files…\" stays on the first line, at the pills' top");
            // The pill's counts change: the same pill, still expanded (the pills are keyed)
            fake.taildrop = taildropOf(calls, [send("send-1", "laptop", [file("a.txt", "running", { bytes: 600, progressAt: suite.now - 3 * suite.minute }), sent("b.txt")])], extra);
            same([pills()[0] === sendPill, sendPill.expanded, sendPill.label], [true, true, "Sending 1/2"], "its counts changed: the same pill, still expanded");
            click(sendPill);
            same([sendPill.expanded, linesOf(sendPill)], [false, []], "… a second click collapses it");
            // Expanded, its parts gone ("Sent 2/2"): it folds, and stays folded when parts come back
            click(sendPill);
            same(sendPill.expanded, true, "expanded again");
            fake.taildrop = taildropOf(calls, [send("send-1", "laptop", [sent("a.txt"), sent("b.txt")])], extra);
            same([pills()[0] === sendPill, sendPill.label, sendPill.expanded], [true, "Sent 2/2", false], "its parts gone: the same pill, folded");
            fake.taildrop = taildropOf(calls, [send("send-1", "laptop", [file("a.txt", "queued"), sent("b.txt")])], extra);
            same([pills()[0] === sendPill, sendPill.label, sendPill.expanded, linesOf(sendPill)], [true, "Sending 1/2", false, []],
                 "… parts back: it stays folded");

            // --- the variants ---
            fake.taildrop = taildropOf(calls, [send("send-1", "laptop", [sent("a.txt"), sent("b.txt")])], Object.assign({}, extra, { waitingCount: 0, waiting: [] }));
            same(looks(), [[statuses.done.icon, "Sent 2/2", "success", []]], "every file sent: \"✓ Sent 2/2\" in success, no parts");
            fake.taildrop = taildropOf(calls, [send("send-1", "laptop", [sent("a.txt"), file("b.txt", "failed", { reason: "Not readable" })])],
                                       Object.assign({}, extra, { waitingCount: 0, waiting: [] }));
            same(looks(), [[statuses.sending.icon, "Sent 1/2 ·", "normal", [[statuses.failed.icon, "1", "danger", "1 failed · Not readable"]]]],
                 "finished with a failure: \"Sent 1/2 ·\" and the failed part in danger, its reason in the tip");
            fake.taildrop = taildropOf(calls, [], Object.assign({}, extra, { waitingCount: 0, waiting: [] }));
            same([shown(summaryLine()), summaryLine().text, String(summaryLine().color), summaryLine().textFormat, pills().length],
                 [true, "No transfers", String(Api.theme.textMuted), Text.PlainText, 0], "nothing happens: \"No transfers\", muted, no pill");
            fake.taildrop = taildropOf(calls, [], Object.assign({}, extra, { waitingCount: 3, waiting: [{ name: "a" }, { name: "b" }, { name: "c" }] }));
            same(looks(), [[statuses.receiving.icon, "Receiving 0/3", "normal", [[statuses.inbox.icon, "3", "muted", "3 in Tailscale's inbox"]]]],
                 "files waiting: the received files' pill alone (the sends' gone)");
            fake.taildrop = taildropOf(calls, [], Object.assign({}, extra, { waitingCount: -1, waiting: [], busWaiting: true }));
            same(looks(), [[statuses.receiving.icon, "Receiving", "normal", [[statuses.inbox.icon, "", "muted", "Files in Tailscale's inbox"]]]],
                 "the count unknown, the event stream saying files wait: the inbox without a count");
            fake.taildrop = taildropOf(calls, [stalledSend], extra);
            same(pills().length, 2, "the two pills again");
            same(filesButton().label, "Files…", "beside it, \"Files…\"");
            assert(Math.abs(rightEdge(filesButton()) - section.width) <= 1, "… at the right end of the row");

            // --- the page itself lists no file ---
            same(["taildropFileCard", "taildropListItem", "taildropTarget", "taildropSend", "taildropChooseFiles"].map(name => findAll(frame.body, name).length),
                 [0, 0, 0, 0, 0], "the page itself: no capsule, no list, no pill, no Send, no chooser");
            assert(built() === null, "… the panel's content not built while it is closed");

            // --- every setting's control at the right end of its row ---
            for (const control of controls())
                assert(Math.abs(rightEdge(control) - section.width) <= 1, control.objectName + " at the right end of its row (" + Math.round(rightEdge(control)) + " of " + section.width + ")");
            const folderRow = findAll(section, "taildropFolder")[0];
            same([folderRow.label, folderRow.value], ["Save to", "/home/user/Downloads"], "\"Save to\" with the folder");
            const choose = findAll(section, "taildropChooseFolder")[0];
            assert(rightEdge(choose) < findAll(section, "taildropDefaultFolder")[0].mapToItem(section, 0, 0).x, "… Choose… before Default, both at the end");
            findAll(section, "taildropAutoSave")[0].toggled();
            findAll(section, "taildropConflict")[0].picked("overwrite");
            same(calls, [["autoSave", true], ["conflict", "overwrite"]], "the switch and the dropdown call the client");
            calls.length = 0;

            // --- Taildrop on this computer: the switch in the heading ---
            const onSwitch = findAll(section, "taildropEnabled")[0];
            let heading = onSwitch.parent;
            while (heading && heading.text !== "Taildrop")
                heading = heading.parent;
            assert(heading !== null && heading !== undefined, "the switch stands in the \"Taildrop\" heading");
            assert(Math.abs(rightEdge(onSwitch) - section.width) <= 1, "… at the right end of its line");
            assertEqual(Math.round(onSwitch.mapToItem(section, 0, onSwitch.height / 2).y), Math.round(heading.mapToItem(section, 0, heading.topPadding + heading.contentHeight / 2).y),
                        "… on the heading's line (centred on its text, under the line above it)");
            same([onSwitch.checked, onSwitch.children.some(child => child.text === "Taildrop on this computer")], [true, true],
                 "… on by default, its tooltip \"Taildrop on this computer\"");
            const offTaildrop = Object.assign({}, extra, { waitingCount: 2, enabled: false, off: TaildropRules.offState(false, 2), autoSave: false,
                                                           setEnabled: record("enabled") });
            fake.taildrop = taildropOf(calls, [], offTaildrop);
            same([onSwitch.checked, looks()], [false, [[icons.offIcon, "Off · 2 in inbox", "muted", []]]],
                 "off: the switch shows it, one muted pill says the files wait in the inbox");
            const autoSwitch = findAll(section, "taildropAutoSave")[0];
            same([autoSwitch.checked, autoSwitch.enabled], [false, false], "… the auto-save switch off and unavailable");
            fake.taildrop = taildropOf(calls, [], Object.assign({}, offTaildrop, { waitingCount: 0, off: TaildropRules.offState(false, 0) }));
            same(looks(), [[icons.offIcon, "Off", "muted", []]], "… nothing waiting: \"Off\"");
            same([section.addDropped(["file:///home/user/dropped.txt"]), section.filesOpen], [false, false], "… a drop on the row refused");
            onSwitch.toggled();
            fake.taildrop = taildropOf(calls, [stalledSend], Object.assign({}, extra, { setEnabled: record("enabled") }));
            onSwitch.toggled();
            same(calls, [["enabled", true], ["enabled", false]], "the switch turns it on and off");
            calls.length = 0;

            filesButton().clicked();
            same(section.filesOpen, true, "\"Files…\": the panel open");
        });
        let before = null;
        then("\"Files…\" opens the panel with the list", listed, () => {
            same(keysIn(host()), ["send:p-laptop", "send-1/0", "send-1/1"], "the panel: the page's transfers in the file list");
            const waiting = findAll(built(), "taildropWaiting")[0];
            same([waiting.text, waiting.textFormat, waiting.wrapMode, waiting.maximumLineCount], ["1 file waiting · f.bin", Text.PlainText, Text.NoWrap, 1],
                 "… the waiting files: one line, plain text");
            before = { header: listItem(host(), "send:p-laptop"), card: cardOf(host(), "send-1/0") };
            const copied = Object.assign({}, stalledSend, { files: stalledSend.files.map(item => Object.assign({}, item)) });
            fake.taildrop = taildropOf(calls, [send("send-2", "phone", [file("c.txt", "queued")]), copied], extra);
            same(keysIn(host()), ["send:p-phone", "send-2/0", "send:p-laptop", "send-1/0", "send-1/1"], "a send to another device: its group on top");
            assert(listItem(host(), "send:p-laptop") === before.header && cardOf(host(), "send-1/0") === before.card, "… the others keep their capsules (by key)");
            closeButton().clicked();
            same(section.filesOpen, false, "Close: the panel closed");
        });
        then("closed by Close: its content gone", () => built() === null, () => {
            assert(shown(summary()) && shown(filesButton()), "the page as before");
            filesButton().clicked();
        });
        then("opened again", listed, () => {
            same(keysIn(host()).slice(0, 2), ["send:p-phone", "send-2/0"], "opened again: the list as it is now");
            outside().clicked(null);
        });
        then("closed by a click beside it", () => !section.filesOpen && built() === null, () => {
            assert(shown(summary()), "the page as before");
            // Files dropped on the summary row: not the operator, refused and nothing taken
            calls.length = 0;
            fake.taildrop = taildropOf(calls, [stalledSend], Object.assign({}, extra, { isOperator: false }));
            same([section.addDropped(["file:///home/user/dropped.txt"]), section.filesOpen, calls], [false, false, []],
                 "a drop while not the operator: refused, nothing added, the panel stays closed");
            fake.view = { phase: "stopped" };
            fake.taildrop = taildropOf(calls, [stalledSend], extra);
            same([section.addDropped(["file:///home/user/dropped.txt"]), section.filesOpen, calls], [false, false, []], "… while not connected: refused too");
            fake.view = { phase: "running" };
            same(section.addDropped(["file:///home/user/dropped.txt"]), true, "connected, the operator: taken");
            // A panel closed in the tick it opened: its late build finds nothing to build
            _panel.createObject(null, { client: fake }).destroy();
        });
        then("files dropped on the row: added, the panel open", () => section.filesOpen && built() !== null, () => {
            same(calls.filter(call => call[0] === "add").map(call => call[1].map(url => String(url))), [["file:///home/user/dropped.txt"]], "the dropped file joins the send list");
            // The frame going with the panel open: the page goes, nothing breaks
            frame.destroy();
            fake.destroy();
            _window.visible = false;
        });
    }

    // Taildrop off on this computer: the panel without its send part, its note, the waiting
    // files with Save and Open folder, the list of what still runs with its "×"
    function offPanel() {
        const calls = [];
        const fake = fakeClient();
        const running = send("send-1", "laptop", [file("a.txt", "running", { bytes: 400 })]);
        fake.taildrop = taildropOf(calls, [running], {
            enabled: false, off: TaildropRules.offState(false, 2), waitingCount: 2, waiting: [{ shown: "f.bin" }, { shown: "g.bin" }],
            targets: [{ id: "p1", name: "phone", note: "", available: true }], saveBy: (...args) => { calls.push(["saveBy"].concat(args)); return true; }
        });
        const panel = _panel.createObject(null, { client: fake });
        findAll(panel, "taildropFileList")[0].ready = true;
        const note = findAll(panel, "taildropOffNote")[0];
        same([shown(note), note.text, note.textFormat], [true, "Taildrop is off here. Tailscale still accepts files sent to this computer and keeps them in its inbox until saved.", Text.PlainText],
             "off: the note says Tailscale still accepts files and keeps them");
        same(["taildropTargets", "taildropChooseFiles", "taildropPathField", "taildropSend"].map(name => findAll(panel, name).some(item => shown(item))),
             [false, false, false, false], "… no send part");
        same(findAll(panel, "taildropWaiting")[0].text, "2 files waiting · f.bin, g.bin", "… the waiting files listed");
        const saveButton = findAll(panel, "taildropSave")[0];
        const saveInButton = findAll(panel, "taildropSaveIn")[0];
        same([shown(saveButton), saveButton.available, shown(saveInButton), saveInButton.label, saveInButton.available, shown(findAll(panel, "taildropOpenFolder")[0])],
             [true, true, true, "Save in…", true, true], "… with Save, Save in… (nothing saves by itself while off) and Open folder");
        saveButton.clicked();
        saveInButton.clicked();
        same(calls, [["saveBy", "save", "user"], ["saveBy", "saveIn", "user"]], "… Save saves by hand, Save in… asks for a folder");
        calls.length = 0;
        fake.taildrop = taildropOf(calls, [running], { enabled: true, off: TaildropRules.offState(true, 2), waitingCount: 2, autoSave: true, saveBy: () => true });
        same([shown(findAll(panel, "taildropSave")[0]), shown(findAll(panel, "taildropSaveIn")[0])], [true, false], "on, auto-save on: only Save (for what it left)");
        fake.taildrop = taildropOf(calls, [running], { enabled: true, off: TaildropRules.offState(true, 0), waitingCount: 0, waiting: [], autoSave: true, saveBy: () => true });
        same([shown(findAll(panel, "taildropSave")[0]), shown(findAll(panel, "taildropSaveIn")[0]), shown(findAll(panel, "taildropOpenFolder")[0])], [false, false, true],
             "… and nothing waiting: no greyed Save, \"Open folder\" alone");
        fake.taildrop = taildropOf(calls, [running], { enabled: true, off: TaildropRules.offState(true, 2), waitingCount: 2, autoSave: false, saveBy: () => true });
        same([shown(findAll(panel, "taildropSave")[0]), shown(findAll(panel, "taildropSaveIn")[0])], [true, true], "on, auto-save off: Save and Save in…");
        same(keysIn(panel), ["send:p-laptop", "send-1/0"], "… a send still running listed, with its \"×\"");
        fake.taildrop = taildropOf(calls, [], { off: TaildropRules.offState(true, 0) });
        same([shown(findAll(panel, "taildropOffNote")[0]), shown(findAll(panel, "taildropChooseFiles")[0])], [false, true], "on: no note, the send part back");
        panel.destroy();
        fake.destroy();
    }
}
