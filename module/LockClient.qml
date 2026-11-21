import QtQuick
import Quickshell
import qs.api

// Tailnet lock's live side (delivery step 5): status only. `tailscale lock status --json` (any
// user may) is read once Tailscale runs and when this computer's key changes while it runs, when the
// page shows it, and after the computer slept — never on a clock. A read that fails (no answer
// in time, an answer that cannot be read) is retried with a backoff (lockRetryMinMs, doubling to
// lockRetryMaxMs) while Tailscale runs. The status is unknown (null) until a read under the
// current node key answers: a key change or an account switch drops the one read before
// (LockRules.keepsStatus), and an answer to a read started under another key is not taken.
// While not connected the value read last stays for the page. Nothing here changes the lock.
QtObject {
    id: root

    property var client: null

    readonly property bool running: client !== null && client.running && client.cli === "present"
    // LockRules.parse's, null: not read
    property var lock: null
    property bool reading: false
    property bool _again: false
    property int reads: 0
    readonly property var attention: LockRules.attention(lock)
    // What triggers a read: Tailscale becoming Running, or this computer's node key changing
    // while it runs. The status matters only while connected (the entry's attention is shown
    // only then, TailscaleClient.entry), so nothing is read while stopped, logged out or
    // starting.
    readonly property string _trigger: running && client.status?.backendState === "Running" ? "running|" + (client.status?.self?.key ?? "") : ""

    // Read once the state has settled: a connect, a reconnect or an account switch brings a
    // burst of reads and state changes, and a debounce makes them one lock read, after the
    // burst (lockSettleMs; the page reads at once when shown, resume reads at once). The
    // attention it may raise is about something lasting (this device not signed), so a few
    // seconds' delay costs nothing.
    property int lockSettleMs: 8000
    // The trigger the status was read under
    property string _readUnder: ""
    on_TriggerChanged: {
        // A retry belongs to the trigger before: the new one starts its own count after the settle
        _stopRetry();
        if (!LockRules.keepsStatus(_readUnder, _trigger))
            lock = null;
        if (_trigger !== "")
            _settle.restart();
        else
            _settle.stop();
    }
    readonly property Timer _settle: Timer {
        interval: root.lockSettleMs
        onTriggered: root.read()
    }

    property int lockRetryMinMs: 2000
    property int lockRetryMaxMs: 60000
    // Failed reads in a row
    property int _failures: 0
    readonly property Timer _retry: Timer {
        onTriggered: root.read()
    }
    function _stopRetry() {
        _retry.stop();
        _failures = 0;
    }

    function read() {
        if (!running)
            return false;
        if (reading) {
            _again = true;
            return false;
        }
        reading = true;
        const startedUnder = _trigger;
        // Not answered when the client stopped meanwhile (its _life below resets `reading`)
        client._run(client._tailscaleArgv({ argv: ["tailscale", "lock", "status", "--json"] }), client._limitMs("read"), result => {
            reading = false;
            const parsed = result.ok ? LockRules.parse(result.stdout) : null;
            if (startedUnder !== _trigger) {
                // Late: about the key before (the settle's read, or _again, reads for this one)
            } else if (parsed?.ok === true) {
                _readUnder = startedUnder;
                lock = parsed;
                _retry.stop();
                _failures = 0;
                client._logOutcome("lock status --json", true, "");
            } else {
                client._logOutcome("lock status --json", false, result.ok ? "an answer that could not be read" : TailscaleRules.runError(result).message);
                // Only while it still matters (a read asked for while stopped is not retried)
                if (_trigger !== "") {
                    _retry.interval = LockRules.retryMs(_failures, lockRetryMinMs, lockRetryMaxMs);
                    _failures++;
                    _retry.restart();
                }
            }
            // Counted once the answer is in: what it left shows with the count
            reads++;
            if (_again) {
                _again = false;
                Qt.callLater(read);
            }
        });
        return true;
    }

    readonly property Connections _life: Connections {
        target: root.client
        function onRunningChanged() {
            if (!root.client.running) {
                root.lock = null;
                root.reading = false;
                root._again = false;
                root._stopRetry();
            }
        }
    }
}
