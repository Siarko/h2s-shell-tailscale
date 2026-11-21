import QtQuick
import qs.tests
import ".."

// TaildropRules (delivery step 4) on redacted fixtures and adversarial input: who can receive
// (status's TaildropTarget), paths to send and the user-side check, the CLI's refusals, the
// bus's file fields (bus-taildrop.jsonl, synthetic from ipn/backend.go and feature/taildrop),
// arrivals, progress, received names made safe, the waiting list (files-waiting.json), the
// save script's argv and output, the download folder.
TestCase {
    id: suite
    suiteName: "tailscale: Taildrop rules"

    readonly property var rules: TaildropRules

    function fixture(name) {
        const view = Qt.createQmlObject("import Quickshell.Io\nFileView { blockLoading: true }", suite, "fixture");
        view.path = Qt.resolvedUrl("../../fixtures/" + name);
        const text = view.text();
        view.destroy();
        if (!text)
            fail("fixture " + name + " is empty or missing");
        return text;
    }

    function same(actual, expected, message) {
        assertEqual(JSON.stringify(actual), JSON.stringify(expected), message);
    }

    function run() {
        targets();
        paths();
        check();
        sendErrors();
        bus();
        names();
        waiting();
        saving();
        folders();
        choosing();
        off();
        popupRows();
        folderSettingNotes();
    }

    function targets() {
        const status = TailscaleRules.parseStatus(fixture("status-running.json"));
        const devices = TailscaleRules.peers(status, Date.UTC(2026, 10, 15), {});
        const list = rules.targets(devices);
        const peer4 = list.find(item => item.id === "nPEER4CNTRL");
        same([peer4?.available, peer4?.argument, peer4?.note], [true, "100.64.0.4", ""], "real status: TaildropTarget 1 → offered, by its IPv4 address");
        const peer2 = list.find(item => item.id === "nPEER2CNTRL");
        same([peer2?.available, peer2?.note], [false, "offline"], "TaildropTarget 5 (offline) → listed, not offered");
        assert(list.every(item => item.online || item.note === "offline"), "nothing else listed");
        same(rules.targets([{ id: "x", name: "tv", canReceiveFiles: false, fileSharingNote: "its system cannot receive files" },
                            { id: "y", name: "other", canReceiveFiles: false, fileSharingNote: "it belongs to another user" }]), [],
             "other reasons (unsupported OS, another user, missing capability): not targets");
        same(rules.targets([{ id: "z", name: "v6only", canReceiveFiles: true, ipv4: "" }]).map(item => [item.available, item.note]), [[false, "no address"]],
             "no IPv4 address: listed, not offered");
        assertEqual(rules.targetArgument({ ipv4: "192.168.1.5" }), "", "an address outside Tailscale's range: none");
        assertEqual(rules.targetArgument({ ipv4: "-100.64.0.1" }), "", "never something that reads as an option");
        same(rules.targets(null), [], "no devices: none");
    }

    function paths() {
        assertEqual(rules.pathProblem("/home/u/a.txt"), "", "an absolute path");
        same(["relative.txt", "", "/a/../etc/shadow", "/a/./b", "/a\nb", "/tmp/", "/" + "x".repeat(4100), 5].map(path => rules.pathProblem(path) !== ""),
             [true, true, true, true, true, true, true, true], "refused: relative, empty, \"..\", \".\", a newline, a trailing slash, too long, not text");
        const parsed = rules.parsePaths("/home/u/a b.txt\n\nfile:///home/u/%C3%BCber.txt\nfile://localhost/home/u/c.txt\nfile://host/x\nrelative\n/home/u/a b.txt\n-rf");
        same(parsed.paths, ["/home/u/a b.txt", "/home/u/über.txt", "/home/u/c.txt"], "pasted lines and file URLs (decoded), duplicates dropped");
        same(parsed.problems.map(item => item.problem), ["not a local file", "not an absolute path", "not an absolute path"], "another host, a relative path, \"-rf\" refused");
        same(rules.parsePaths(["file:///a/%ZZ"]).problems.map(item => item.problem), ["not a valid file URL"], "a broken URL refused");
        assertEqual(rules.baseName("/home/u/with space.pdf"), "with space.pdf", "the base name the receiver sees");
    }

    function check() {
        const argv = rules.checkArgv(["/a", "/b c"]);
        same(argv.slice(0, 5), ["find", "-P", "/a", "/b c", "-maxdepth"], "find, not following links, the paths (absolute: never read as an expression)");
        const output = "file\t5\t/a\nlink\t0\t/l\nfolder\t0\t/d\nunreadable\t0\t/s\nfile\t9\t/b c\n";
        const result = rules.parseCheck(output, ["/a", "/b c", "/l", "/d", "/s", "/gone"]);
        same(result.map(item => [item.ok, item.size, item.problem]),
             [[true, 5, ""], [true, 9, ""], [false, 0, "Link"], [false, 0, "Folder"], [false, 0, "Not readable"], [false, 0, "Not found"]], "each path's verdict, in the order asked");
        same(rules.parseCheck("file\t1\t/x\nfile\t1\t/y", ["/y"]).length, 1, "only what was asked");
        const command = TailscaleRules.commandFor("fileCp", rules.sendCommandArgs(["/a", "/b c"], { argument: "100.64.0.4" }));
        same(command.argv, ["tailscale", "file", "cp", "--", "/a", "/b c", "100.64.0.4:"], "`file cp -- <paths> <address>:`");
        assertEqual(command.timeLimit, "none", "… no time limit (TaildropClient runs it as the user, never through pkexec; a file that does not move is shown, not stopped)");
        assert(!("send" in TailscaleRules.timeLimits) && !("save" in TailscaleRules.timeLimits), "… and no send or save limit left among the time limits");
        assert(!/100\.64/.test(command.description), "… no address in the description (it reaches notifications)");
    }

    function sendErrors() {
        same(rules.sendError(1, fixture("stderr-access-denied-file-cp.txt")).kind, "denied", "the CLI's access denied (source: cli.go)");
        same(rules.sendError(1, "can't send to 100.64.0.9: cannot send files: target's OS does not support Taildrop").message,
             "Device can't receive files", "the daemon's refusal");
        same(rules.sendError(1, "can't send to 100.64.0.9: unknown target; not in your Tailnet").message, "Unknown device", "an unknown target");
        same(rules.sendError(1, "directories not supported").kind, "folder", "a folder");
        same(rules.sendError(124, "").kind, "error", "no time limit: an exit status of 124 is no timeout");
        same(rules.sendError(1, "500 Internal Server Error: \u001b[31mpeer 100.64.0.7 gone").message, "500 Internal Server Error: [31mpeer [address] gone",
             "anything else: its last line, control characters and addresses removed");
    }

    function bus() {
        const lines = fixture("bus-taildrop.jsonl").split("\n").filter(line => line !== "");
        const digests = lines.map(line => rules.notifyFiles(line));
        same([digests[0].initial, digests[0].files, digests[0].waiting], [true, false, null], "the watch's first message: initial, no file fields");
        same(digests[1].incoming, [{ name: "holiday.jpg", started: Date.UTC(2026, 10, 16, 10), size: 2048, received: 1024, done: false }], "a transfer coming in");
        same([digests[2].incoming[0].done, digests[2].waiting], [true, true], "done, and FilesWaiting attached");
        same([digests[3].files, digests[3].waiting, digests[3].initial], [true, true, false], "any later message carries FilesWaiting while files wait");
        same([digests[7].files, digests[7].waiting, digests[7].initial], [false, null, false], "… its absence on a later message: none wait");
        let seen = [];
        let found = rules.arrivals(seen, digests[1].incoming);
        same(found.arrived, [], "not done: no arrival");
        found = rules.arrivals(found.seen, digests[2].incoming);
        same(found.arrived.map(item => item.name), ["holiday.jpg"], "done: one arrival");
        found = rules.arrivals(found.seen, digests[2].incoming);
        same(found.arrived, [], "the same again (a replayed stream): not twice");
        const progress = rules.sendProgress(digests[5].outgoing, "nPEER4CNTRL", ["notes.txt"], Date.UTC(2026, 10, 16, 10, 5));
        same(progress["notes.txt"], { started: Date.UTC(2026, 10, 16, 10, 5), sent: 2000, size: 4000, finished: false, succeeded: false },
             "this send's entry: the peer's, started since; an older finished one of the same name and another peer's ignored");
        assertEqual(rules.percent(2000, 4000), 50, "50 %");
        assertEqual(rules.percent(10, -1), -1, "size unknown: no percentage");
        same(rules.notifyFiles("not json"), { files: false, initial: false, waiting: null, incoming: null, outgoing: null }, "garbage: nothing");
        {
            const stamp = i => new Date(Date.UTC(2026, 10, 16, 10, 0, 0) + i * 1000).toISOString();
            const many = Array.from({ length: 600 }, (_, i) => ({ ID: "e" + i, PeerID: "p", Name: "f" + i, Started: stamp(i), DeclaredSize: 1, Sent: 1, Finished: true, Succeeded: true }));
            const kept = rules.notifyFiles({ OutgoingFiles: many }).outgoing;
            same([kept.length, kept[0].id, kept[kept.length - 1].id], [512, "e88", "e599"], "600 sends since the daemon started: the newest 512 kept (a new run still matches)");
            const shuffled = rules.notifyFiles({ OutgoingFiles: [many[5], many[2], many[9]] }).outgoing;
            same(shuffled.map(item => item.id), ["e2", "e5", "e9"], "… in the order they started");
        }
        same(rules.notifyFiles({ IncomingFiles: [null, 5, { Name: "" }, { Name: "a", DeclaredSize: "x" }] }).incoming.map(item => [item.name, item.size]), [["a", -1]],
             "odd entries dropped, odd fields defaulted");
    }

    function names() {
        const cases = [
            ["holiday.jpg", "holiday.jpg"], ["../x", "_x"], ["/etc/passwd", "_etc_passwd"], [".bashrc", "bashrc"], ["..", "received file"],
            ["...hidden", "hidden"], ["-rf", "rf"], ["a\nb", "a_b"], ["a‮gpj.exe", "a_gpj.exe"], ["​.profile", "_.profile"],
            ["  spaced  ", "spaced"], ["back\\slash", "back_slash"], ["über naïve.txt", "über naïve.txt"], [5, ""]
        ];
        for (const [input, expected] of cases)
            assertEqual(rules.safeReceivedName(input), expected, "safe name: " + JSON.stringify(input));
        const long = rules.safeReceivedName("a".repeat(300) + ".tar.gz");
        assert(long.endsWith(".gz") && long.length <= rules.maxNameBytes, "300 characters: cut to " + rules.maxNameBytes + " bytes, the extension kept (" + long.length + ")");
        const wide = rules.safeReceivedName("ü".repeat(300));
        assert(wide.length === rules.maxNameBytes / 2, "two-byte characters cut by bytes, never inside a character (" + wide.length + ")");
        assert(rules.safeReceivedName("\u0007\u0000x").indexOf("\u0000") < 0, "no NUL");
        assertEqual(rules.displayName("a‮b"), "a�b", "shown: invisible characters as �");
        assertEqual(rules.displayName("x".repeat(200)).length, 111, "shown: long names shortened");
        assertEqual(rules.numbered("photo.jpg", 2), "photo (2).jpg", "numbered as the CLI does");
        assertEqual(rules.numbered("README", 1), "README (1)", "… without an extension");
    }

    function waiting() {
        const parsed = rules.parseWaiting(fixture("files-waiting.json"));
        assert(parsed.ok, "the waiting list read");
        same(parsed.files.map(file => file.saveAs), ["holiday.jpg", "bashrc", "rf", "report (1).pdf", "bashrc (2)", "_gpj.exe"],
             "made safe, and unique in the batch (\".bashrc\" and \"bashrc\")");
        same(parsed.files.map(file => file.escaped).slice(0, 4), ["holiday.jpg", ".bashrc", "-rf", "report%20(1).pdf"], "names escaped for the URL");
        same(rules.parseWaiting("null"), { ok: true, files: [] }, "null: none");
        same(rules.parseWaiting("{}").ok, false, "not a list: not read");
        same(rules.parseWaiting("<html>").ok, false, "garbage: not read");
    }

    function saving() {
        // Each waiting file is saved by its own run of TaildropTransferRules' script
        const transfer = TaildropTransferRules;
        const files = rules.parseWaiting(fixture("files-waiting.json")).files;
        const options = { curl: "/bin/curl", socket: "/run/ts.sock", policy: "rename", folder: "/home/u/Downloads/", file: files[1] };
        const prepared = transfer.saveFileArgv(options);
        assert(prepared.ok, "a waiting file's save argv");
        same(prepared.argv.slice(0, 2).concat(prepared.argv.slice(3)), ["sh", "-c", "sh", "/bin/curl", "/run/ts.sock", "rename", "/home/u/Downloads", ".bashrc", "bashrc", "30"],
             "sh -c <constant script> with every value an argument (never in the script's text): the escaped name, the name to save as");
        assertEqual(prepared.argv[2], transfer.saveFileScript, "the script is the constant one");
        same(files.map(file => transfer.saveFileArgv(Object.assign({}, options, { file: file })).ok), files.map(() => true), "every listed file has its argv");
        same(transfer.saveFileArgv(Object.assign({}, options, { file: files[3] })).argv.slice(-3, -1), ["report%20(1).pdf", "report (1).pdf"], "a name escaped for the URL");
        // "Save in…": the folder its transfer holds, the same script and argv otherwise
        const elsewhere = transfer.saveFileArgv(Object.assign({}, options, { folder: "/home/u/Received/" }));
        same([elsewhere.ok, elsewhere.argv[2] === transfer.saveFileScript, elsewhere.argv.slice(4)], [true, true, ["/bin/curl", "/run/ts.sock", "rename", "/home/u/Received", ".bashrc", "bashrc", "30"]],
             "another folder (\"Save in…\"): the same script, the folder an argument");
        for (const folder of ["Received", "/home/u/../Received", ""])
            assertEqual(transfer.saveFileArgv(Object.assign({}, options, { folder: folder })).error, "Folder not usable", "… a folder not usable refused as the setting's: " + JSON.stringify(folder));
        const script = transfer.saveFileScript;
        assert(script.indexOf("-L \"$dir\"") >= 0 && script.indexOf("-O \"$dir\"") >= 0, "the script refuses a link and a folder this user does not own");
        assert(script.indexOf("mv -n -T") >= 0 && script.indexOf("mv -f -T") >= 0, "… moves by rename, never into a directory");
        assert(!/pkexec|sudo/.test(script), "… never as root");
        assert(script.indexOf("stop \"$child\"") >= 0 && script.indexOf("rm -rf -- \"$staging\"") >= 0, "… on exit it stops a running request, then removes its own staging directory");
        for (const [change, expected] of [[{ curl: "" }, "Needs curl"], [{ policy: "explode" }, "Bad setting"],
                [{ folder: "Downloads" }, "Folder not usable"], [{ file: null }, "Nothing waiting"],
                [{ file: { escaped: "a%2Fb/c", saveAs: "x" } }, "Bad file name"], [{ file: { escaped: "..", saveAs: "x" } }, "Bad file name"],
                [{ file: { escaped: ".", saveAs: "x" } }, "Bad file name"], [{ file: { escaped: "x", saveAs: ".bashrc" } }, "Bad file name"]])
            assertEqual(transfer.saveFileArgv(Object.assign({}, options, change)).error, expected, "refused: " + expected);
        same(rules.listArgv("/bin/curl", "/run/ts.sock"), ["/bin/curl", "-sS", "--fail", "--unix-socket", "/run/ts.sock", "http://local-tailscaled.sock/localapi/v0/files/"],
             "the listing: GET files/ without ?waitsec (lists, never waits, changes nothing)");
    }

    function folders() {
        assertEqual(rules.defaultFolder("/home/u/Hämtningar", "/home/u"), "/home/u/Hämtningar", "the system's download folder (Api.system)");
        assertEqual(rules.defaultFolder("/data/dl/", "/home/u"), "/data/dl", "… an absolute one elsewhere, without the trailing \"/\"");
        assertEqual(rules.defaultFolder("/home/u", "/home/u/"), "/home/u/Downloads", "the home itself (\"$HOME/\": none): ~/Downloads");
        assertEqual(rules.defaultFolder("relative/dl", "/home/u"), "/home/u/Downloads", "not a folder: ~/Downloads");
        assertEqual(rules.defaultFolder("", "/home/u/"), "/home/u/Downloads", "not read: ~/Downloads");
        assertEqual(rules.defaultFolder("", ""), "", "no home: none");
        assertEqual(rules.folderUrl("/home/u/My Files/#1"), "file:///home/u/My%20Files/%231", "a folder as a file: URL, each part encoded");
        assertEqual(rules.folderUrl("relative"), "", "not absolute: no URL");
        assertEqual(rules.folderProblem("/a/../b"), "\".\" or \"..\" in the path", "\"..\" refused");
        same([rules.canAddFiles(true, true), rules.canAddFiles(false, true), rules.canAddFiles(true, false), rules.canAddFiles(undefined, true)],
             [true, false, false, false], "files can be added only connected and as the operator");
        same(rules.waitingLine(2, [{ shown: "a.txt" }, { shown: "b.txt" }], false), "2 files waiting · a.txt, b.txt", "the waiting files on one line");
        same(rules.waitingLine(1, [{ name: "x\ny\u202e.txt" }], false), "1 file waiting · x\ufffdy\ufffd.txt", "… a name's line breaks and marks made safe");
        const many = Array.from({ length: 40 }, (unused, index) => ({ shown: "holiday-photo-" + index + ".jpg" }));
        const line = rules.waitingLine(40, many, false);
        same([line.length, line.endsWith("…"), line.startsWith("40 files waiting · holiday-photo-0.jpg")], [200, true, true], "… capped at 200 characters");
        same([rules.waitingLine(-1, [], true), rules.waitingLine(-1, [], false), rules.waitingLine(0, [], true)], ["Files waiting", "", ""],
             "the count unknown: \"Files waiting\" while the bus says so; nothing otherwise");
        same([rules.waitingText(2, true), rules.waitingText(1, false), rules.waitingText(-1, true), rules.waitingText(-1, false), rules.waitingText(0, true)],
             ["2 files received", "1 file received", "Files received", "", ""], "the entry's status line");
    }

    function choosing() {
        const answer = changes => Object.assign({ paths: [], cancelled: false, blocked: "", error: "" }, changes);
        same(rules.chosenPaths(answer({ paths: ["/home/u/a.txt", "/home/u/b c.pdf"] })), ["/home/u/a.txt", "/home/u/b c.pdf"], "the chooser's files kept");
        same(rules.chosenPaths(answer({ paths: ["/home/u/a.txt"], cancelled: true })), [], "closed: nothing");
        same(rules.chosenPaths(answer({ blocked: "locked" })), [], "the session locked: nothing");
        same(rules.chosenPaths(answer({ blocked: "busy" })), [], "another chooser open: nothing");
        same(rules.chosenPaths(answer({ paths: ["/a"], error: "x" })), [], "an error: nothing");
        same(rules.chosenPaths(answer({ paths: ["/home/u/a.txt", "relative", "file:///etc/passwd", "/x/../y", "/home/u/a.txt", 7] })), ["/home/u/a.txt"],
             "only absolute plain paths, once: no URL, no relative path, no \"..\"");
        assertEqual(rules.chosenPaths(answer({ paths: Array.from({ length: 40 }, (_, i) => "/f/" + i) })).length, rules.maxFiles, "at most maxFiles");
        same(rules.chosenPaths(null), [], "no answer: nothing");
        assertEqual(rules.chosenFolder(answer({ paths: ["/home/u/Received/"] })), "/home/u/Received", "a folder, without the trailing \"/\"");
        assertEqual(rules.chosenFolder(answer({ paths: ["/home/u/Received"], cancelled: true })), "", "… closed: none");
        assertEqual(rules.chosenFolder(answer({ paths: ["/a", "/b"] })), "", "… two: none");
        assertEqual(rules.chosenFolder(answer({ paths: ["/a/../b"] })), "", "… not a usable folder: none");
    }

    function folderSettingNotes() {
        same([rules.folderSettingNote("", "/home/u/Downloads"), rules.folderSettingNote("/srv/in", "/srv/in"), rules.folderSettingNote(undefined, "/x")], ["", "", ""],
             "a folder setting empty (the default) or usable: no note, nothing held");
        same(rules.folderSettingNote("srv/in", "/home/u/Downloads/"), "Save to: not an absolute path — saving to Downloads",
             "not absolute (a settings row, a profile): said, with the folder used instead");
        same([rules.folderSettingNote("/a/../b", "/home/u/Downloads"), rules.folderSettingNote("/a\nb", "/"), rules.folderSettingNote("x", "")],
             ["Save to: \".\" or \"..\" in the path — saving to Downloads", "Save to: not a usable path — saving to /", "Save to: not an absolute path"],
             "… each problem; the root; no folder known");
        same(rules.folderSettingNote("x", "/srv/<b>in"), "Save to: not an absolute path — saving to <b>in", "… the folder's name as plain text");
    }

    function popupRows() {
        const choice = { p1: ["/home/u/report.pdf"] };
        same(rules.popupRow({}, null, "p1"), null, "nothing chosen, nothing sent: no row");
        const picked = rules.popupRow(choice, null, "p1");
        same([picked.choice.label, picked.choice.canSend, picked.choice.canDrop, picked.state], ["report.pdf", true, true, null], "one file picked: its name, Send and \"×\"; no send line");
        same(rules.popupRow(choice, null, "p2"), null, "… only under its own device");
        const several = rules.popupRow({ p1: ["/a/one.txt", "/b/<two>.txt"] }, null, "p1");
        same([several.choice.label, several.choice.names], ["2 files", "one.txt, <two>.txt"], "several: \"2 files\", the names for the tooltip");
        same([picked.choice.opensFiles, several.choice.opensFiles], [false, true], "… \"2 files\" opens the files panel; one file's name does not");
        same([rules.popupFilesOpen(true, { p1: ["/a"] }), rules.popupFilesOpen(false, { p1: ["/a"] }), rules.popupFilesOpen(true, {}),
              rules.popupFilesOpen(true, { p1: [] }), rules.popupFilesOpen(true, null)], [true, false, false, false, false],
             "the files panel for the files picked: opened, while some device has files picked");

        // `device`: TaildropTransferRules.popupDevice's reading of the popup's sends to it
        const file = (name, changes) => Object.assign({ path: "/f/" + name, name: name, ok: true, size: 1000, sent: 0, outcome: "sending", problem: "" }, changes);
        const stall = { key: "send-1/0", name: "a", text: "No progress for 3 min",
                        offers: [{ action: "cancel", label: "×", available: true, tooltip: "Cancel this file", confirm: true, confirmLabel: "Cancel?" }] };
        const waiting = { key: "send-2/0", name: "b", text: "Queued", offers: [{ action: "now", label: "Send now", available: true, tooltip: "", confirm: false, confirmLabel: "" }] };
        const cancelAll = { action: "cancel", label: "Cancel all", available: true, tooltip: "Cancel all files", confirm: true, confirmLabel: "Cancel all?", ids: ["send-2", "send-1"] };
        const sending = { targetId: "p1", state: "sending", message: "", known: true, files: [file("a", { sent: 500 }), file("b", { size: 3000 })],
                          cancelIds: ["send-2", "send-1"], clearIds: [], offers: [cancelAll], problem: false, stall: null, waiting: null };
        const running = rules.popupRow(null, sending, "p1").state;
        same([running.kind, running.label, running.nameLine, running.fraction, running.text, running.tone], ["sending", "2 files", false, 0.125, "12 %", "normal"],
             "sends run: their bytes over all files (500 of 4000); several files: \"2 files\" on the line with the share");
        same([running.offers, running.cancelIds], [[cancelAll], ["send-2", "send-1"]], "… \"Cancel all\", which asks, stopping every send to the device, the one queued behind too");
        same(running.bar, { kind: "normal", value: 0.125 }, "… the bar: its share, in the normal colour");
        same(rules.popupRow(null, sending, "p1", true).state.offers, [], "… two panels: no button on the device's line (the files panel has it)");
        const one = rules.popupRow(null, Object.assign({}, sending, { files: [file("a", { sent: 500 })] }), "p1").state;
        same([one.label, one.nameLine], ["a", true], "one file: its name alone on its line, the text and \"×\" under it");
        const troubled = rules.popupRow(null, Object.assign({}, sending, { problem: true, stall: stall, waiting: waiting }), "p1").state;
        same([troubled.tone, troubled.bar.kind], ["warning", "warning"], "a problem (a stall, a failed file): the line and the bar in warning");
        same([troubled.stall, troubled.waiting], [stall, waiting], "… one panel: the stalled file's line (its \"×\") and the waiting file's (its \"Send now\")");
        same(troubled.text, "No progress", "… several files, one stalled: the line says why it is in warning, not the share");
        const failing = rules.popupRow(null, Object.assign({}, sending, { problem: true, files: [file("a", { sent: 500 }), file("b", { outcome: "failed" }), file("c", { ok: false, outcome: "refused", problem: "Not readable" })] }), "p1").state;
        same([failing.text, failing.tone], ["2 failed", "warning"], "… files failed or refused by the check: \"2 failed\"");
        same(rules.popupRow(null, Object.assign({}, sending, { problem: true, stall: stall, waiting: waiting }), "p1", true).state.text, "No progress", "… two panels too");
        const alone = rules.popupRow(null, Object.assign({}, sending, { files: [file("a", { sent: 500 })], problem: true, stall: stall }), "p1").state;
        same([alone.label, alone.nameLine, alone.text, alone.tone, alone.stall, alone.offers], ["a", true, "No progress for 3 min", "warning", null, [cancelAll]],
             "one file stalled: the line is that file — its text the stall's, no second line, the line's \"×\"");
        same(rules.popupRow(choice, sending, "p1").choice.label, "report.pdf",
             "a choice made meanwhile shows beside the running send (it queues behind it)");
        same(rules.popupRow(choice, sending, "p1").state.kind, "sending", "… and the send's line stays");
        same(rules.popupRow(null, sending, "p2"), null, "another device's sends: not this row");
        same(rules.popupRow(null, Object.assign({}, sending, { state: "checking" }), "p1").state.text, "Checking…", "the check first: no share yet");
        same(rules.popupRow(null, Object.assign({}, sending, { files: [file("a", { size: 0 })] }), "p1").state.fraction, -1, "no size known: no share");
        same([rules.popupRow(null, Object.assign({}, sending, { known: false }), "p1").state.text, rules.popupRow(null, Object.assign({}, sending, { known: false }), "p1").state.bar],
             ["Sending…", { kind: "normal", value: -1 }], "the progress cannot be read: \"Sending…\", a bar of unknown length");
        same([rules.popupRow(null, Object.assign({}, sending, { state: "checking" }), "p1").state.bar, rules.popupRow(null, Object.assign({}, sending, { files: [file("a", { size: 0 })] }), "p1").state.bar],
             [{ kind: "normal", value: -1 }, { kind: "normal", value: -1 }], "… checking, or no size known: a bar of unknown length");
        const splitTroubled = rules.popupRow(null, Object.assign({}, sending, { problem: true, stall: stall, waiting: waiting }), "p1", true).state;
        same([splitTroubled.stall, splitTroubled.waiting, splitTroubled.tone], [null, null, "warning"],
             "… two panels: the files panel has the lines, not the device's line; the warning stays");
        const failingSend = rules.popupRow(null, Object.assign({}, sending, { problem: true, problemKind: "danger" }), "p1").state;
        same([failingSend.tone, failingSend.bar.kind, failingSend.status], ["danger", "danger", "failed"], "a file failed while it sends: danger, failed");
        same([splitTroubled.status, rules.popupRow(null, sending, "p1").state.status, rules.popupRow(null, Object.assign({}, sending, { state: "checking" }), "p1").state.status],
             ["stalled", "sending", "queued"], "the line's status: stalled, sending, queued while checked");
        same([rules.popupRow(null, sending, "p1").state.wave, splitTroubled.wave, failingSend.wave, rules.popupRow(null, Object.assign({}, sending, { state: "checking" }), "p1").state.wave],
             [true, false, false, false], "the bar waves only while sending: not stalled, failed or checked");

        const clear = { action: "clear", label: "Clear", available: true, tooltip: "", confirm: false, confirmLabel: "", ids: ["send-1"] };
        const ended = (state, changes) => rules.popupRow(null, Object.assign({}, sending, { state: state, cancelIds: [], clearIds: ["send-1"], offers: [clear] }, changes), "p1").state;
        same([ended("done").kind, ended("done").text, ended("done").tone, ended("done").offers], ["result", "Sent", "success", [clear]],
             "sent: said so, Clear clears it");
        same(rules.popupRow(null, Object.assign({}, sending, { state: "done", offers: [clear] }), "p1", true).state.offers, [], "… two panels: no Clear on the line");
        same(ended("done").clearIds, ["send-1"], "… every ended send it shows");
        same(ended("done", { files: [file("a"), file("b", { ok: false, problem: "Folder" })] }).text, "Sent 1 of 2", "… one left out: counted");
        same([ended("failed", { message: "Device can't receive files" }).text, ended("failed").tone], ["Device can't receive files", "danger"], "failed: why, in danger");
        same([ended("done", { files: [file("a"), file("b", { ok: false, problem: "Folder" })] }).tone, ended("done", { files: [file("a"), file("b", { ok: false, problem: "Folder" })] }).bar],
             ["danger", { kind: "danger", value: 1 }], "… one refused: a problem, in danger");
        same(ended("failed", { message: "Nothing to send", files: [file("x", { ok: false, problem: "Not found" })] }).text, "Nothing to send · Not found",
             "… the one file's problem");
        same([ended("cancelled", { message: "Cancelled" }).text, ended("cancelled").tone], ["Cancelled", "muted"], "cancelled");
        same([ended("done").bar, ended("failed").bar, ended("cancelled").bar], [{ kind: "success", value: 1 }, { kind: "danger", value: 1 }, null],
             "the bar at the end: full in the success colour, full in the danger colour, none when cancelled");
        same([ended("done").status, ended("failed").status, ended("cancelled").status], ["done", "failed", "cancelled"], "… the line's status");
        same([ended("done").wave, ended("failed").wave, ended("cancelled").wave], [false, false, false], "… no wave once ended");
        same(ended("done", { stall: stall }).stall, null, "… no stall line once ended");
        const both = rules.popupRow(choice, Object.assign({}, sending, { state: "done", clearIds: ["send-1"] }), "p1");
        same([both.choice.label, both.state.kind], ["report.pdf", "result"], "a new choice beside the last result (Send clears that)");
        same(rules.sendTotals([file("a", { outcome: "sent", sent: 0 }), file("b", { sent: 5000 })]), { sent: 2000, total: 2000, fraction: 1 },
             "totals: a sent file counts whole, no more than its size");
        same(rules.popupRow(choice, null, ""), null, "no device: no row");
        const two = { p1: ["/a/one.txt"], p2: ["/b/two.txt"] };
        same([rules.popupRow(two, null, "p1").choice.label, rules.popupRow(two, null, "p2").choice.label], ["one.txt", "two.txt"], "a choice per device");

        // The devices the popup keeps past its cap
        same(rules.popupKept(two, {}, []), ["p1", "p2"], "kept: devices with files picked");
        same(rules.popupKept({ p1: [] }, { p3: "Another file chooser is open", p4: "" }, []), ["p3"], "… or a note");
        same(rules.popupKept({}, {}, ["p1"]), ["p1"], "… or a send the popup shows (TaildropTransferRules.popupTargets)");
        same(rules.popupKept(null, null, null), [], "… nothing: none");
        same(rules.popupKept(two, {}, ["p2", "p3", ""]), ["p1", "p2", "p3"], "… each once");

        // What the place that asked says about the chooser's answer
        const answer = changes => Object.assign({ paths: [], cancelled: false, blocked: "", error: "" }, changes);
        same(rules.chooserNote(answer({ paths: ["/a"] })), "", "chooser: a choice, nothing to say");
        same(rules.chooserNote(answer({ cancelled: true })), "", "… closed: nothing");
        same(rules.chooserNote(answer({ blocked: "locked" })), "", "… the screen locked: nothing");
        same(rules.chooserNote(answer({ blocked: "busy" })), "Another file chooser is open", "… another open: said");
        same(rules.chooserNote(answer({ error: "could not\n open\u202e it" })), "could not open it", "… an error: plain, one line");
        assertEqual(rules.chooserNote(answer({ error: "x".repeat(500) })).length, 120, "… capped");
        same(rules.chooserNote(null), "", "… no answer: nothing");
        // "Save in…": a lock told apart from a close
        same(rules.saveInChoice(answer({ paths: ["/home/u/Received/"] })), { folder: "/home/u/Received", outcome: "chosen", note: "" }, "save in: a folder chosen");
        same(rules.saveInChoice(answer({ cancelled: true })), { folder: "", outcome: "cancelled", note: "" }, "… closed: nothing saved, nothing to say");
        same(rules.saveInChoice(answer({ cancelled: true, blocked: "locked" })), { folder: "", outcome: "locked", note: "Screen locked, nothing saved" },
             "… the lock closed it: nothing saved, said");
        same(rules.saveInChoice(answer({ blocked: "locked" })), { folder: "", outcome: "locked", note: "Screen locked, nothing saved" }, "… locked, nothing opened: the same");
        same(rules.saveInChoice(answer({ blocked: "busy" })), { folder: "", outcome: "busy", note: "Another file chooser is open" }, "… another open: said");
        same(rules.saveInChoice(answer({ error: "no\ndialog" })), { folder: "", outcome: "error", note: "no dialog" }, "… an error: plain, one line");
        same(rules.saveInChoice(answer({ paths: ["/a", "/b"] })), { folder: "", outcome: "unusable", note: "Folder not usable" }, "… two folders: none usable");
        same(rules.saveInChoice(answer({ paths: ["/a/../b"] })), { folder: "", outcome: "unusable", note: "Folder not usable" }, "… a path with \"..\": not usable");
        same(rules.saveInChoice(null), { folder: "", outcome: "cancelled", note: "" }, "… no answer: as closed");
    }

    // Taildrop on or off on this computer
    function off() {
        const on = rules.offState(true, 3);
        same(on, { summary: "", tone: "normal", panelNote: "", canSend: true, notifyArrivals: true, autoSave: true }, "on: nothing said, everything allowed");
        same(rules.offState(undefined, 0).canSend, true, "… the setting unset: on (the default)");
        const quiet = rules.offState(false, 0);
        same([quiet.summary, quiet.tone, quiet.canSend, quiet.notifyArrivals, quiet.autoSave], ["Off", "muted", false, false, false],
             "off, nothing waiting: no sending, no arrival notifications, no auto-save; muted \"Off\"");
        assertEqual(quiet.panelNote, "Taildrop is off here. Tailscale still accepts files sent to this computer and keeps them in its inbox until saved.",
                    "… the panel says what still happens");
        same(rules.offState(false, 2).summary, "Off · 2 in inbox", "off with files waiting: their count");
        same(rules.offState(false, 1).summary, "Off · 1 in inbox", "… one file");
        same(rules.offState(false, -1).summary, "Off", "… the count unknown (not the operator): \"Off\"");
        same(rules.offState(false, "x").summary, "Off", "… not a number: the same");
    }
}
