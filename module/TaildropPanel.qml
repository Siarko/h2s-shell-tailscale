import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// What the page's "Files…" opens (in a SidePanel, TaildropSection): everything that sends,
// receives and lists files. The send part — the devices that can receive as pills (several
// may be picked, one transfer each), the files (the shell's chooser, pasted absolute paths,
// or dropped here), Send, which turns into the "×" that asks and stops the page's sends while
// they run and nothing is chosen; the receive part — the files waiting in Tailscale's inbox
// with Save and Open folder, the files still coming in under "Receiving"; then Taildrop's one
// file list (TaildropFileList, the page's transfers: the saves first, then the sends to each
// device), as in the popup's files panel. A 1-px rule under each part. Taildrop off on this
// computer: no send part, a note that Tailscale still accepts files and keeps them in its
// inbox (TaildropRules.offState), the receive part and the list as before (saving by hand,
// and the "×" of what still runs). It does not scroll: its holder does. Every action is
// TaildropClient's, every decision the rules'.
ColumnLayout {
    id: root
    objectName: "taildropPanel"

    property var client: null

    readonly property var taildrop: client?.taildrop ?? null
    readonly property bool _connected: client?.view?.phase === "running"
    readonly property bool _operator: taildrop?.isOperator ?? false
    readonly property var _off: taildrop?.off ?? TaildropRules.offState(true, 0)
    readonly property bool _sending: TaildropRules.canAddFiles(_connected, _operator) && _off.canSend
    // The devices that can receive, by id, and their ids in order (the pills' model)
    readonly property var _targetsById: {
        const map = {};
        for (const target of taildrop?.targets ?? [])
            map[String(target.id)] = target;
        return map;
    }
    readonly property var _targetIds: (taildrop?.targets ?? []).map(target => String(target.id)).filter((id, index, all) => all.indexOf(id) === index)
    // Send's label and the devices it sends to, or the "×" that stops the page's sends: one
    // decision (TaildropTransferRules.sendButton)
    readonly property var _sendButton: taildrop?.sendButton ?? TaildropTransferRules.sendButton([], [], 0, [])
    // The input's problems by a key of their own (the Repeater's model is strings)
    readonly property var _problemsByKey: {
        const map = {};
        (taildrop?.inputProblems ?? []).forEach((item, index) => map[index + "\n" + item.text + "\n" + item.problem] = item);
        return map;
    }
    // The files still coming from peers into Tailscale's inbox, by name (each name once)
    readonly property var _incomingByName: {
        const map = {};
        for (const item of taildrop?.incoming ?? [])
            if (!Object.prototype.hasOwnProperty.call(map, String(item.name)))
                map[String(item.name)] = item;
        return map;
    }
    readonly property string _waitingText: TaildropRules.waitingLine(taildrop?.waitingCount ?? -1, taildrop?.waiting ?? [], taildrop?.busWaiting === true)
    // The save buttons (TaildropTransferRules.saveOffers): "Save", and "Save in…" while nothing saves by itself
    readonly property var _saveOffers: TaildropTransferRules.saveOffers(taildrop?.autoSave === true, taildrop?.waitingCount ?? 0, client?.operation ?? "",
                                                                        taildrop?.enabled !== false)
    readonly property bool _receiving: _operator || _waitingText !== "" || Object.keys(_incomingByName).length > 0
    readonly property bool _listed: _list.count > 0

    // Api.theme names no spacing: it follows the small type
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)

    spacing: _gap

    component Line: Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }
    component Rule: Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Api.theme.divider
    }

    Line {
        visible: !root._connected
        text: "Works while connected"
        color: Api.theme.textMuted
    }
    Line {
        visible: !root._operator
        text: "Sending and saving files needs the operator"
        color: Api.theme.textMuted
    }
    Line {
        objectName: "taildropOffNote"
        visible: text !== ""
        text: root._off.panelNote
        color: Api.theme.textMuted
    }

    // ── Send ──
    Line {
        visible: root._sending && (root.taildrop?.targets.length ?? 0) === 0
        text: "No device can receive files"
        color: Api.theme.textMuted
    }
    Flow {
        objectName: "taildropTargets"
        visible: root._sending && (root.taildrop?.targets.length ?? 0) > 0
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
        visible: root._sending
        Layout.fillWidth: true
        implicitHeight: _files.implicitHeight
        onEntered: drag => drag.accepted = drag.hasUrls && root._sending
        onDropped: drop => {
            if (!drop.hasUrls || !root._sending) {
                drop.accepted = false;
                return;
            }
            root.taildrop.addPaths(drop.urls.map(url => String(url)));
            drop.acceptProposedAction();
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
                    onClicked: root.taildrop.chooseFiles()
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
                    values: Object.keys(root._problemsByKey)
                }
                Notice {
                    required property string modelData
                    readonly property var item: root._problemsByKey[modelData] ?? null
                    objectName: "taildropInputProblem"
                    text: item === null ? "" : [item.text, item.problem].filter(part => part !== "").join(" · ")
                }
            }
            Repeater {
                model: ScriptModel {
                    values: (root.taildrop?.chosen ?? []).map(path => String(path))
                }
                RowLayout {
                    required property string modelData
                    Layout.fillWidth: true
                    spacing: 6
                    Line {
                        objectName: "taildropChosen"
                        elide: Text.ElideMiddle
                        wrapMode: Text.NoWrap
                        text: modelData
                        color: Api.theme.textPrimary
                    }
                    SmallButton {
                        label: "×"
                        tooltip: "Remove"
                        onClicked: root.taildrop.removePath(modelData)
                    }
                }
            }
        }
    }
    ConfirmButton {
        objectName: "taildropSend"
        visible: root._sending
        kind: root._sendButton.action === "cancel" ? "danger" : "secondary"
        subject: root._sendButton.action + " " + root._sendButton.cancelIds.join(" ")
        confirm: root._sendButton.confirm === true
        confirmLabel: root._sendButton.confirmLabel ?? ""
        label: root._sendButton.label
        available: root._sendButton.available
        tooltip: root._sendButton.tooltip ?? ""
        onClicked: {
            if (root._sendButton.action === "cancel") {
                for (const id of root._sendButton.cancelIds)
                    root.taildrop.cancelTransfer(id);
            } else {
                root.taildrop.sendFiles();
            }
        }
    }
    Line {
        objectName: "taildropSendError"
        visible: text !== "" && root._operator
        text: root.taildrop?.sendError ?? ""
        color: Api.theme.warning
    }
    Rule {
        objectName: "taildropPanelRule"
        visible: root._sending && (root._receiving || root._listed)
    }

    // ── Receive ──
    Line {
        objectName: "taildropWaiting"
        visible: text !== ""
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        maximumLineCount: 1
        text: root._waitingText
        color: Api.theme.textPrimary
    }
    RowLayout {
        visible: root._operator
        Layout.fillWidth: true
        spacing: 6
        Item {
            Layout.fillWidth: true
        }
        SmallButton {
            readonly property var offer: root._saveOffers.find(item => item.action === "save") ?? null
            objectName: "taildropSave"
            visible: offer !== null
            label: offer?.label ?? ""
            available: offer?.available === true
            onClicked: root.taildrop.saveBy("save", "user")
        }
        SmallButton {
            readonly property var offer: root._saveOffers.find(item => item.action === "saveIn") ?? null
            objectName: "taildropSaveIn"
            visible: offer !== null
            label: offer?.label ?? ""
            available: offer?.available === true
            onClicked: root.taildrop.saveBy("saveIn", "user")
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
    Text {
        objectName: "taildropIncomingTitle"
        visible: text !== ""
        textFormat: Text.PlainText
        Layout.fillWidth: true
        elide: Text.ElideRight
        wrapMode: Text.NoWrap
        text: TaildropTransferRules.incomingTitle(Object.keys(root._incomingByName).length)
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeBody
        color: Api.theme.textPrimary
    }
    Repeater {
        model: ScriptModel {
            values: Object.keys(root._incomingByName)
        }
        TaildropFileCard {
            required property string modelData
            objectName: "taildropIncoming"
            row: TaildropTransferRules.incomingRow(root._incomingByName[modelData] ?? null)
        }
    }
    Rule {
        objectName: "taildropPanelRule"
        visible: root._receiving && root._listed
    }

    // ── Sends and saves ──
    TaildropFileList {
        id: _list
        Layout.fillWidth: true
        taildrop: root.taildrop
        view: "page"
    }

    // False once the panel is being destroyed (closed in the tick it opened)
    property bool _alive: true
    Component.onDestruction: _alive = false
    // The list's Repeater a tick after the panel's content ("The Repeater crash")
    Component.onCompleted: {
        const panel = root;
        const list = _list;
        Qt.callLater(() => {
            if (panel?._alive === true && list)
                list.ready = true;
        });
    }
}
