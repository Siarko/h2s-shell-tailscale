import QtQuick
import qs.api

// A handle for a suite's own TailscaleClient (the module's main gets the real one), one per
// scenario. Running as administrator is the module's real handle's (Api.moduleAt):
// `privileged.start` goes to the shell's one queue and its stand-in pkexec, with the
// scenario's stand-in state in the environment the client hands over (module API 1.14, module
// test mode only); each call is recorded on the way (`calls`). What the shell's handle cannot
// vary per scenario is the scenario's own:
//   - `programs` are the stand-ins of this directory (the manifest's testPrograms), as the
//     shell hands them over in module test mode — or what a scenario says (programsIn: one
//     left out, an untrusted one, none yet); `installed` is what the next recheckPrograms()
//     finds (a program installed meanwhile);
//   - `privilegedAvailable` false: as if the shell had no way to run as administrator;
//   - `dataDirectory`: the scenario's own folder ("" none); `log` keeps module.log's one line per
//     key for the scenario alone, writes through the shell's handle, records each line (`logged`);
//   - `openSettings` only counts (`settingsOpened`); `chooseFiles` is the shell's handle's;
//   - `value` reads the scenario's `settings`, `setValue` writes them.
QtObject {
    id: root

    // The stand-ins (tests/stand-in) by absolute path
    readonly property string standIns: String(Qt.resolvedUrl("stand-in")).replace(/^file:\/\//, "").replace(/\/+$/, "")
    // The module's handle, as the shell made it
    readonly property var shellHandle: Api.moduleAt(Qt.resolvedUrl("."))

    // The programs as the module names them (module.json's optionalPrograms), each the
    // stand-in of that name — trusted, as the shell's test mode hands them over. options:
    // { without: a name left out (path ""), untrusted: a name judged untrusted, missing: true
    // (none found) }
    function programsIn(options) {
        const names = ["tailscale", "timeout", "curl", "systemctl", "openssl", "pkexec"];
        const result = {};
        for (const name of names) {
            const absent = options?.missing === true || options?.without === name;
            const untrusted = options?.untrusted === name;
            result[name] = Object.freeze({ path: absent ? "" : standIns + "/" + name, trusted: !absent && !untrusted,
                                           reason: absent ? "not found" : untrusted ? "others than root can change " + standIns + "/" + name : "test stand-in" });
        }
        return Object.freeze(result);
    }

    property var programs: programsIn({})
    property bool programsReady: true
    // What the next recheckPrograms() finds (null: the same as now)
    property var installed: null
    property int rechecks: 0

    function recheckPrograms() {
        rechecks++;
        if (installed !== null) {
            programs = installed;
            installed = null;
        }
    }

    signal resumed()
    readonly property var store: null
    // A notification goes through the shell's handle (in module test mode it is recorded:
    // ModuleTestKit.notified); a progress notification's handle is handed back. Each call is
    // kept too ({ summary, options }): the kit presses a progress notification's actions only,
    // so a scenario presses an arrival notification's through its options' onTriggered
    property var notifyCalls: []
    function notify(summary, options) {
        notifyCalls = notifyCalls.concat([{ summary: String(summary), options: options ?? {} }]);
        return root.shellHandle?.notify(summary, options) ?? null;
    }
    // The module's data directory as a scenario gives it ("": none)
    property string dataDirectory: ""

    // module.log as the shell's handle has it (module API 1.12): with a key, a line only when
    // its level or text differs from the last written under that key. Kept here per scenario
    // (the shell's handle keeps a bounded number of keys for the whole module, and scenarios
    // run side by side), then written through the shell's handle without a key; every line
    // written is recorded ({ level, text, key })
    property var _lastLogged: ({})
    property var logged: []
    function log(level, text, key) {
        const memo = String(level) + ":" + String(text);
        const named = key !== undefined && key !== null && String(key) !== "";
        if (named && _lastLogged[String(key)] === memo)
            return false;
        const written = root.shellHandle?.log(level, text) === true;
        if (!written)
            return false;
        if (named)
            _lastLogged[String(key)] = memo;
        logged = logged.concat([{ level: String(level), text: String(text), key: named ? String(key) : "" }]);
        return true;
    }
    // The module's settings as the scenario sets them, by short key ({ taildropNotifications:
    // "brief" }); one not set: undefined
    property var settings: ({})
    function value(key) {
        return settings[String(key)];
    }
    // Written as the shell's setValue would (→ "" when written)
    function setValue(key, newValue) {
        settings = Object.assign({}, settings, { [String(key)]: newValue });
        return "";
    }
    // The bar widget's presets (module API 1.3): none set, the manifest's defaults apply
    function presetValue(type, preset, key) {
        return undefined;
    }

    // The shell's file chooser (module API 1.17) through the shell's handle: in module test
    // mode no dialog opens, the suite answers (ModuleTestKit.answerChooser / cancelChooser).
    // One chooser for the whole shell: only one scenario at a time may ask
    function chooseFiles(options, done) {
        return root.shellHandle.chooseFiles(options, done);
    }
    // The settings window: never opened by a scenario, only counted
    property int settingsOpened: 0
    function openSettings(page) {
        settingsOpened++;
    }

    property bool privilegedAvailable: true
    property string privilegedUnavailableReason: ""

    readonly property QtObject privileged: QtObject {
        readonly property bool available: root.privilegedAvailable && root.shellHandle?.privileged.available === true
        readonly property string unavailableReason: !root.privilegedAvailable ? root.privilegedUnavailableReason
                                                    : String(root.shellHandle?.privileged.unavailableReason ?? "no module handle")
        // What polkit keeps: the shell's handle's (ModuleTestKit.setRemembered sets it)
        readonly property var remembered: root.shellHandle?.privileged.remembered ?? null
        // Every start(): { argv, what, timeoutMs } (copies)
        property var calls: []

        function start(argv, options) {
            calls = calls.concat([{ argv: Array.from(argv ?? []).map(word => String(word)), what: String(options?.what ?? ""),
                                    timeoutMs: options?.timeoutMs ?? 0 }]);
            return root.shellHandle.privileged.start(argv, options);
        }
    }
}
