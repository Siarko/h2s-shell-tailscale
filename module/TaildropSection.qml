import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// The page's "Taildrop" (step 4). Taildrop needs this user to be Tailscale's operator (the
// LocalAPI's write access; nothing of it runs through pkexec): not the operator, the section
// says so and offers becoming it. The operator sends files (the shell's file chooser, pasted
// absolute paths, or dropped here — the last two work without the dialog) to a device that can receive,
// with per-file progress, Cancel and results; and saves received files into a folder. Anyone
// sees that files arrived. Everything it does is TaildropClient's.
ColumnLayout {
    id: root

    property var client: null
    // Kept for the page's interface: Taildrop never asks for a password
    property string need: ""

    readonly property var taildrop: client?.taildrop ?? null
    readonly property bool _connected: client?.view?.phase === "running"
    readonly property bool _operator: taildrop?.isOperator ?? false
    readonly property bool _free: client !== null && !client.busy
    // The sends this page shows (running, or ended and not cleared by its Clear; the popup
    // clears its own), newest first: a line per send, then a row per file. The Repeater's
    // model is their keys ("<transfer id>" for a send's line, "<transfer id>/<index>" for a
    // file's row: TaildropTransferRules.fileKey); each delegate looks its item up by key
    readonly property var _sends: (taildrop?.transfers ?? []).filter(transfer => transfer.kind === "send" && TaildropTransferRules.shownIn(transfer, "page"))
    // The saves running now, the same way, under the received files (their results are the
    // lines under Save)
    readonly property var _saves: (taildrop?.transfers ?? []).filter(transfer => transfer.kind === "save" && TaildropTransferRules.transferState(transfer) === "running")
    readonly property var _byKey: {
        const map = {};
        for (const transfer of _sends.concat(_saves)) {
            map[transfer.id] = { transfer: transfer, index: -1 };
            transfer.files.forEach((file, index) => map[TaildropTransferRules.fileKey(transfer.id, index)] = { transfer: transfer, index: index });
        }
        return map;
    }
    function _keysOf(list) {
        const keys = [];
        for (const transfer of list)
            keys.push(transfer.id, ...transfer.files.map((file, index) => TaildropTransferRules.fileKey(transfer.id, index)));
        return keys;
    }
    readonly property var _keys: _keysOf(_sends)
    readonly property var _saveKeys: _keysOf(_saves)
    readonly property bool _pageRunning: _sends.some(transfer => transfer.origin === "page" && (transfer.checking === true || TaildropTransferRules.transferState(transfer) === "running"))
    readonly property var _sendButton: TaildropTransferRules.sendButton(taildrop?.target ?? null, taildrop?.chosen.length ?? 0)
    readonly property bool _anyEnded: _sends.some(transfer => transfer.checking !== true && TaildropTransferRules.transferState(transfer) !== "running")

    visible: taildrop !== null && client.cli === "present"
    Layout.fillWidth: true
    spacing: 4

    component Line: Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    // A transfer's line, or one of its files' rows, by its key in root._byKey
    component TransferItem: ColumnLayout {
        id: _sendItem
        required property string modelData
        readonly property var entry: root._byKey[modelData] ?? null
        readonly property var transfer: entry?.transfer ?? null
        readonly property var file: entry !== null && entry.index >= 0 ? entry.transfer.files[entry.index] ?? null : null
        // A send's line; a save's title ("Saving 2 files")
        readonly property var line: transfer === null || file !== null ? null
            : transfer.kind === "save" ? { text: TaildropTransferRules.transferTitle(transfer), tone: "normal" } : TaildropTransferRules.sendLine(transfer)
        readonly property var row: file !== null ? TaildropTransferRules.fileRow(transfer, file, root.taildrop?.now ?? 0, root.taildrop?.stallMs, root.taildrop?.progressKnown) : null
        // Skip and "Send now" / "Fetch now", each label with its action
        readonly property var offers: file !== null
            ? TaildropTransferRules.fileOffers((root.taildrop?.transfers ?? []).filter(item => item.checking !== true), modelData,
                                               { now: root.taildrop?.now ?? 0, stallMs: root.taildrop?.stallMs, maxParallel: root.taildrop?.maxParallel,
                                                 progressKnown: root.taildrop?.progressKnown })
            : []
        Layout.fillWidth: true
        spacing: 0

        // A send's line: "Sending to laptop…", "Sent to laptop", why it stopped; "Saving 2 files"
        Line {
            objectName: "taildropSendState"
            visible: _sendItem.line !== null && text !== "" && root._operator
            text: _sendItem.line?.text ?? ""
            color: _sendItem.line?.tone === "warning" ? Api.theme.warning : _sendItem.line?.tone === "muted" ? Api.theme.textMuted
                : _sendItem.line?.tone === "success" ? Api.theme.success : Api.theme.textSecondary
        }
        // A file's row: its name, its percent, the stall line or how it ended, its buttons
        RowLayout {
            visible: _sendItem.row !== null
            Layout.fillWidth: true
            spacing: 6
            Line {
                objectName: "taildropSendFile"
                elide: Text.ElideMiddle
                wrapMode: Text.NoWrap
                text: _sendItem.row?.name ?? ""
                color: Api.theme.textPrimary
            }
            Line {
                objectName: "taildropSendFileState"
                Layout.fillWidth: false
                wrapMode: Text.NoWrap
                text: _sendItem.row?.text ?? ""
                color: _sendItem.row?.bar?.kind === "danger" ? Api.theme.warning
                    : _sendItem.row?.bar?.kind === "success" ? Api.theme.success : Api.theme.textSecondary
            }
            Repeater {
                model: ScriptModel {
                    values: _sendItem.offers.map(offer => offer.action)
                }
                SmallButton {
                    required property string modelData
                    objectName: modelData === "skip" ? "taildropSkip" : "taildropNow"
                    size: "xs"
                    label: _sendItem.offers.find(offer => offer.action === modelData)?.label ?? ""
                    onClicked: {
                        const place = TaildropTransferRules.parseKey(_sendItem.modelData);
                        if (place === null)
                            return;
                        if (modelData === "skip")
                            root.taildrop.skipFile(place.transferId, place.index);
                        else
                            root.taildrop.nowFile(place.transferId, place.index);
                    }
                }
            }
        }
    }

    SectionTitle {
        text: "Taildrop"
    }
    Line {
        visible: !root._connected
        text: "Works while connected"
        color: Api.theme.textMuted
    }

    // ── Not the operator: one line, one button ──
    Line {
        objectName: "taildropNeedsOperator"
        visible: !root._operator
        text: "Sending and saving files needs the operator"
        color: Api.theme.textMuted
    }
    RowLayout {
        visible: !root._operator
        spacing: 8
        PrivilegedMark {
            need: "auth"
        }
        SmallButton {
            objectName: "taildropBecomeOperator"
            label: "Let this user manage Tailscale without a password"
            available: root._free && (root.client?.userName ?? "") !== ""
            onClicked: root.client.becomeOperator()
        }
    }

    // ── Send ──
    Line {
        visible: root._connected && root._operator && (root.taildrop?.targets.length ?? 0) === 0
        text: "No device can receive files"
        color: Api.theme.textMuted
    }
    Flow {
        objectName: "taildropTargets"
        visible: root._connected && root._operator && (root.taildrop?.targets.length ?? 0) > 0
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: ScriptModel {
                values: root.taildrop?.targets ?? []
                objectProp: "id"
            }
            Pill {
                required property var modelData
                objectName: "taildropTarget"
                size: "s"
                label: modelData.name + (modelData.note !== "" ? " · " + modelData.note : "")
                picked: root.taildrop?.targetId === modelData.id
                enabled: modelData.available
                opacity: modelData.available ? 1 : 0.5
                onClicked: root.taildrop.targetId = modelData.id
            }
        }
    }

    // The files: the chooser, pasted paths, or dropped here
    DropArea {
        id: _drop
        visible: root._connected && root._operator
        Layout.fillWidth: true
        implicitHeight: _files.implicitHeight
        onDropped: drop => {
            if (drop.hasUrls) {
                root.taildrop.addPaths(drop.urls.map(url => String(url)));
                drop.acceptProposedAction();
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Api.theme.row.radius
            color: _drop.containsDrag ? Api.theme.surface : "transparent"
            border.width: _drop.containsDrag ? Api.theme.border.width : 0
            border.color: Api.theme.accent
        }

        ColumnLayout {
            id: _files
            width: parent.width
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                SmallButton {
                    objectName: "taildropChooseFiles"
                    label: "Choose files…"
                    onClicked: root.taildrop.chooseFor("")
                }
                InputField {
                    id: _pathField
                    objectName: "taildropPathField"
                    Layout.fillWidth: true
                    placeholder: "Paste paths or drop files"
                    onAccepted: {
                        if (root.taildrop.addPaths(text) > 0)
                            text = "";
                    }
                }
                SmallButton {
                    label: "Add"
                    available: _pathField.text.trim() !== ""
                    onClicked: {
                        if (root.taildrop.addPaths(_pathField.text) > 0)
                            _pathField.text = "";
                    }
                }
            }
            Repeater {
                model: ScriptModel {
                    values: (root.taildrop?.inputProblems ?? []).map((item, index) => ({ key: index + "\n" + item.text + "\n" + item.problem, text: item.text, problem: item.problem }))
                    objectProp: "key"
                }
                Notice {
                    required property var modelData
                    objectName: "taildropInputProblem"
                    text: [modelData.text, modelData.problem].filter(part => part !== "").join(" · ")
                }
            }
            Repeater {
                model: ScriptModel {
                    values: (root.taildrop?.chosen ?? []).map(path => ({ path: path }))
                    objectProp: "path"
                }
                RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 6
                    Line {
                        objectName: "taildropChosen"
                        elide: Text.ElideMiddle
                        wrapMode: Text.NoWrap
                        text: modelData.path
                        color: Api.theme.textPrimary
                    }
                    SmallButton {
                        label: "×"
                        tooltip: "Remove"
                        onClicked: root.taildrop.removePath(modelData.path)
                    }
                }
            }
        }
    }
    RowLayout {
        visible: root._connected && root._operator
        spacing: 8
        SmallButton {
            objectName: "taildropSend"
            label: root._sendButton.label
            available: root._sendButton.available
            onClicked: root.taildrop.sendFiles()
        }
        SmallButton {
            objectName: "taildropCancel"
            visible: root._pageRunning
            label: "Cancel"
            onClicked: root.taildrop.cancelSend("page")
        }
        SmallButton {
            objectName: "taildropClear"
            visible: root._anyEnded
            label: "Clear"
            onClicked: root.taildrop.dismissSend("page")
        }
    }
    Line {
        objectName: "taildropSendError"
        visible: text !== "" && root._operator
        text: root.taildrop?.sendError ?? ""
        color: Api.theme.warning
    }
    Repeater {
        model: ScriptModel {
            values: root._keys
        }
        TransferItem {}
    }

    // ── Receive ──
    Line {
        objectName: "taildropIncoming"
        visible: (root.taildrop?.incoming.length ?? 0) > 0
        text: "Receiving " + (root.taildrop?.incoming ?? []).map(item => item.name + (item.size > 0 ? " " + TaildropRules.percent(item.received, item.size) + " %" : "")).join(", ")
    }
    Line {
        objectName: "taildropWaiting"
        visible: text !== ""
        text: {
            const count = root.taildrop?.waitingCount ?? -1;
            if (count > 0)
                return (count === 1 ? "1 file waiting · " : count + " files waiting · ") + root.taildrop.waiting.map(file => file.shown).join(", ");
            return count < 0 && root.taildrop?.busWaiting ? "Files waiting" : "";
        }
        color: Api.theme.textPrimary
    }
    RowLayout {
        visible: root._operator
        Layout.fillWidth: true
        spacing: 6
        SmallButton {
            objectName: "taildropSave"
            label: "Save"
            available: TaildropTransferRules.saveOffer(root.taildrop?.waitingCount ?? 0, root.client?.operation ?? "").available
            onClicked: root.taildrop.save("user")
        }
        SmallButton {
            objectName: "taildropOpenFolder"
            label: "Open folder"
            available: (root.taildrop?.folder ?? "") !== ""
            onClicked: root.taildrop.openFolder()
        }
    }
    Repeater {
        model: ScriptModel {
            values: root._saveKeys
        }
        TransferItem {}
    }
    Notice {
        visible: text !== ""
        text: root.taildrop?.saveError ?? ""
    }
    Repeater {
        model: ScriptModel {
            values: (root.taildrop?.saved ?? []).map((item, index) => Object.assign({ key: index + "\n" + item.name + "\n" + item.savedAs + "\n" + item.outcome }, item))
            objectProp: "key"
        }
        Line {
            required property var modelData
            objectName: "taildropSaved"
            text: modelData.outcome === "saved" ? "Saved " + modelData.savedAs + (modelData.savedAs !== modelData.name ? " · sent as " + modelData.name : "")
                : (modelData.outcome === "left" ? "Left waiting " : "Not saved ") + modelData.name + " · " + modelData.reason
            color: modelData.outcome === "saved" ? Api.theme.textSecondary : Api.theme.warning
        }
    }

    // ── Where and how (the operator's) ──
    RowLayout {
        visible: root._operator
        Layout.fillWidth: true
        spacing: 6
        Line {
            Layout.fillWidth: false
            wrapMode: Text.NoWrap
            text: "Save to"
        }
        Line {
            objectName: "taildropFolder"
            elide: Text.ElideMiddle
            wrapMode: Text.NoWrap
            text: (root.taildrop?.folder ?? "") || "No folder"
            color: Api.theme.textPrimary
        }
        SmallButton {
            objectName: "taildropChooseFolder"
            label: "Choose…"
            onClicked: root.taildrop.chooseFolder()
        }
        SmallButton {
            visible: !(root.taildrop?.folderIsDefault ?? true)
            label: "Default"
            onClicked: root.taildrop.resetFolder()
        }
    }
    Notice {
        objectName: "taildropFolderNote"
        visible: root._operator && text !== ""
        text: root.taildrop?.folderNote ?? ""
    }
    RowLayout {
        visible: root._operator
        Layout.fillWidth: true
        spacing: 6
        Line {
            Layout.fillWidth: false
            wrapMode: Text.NoWrap
            text: "If the name is taken"
        }
        Dropdown {
            objectName: "taildropConflict"
            Layout.preferredWidth: 160
            options: TaildropRules.conflictPolicies.map(policy => ({ value: policy, label: TaildropRules.conflictLabels[policy] }))
            value: root.taildrop?.conflict ?? TaildropRules.defaultConflict
            onPicked: value => root.taildrop.setConflict(value)
        }
    }
    SwitchRow {
        visible: root._operator
        objectName: "taildropAutoSave"
        label: "Save incoming files automatically"
        hint: ""
        checked: root.taildrop?.autoSave === true
        need: root.taildrop?.canSave ? "" : "no"
        onToggled: root.taildrop?.canSave && root.taildrop.setAutoSave(!checked)
    }
    Line {
        objectName: "taildropAutoKeepsBoth"
        visible: root._operator && root.taildrop?.autoSave === true && root.taildrop?.conflict === "overwrite"
        text: "Auto-save keeps both"
        color: Api.theme.textMuted
    }
}
