import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// The page's "Taildrop" (step 4). Taildrop needs this user to be Tailscale's operator (the
// LocalAPI's write access; nothing of it runs through pkexec): not the operator, the section
// says so and offers becoming it. The operator sends files (the shell's file chooser, pasted
// absolute paths, or dropped here — the last two work without the dialog) to the devices
// picked among those that can receive (one transfer each), and saves received files into a
// folder. Anyone sees that files arrived. Sends and saves are one list of transfers: a
// transfer's title with Cancel or Clear, then a row per file with its bar, its text, Skip and
// "Send now" / "Fetch now". Everything it does is TaildropClient's; every decision
// TaildropTransferRules'.
ColumnLayout {
    id: root

    property var client: null
    // Kept for the page's interface: Taildrop never asks for a password
    property string need: ""

    readonly property var taildrop: client?.taildrop ?? null
    readonly property bool _connected: client?.view?.phase === "running"
    readonly property bool _operator: taildrop?.isOperator ?? false
    readonly property bool _free: client !== null && !client.busy
    // The transfers this page shows (running, or ended and not cleared by its Clear; the popup
    // clears its own), newest first: a title line per transfer, then a row per file. The
    // Repeater's model is their keys ("<transfer id>" for a title, "<transfer id>/<index>" for
    // a file: TaildropTransferRules.fileKey); each delegate looks its item up by key, so a row
    // keeps its identity while the list changes around it
    readonly property var _shown: (taildrop?.transfers ?? []).filter(transfer => TaildropTransferRules.shownIn(transfer, "page"))
    readonly property var _byKey: {
        const map = {};
        for (const transfer of _shown) {
            map[transfer.id] = { transfer: transfer, index: -1 };
            transfer.files.forEach((file, index) => map[TaildropTransferRules.fileKey(transfer.id, index)] = { transfer: transfer, index: index });
        }
        return map;
    }
    readonly property var _keys: {
        const keys = [];
        for (const transfer of _shown)
            keys.push(transfer.id, ...transfer.files.map((file, index) => TaildropTransferRules.fileKey(transfer.id, index)));
        return keys;
    }
    // The files still coming from peers into Tailscale's inbox, by name (each name once)
    readonly property var _incomingByName: {
        const map = {};
        for (const item of taildrop?.incoming ?? [])
            if (!Object.prototype.hasOwnProperty.call(map, String(item.name)))
                map[String(item.name)] = item;
        return map;
    }
    // The devices that can receive, by id, and their ids in order (the pills' model)
    readonly property var _targetsById: {
        const map = {};
        for (const target of taildrop?.targets ?? [])
            map[String(target.id)] = target;
        return map;
    }
    readonly property var _targetIds: (taildrop?.targets ?? []).map(target => String(target.id)).filter((id, index, all) => all.indexOf(id) === index)
    // Send's label and the devices it sends to: one decision (TaildropTransferRules.sendButton)
    readonly property var _sendButton: taildrop?.sendButton ?? TaildropTransferRules.sendButton([], [], 0)
    // What fileOffers is asked with: the transfers past their check, the clock, the limits
    readonly property var _ready: (taildrop?.transfers ?? []).filter(transfer => transfer.checking !== true)
    readonly property var _offerOptions: ({ now: taildrop?.now ?? 0, stallMs: taildrop?.stallMs, maxParallel: taildrop?.maxParallel,
                                            progressKnown: taildrop?.progressKnown })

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

    // A file's row (TaildropTransferRules.fileRow or incomingRow): its name, its text, its
    // buttons (each label with its action: fileOffers), then its bar
    component FileRow: ColumnLayout {
        id: _fileRow
        property var row: null
        property var offers: []
        // Its key in root._byKey; "" for a file still coming in (no buttons)
        property string fileKey: ""
        Layout.fillWidth: true
        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Line {
                objectName: "taildropFileName"
                elide: Text.ElideMiddle
                wrapMode: Text.NoWrap
                text: _fileRow.row?.name ?? ""
                color: Api.theme.textPrimary
            }
            Line {
                objectName: "taildropFileState"
                Layout.fillWidth: false
                Layout.maximumWidth: root.width * 0.5
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
                text: _fileRow.row?.text ?? ""
                color: _fileRow.row?.bar?.kind === "danger" ? Api.theme.warning
                    : _fileRow.row?.bar?.kind === "success" ? Api.theme.success
                    : _fileRow.row?.bar === null ? Api.theme.textMuted : Api.theme.textSecondary
            }
            Repeater {
                model: ScriptModel {
                    values: _fileRow.offers.map(offer => offer.action)
                }
                SmallButton {
                    required property string modelData
                    objectName: modelData === "skip" ? "taildropSkip" : "taildropNow"
                    size: "xs"
                    label: _fileRow.offers.find(offer => offer.action === modelData)?.label ?? ""
                    onClicked: {
                        const place = TaildropTransferRules.parseKey(_fileRow.fileKey);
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
        ProgressBar {
            objectName: "taildropFileBar"
            visible: _fileRow.row?.bar != null
            Layout.fillWidth: true
            kind: _fileRow.row?.bar?.kind ?? "normal"
            value: _fileRow.row?.bar?.value ?? 0
        }
    }

    // A transfer's title line, or one of its files' rows, by its key in root._byKey
    component TransferItem: ColumnLayout {
        id: _item
        required property string modelData
        readonly property var entry: root._byKey[modelData] ?? null
        readonly property var transfer: entry?.transfer ?? null
        readonly property var file: entry !== null && entry.index >= 0 ? entry.transfer.files[entry.index] ?? null : null
        readonly property bool isTitle: transfer !== null && file === null
        // Cancel while running, Clear once ended (TaildropTransferRules.transferOffers)
        readonly property var transferOffers: isTitle ? TaildropTransferRules.transferOffers(transfer) : []
        objectName: "taildropTransferItem"
        Layout.fillWidth: true
        Layout.topMargin: isTitle ? 4 : 0
        spacing: 0

        RowLayout {
            visible: _item.isTitle
            Layout.fillWidth: true
            spacing: 6
            Line {
                objectName: "taildropTransferTitle"
                elide: Text.ElideMiddle
                wrapMode: Text.NoWrap
                text: _item.isTitle ? TaildropTransferRules.transferTitle(_item.transfer) : ""
                color: Api.theme.textPrimary
                font.bold: true
            }
            Line {
                objectName: "taildropTransferState"
                visible: text !== ""
                Layout.fillWidth: false
                Layout.maximumWidth: root.width * 0.5
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
                text: _item.isTitle ? TaildropTransferRules.transferText(_item.transfer) : ""
                color: TaildropTransferRules.transferState(_item.transfer) === "failed" ? Api.theme.warning : Api.theme.textMuted
            }
            Repeater {
                model: ScriptModel {
                    values: _item.transferOffers.map(offer => offer.action)
                }
                SmallButton {
                    required property string modelData
                    objectName: modelData === "cancel" ? "taildropTransferCancel" : "taildropTransferClear"
                    size: "xs"
                    label: _item.transferOffers.find(offer => offer.action === modelData)?.label ?? ""
                    onClicked: {
                        if (modelData === "cancel")
                            root.taildrop.cancelTransfer(_item.transfer.id);
                        else
                            root.taildrop.dismissTransfer(_item.transfer.id, "page");
                    }
                }
            }
        }
        FileRow {
            visible: _item.file !== null
            fileKey: _item.modelData
            row: _item.file !== null ? TaildropTransferRules.fileRow(_item.transfer, _item.file, root.taildrop?.now ?? 0, root.taildrop?.stallMs, root.taildrop?.progressKnown) : null
            offers: _item.file !== null ? TaildropTransferRules.fileOffers(root._ready, _item.modelData, root._offerOptions) : []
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
        // The model is the devices' ids (strings); each pill looks its device up by id, so a
        // pill keeps its device while the list is read again
        Repeater {
            model: ScriptModel {
                values: root._targetIds
            }
            Pill {
                required property string modelData
                readonly property var device: root._targetsById[modelData] ?? null
                objectName: "taildropTarget"
                size: "s"
                label: device === null ? "" : device.name + (device.note !== "" ? " · " + device.note : "")
                // A toggle: several devices may be picked, one transfer each
                picked: root._sendButton.targetIds.includes(modelData)
                enabled: device?.available === true
                opacity: enabled ? 1 : 0.5
                onClicked: root.taildrop.toggleTarget(modelData)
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
    }
    Line {
        objectName: "taildropSendError"
        visible: text !== "" && root._operator
        text: root.taildrop?.sendError ?? ""
        color: Api.theme.warning
    }

    // ── Receive ──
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
    Notice {
        visible: text !== ""
        text: root.taildrop?.saveError ?? ""
    }

    // ── Transfers: the files still coming in (rows without buttons), then sends and saves ──
    Repeater {
        model: ScriptModel {
            values: Object.keys(root._incomingByName)
        }
        FileRow {
            required property string modelData
            objectName: "taildropIncoming"
            row: TaildropTransferRules.incomingRow(root._incomingByName[modelData] ?? null)
        }
    }
    Repeater {
        model: ScriptModel {
            values: root._keys
        }
        TransferItem {}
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
