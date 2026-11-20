import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// One line of Taildrop's in the bar popup: a device's sends (TaildropRules.popupRow's
// `state`) or the received part's saves (TaildropTransferRules.popupSave). What they are
// (`label`, none for the saves; one file — `nameLine` — its name alone on the first line),
// its status icon (TaildropStatusIcon) before how they go, in the status's colour, and its
// buttons (`offers`: "Cancel all", which asks, while running; Clear once ended) at the right
// end, one bar, waving while it moves (`wave`); then — while the popup is one panel — the
// first stalled file (`stall`: its name alone, under it its icon, "No progress for N min" and
// its "×") and the first waiting file (`waiting`: its icon, "b.txt · Queued" and its "Send
// now"). Every label comes with its action from the rules; what a button does is
// TaildropClient's.
ColumnLayout {
    id: root

    // TaildropClient (or what a test gives) and the line (a state as described above), null none
    property var taildrop: null
    property var line: null

    // Api.theme names no spacing: it follows the small type (never a user's padding setting)
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)
    readonly property string _label: line?.label ?? ""
    readonly property bool _nameLine: line?.nameLine === true && _label !== ""

    visible: line !== null
    spacing: Math.round(_gap / 3)

    component Line: Text {
        textFormat: Text.PlainText
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    // A file's buttons (fileOffers: its "×" that asks, "Send now" / "Fetch now"), acting on
    // the file `fileKey` names
    component FileButtons: Repeater {
        id: _fileButtons
        property var offers: []
        property string fileKey: ""
        model: ScriptModel {
            values: (_fileButtons.offers ?? []).map(offer => offer.action)
        }
        ConfirmButton {
            required property string modelData
            readonly property var offer: (_fileButtons.offers ?? []).find(item => item.action === modelData) ?? null
            objectName: modelData === "cancel" ? "taildropPopupFileCancel" : "taildropPopupNow"
            size: "xs"
            kind: modelData === "cancel" ? "danger" : "secondary"
            // "Send now" on the device row's surface: its face drawn
            outlined: modelData === "now"
            subject: _fileButtons.fileKey
            confirm: offer?.confirm === true
            confirmLabel: offer?.confirmLabel ?? ""
            label: offer?.label ?? ""
            available: offer?.available !== false
            tooltip: offer?.tooltip ?? ""
            onClicked: {
                const place = TaildropTransferRules.parseKey(_fileButtons.fileKey);
                if (place === null)
                    return;
                if (modelData === "cancel")
                    root.taildrop.skipFile(place.transferId, place.index);
                else
                    root.taildrop.nowFile(place.transferId, place.index);
            }
        }
    }

    // One file: its name alone, nothing beside it
    Line {
        objectName: "taildropPopupSent"
        visible: root._nameLine
        Layout.fillWidth: true
        elide: Text.ElideMiddle
        text: root._label
        color: Api.theme.textPrimary
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: root._gap
        Line {
            objectName: "taildropPopupSent"
            visible: !root._nameLine && root._label !== ""
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            text: root._label
            color: Api.theme.textPrimary
        }
        TaildropStatusIcon {
            id: _icon
            objectName: "taildropPopupStateIcon"
            visible: text !== "" && _state.text !== ""
            status: root.line?.status ?? ""
        }
        Line {
            id: _state
            objectName: "taildropPopupState"
            visible: text !== ""
            Layout.fillWidth: root._nameLine || root._label === ""
            Layout.maximumWidth: root._nameLine || root._label === "" ? -1 : root.width * 0.6
            text: root.line?.text ?? ""
            color: _icon.textColor
        }
        Repeater {
            model: ScriptModel {
                values: (root.line?.offers ?? []).map(offer => offer.action)
            }
            ConfirmButton {
                required property string modelData
                readonly property var offer: (root.line?.offers ?? []).find(item => item.action === modelData) ?? null
                objectName: modelData === "cancel" ? "taildropPopupCancel" : "taildropPopupClear"
                size: "xs"
                kind: modelData === "cancel" ? "danger" : "secondary"
                // What a confirming click acts on: a send started between the two clicks drops
                // the question
                subject: (offer?.ids ?? []).join(" ")
                confirm: offer?.confirm === true
                confirmLabel: offer?.confirmLabel ?? ""
                label: offer?.label ?? ""
                tooltip: offer?.tooltip ?? ""
                onClicked: {
                    for (const id of offer?.ids ?? []) {
                        if (modelData === "cancel")
                            root.taildrop.cancelTransfer(id);
                        else
                            root.taildrop.dismissTransfer(id, "popup");
                    }
                }
            }
        }
    }

    ProgressBar {
        objectName: "taildropPopupProgress"
        visible: root.line?.bar != null
        Layout.fillWidth: true
        kind: root.line?.bar?.kind ?? "normal"
        value: root.line?.bar?.value ?? 0
        wave: root.line?.wave === true
    }

    // A stalled file: its name alone, then its icon, "No progress for N min" and its "×", in
    // warning
    Line {
        objectName: "taildropPopupStallName"
        visible: (root.line?.stall ?? null) !== null
        Layout.fillWidth: true
        elide: Text.ElideMiddle
        text: root.line?.stall?.name ?? ""
        color: Api.theme.warning
    }
    RowLayout {
        visible: (root.line?.stall ?? null) !== null
        Layout.fillWidth: true
        spacing: root._gap
        TaildropStatusIcon {
            objectName: "taildropPopupStallIcon"
            status: root.line?.stall?.status ?? ""
        }
        Line {
            objectName: "taildropPopupStall"
            Layout.fillWidth: true
            text: root.line?.stall?.text ?? ""
            color: Api.theme.warning
        }
        FileButtons {
            offers: root.line?.stall?.offers ?? []
            fileKey: root.line?.stall?.key ?? ""
        }
    }

    // A file waiting its turn: its icon, "b.txt · Queued" and its "Send now" (greyed, with
    // why, while a file of its name goes there)
    RowLayout {
        visible: (root.line?.waiting ?? null) !== null
        Layout.fillWidth: true
        spacing: root._gap
        TaildropStatusIcon {
            objectName: "taildropPopupWaitingIcon"
            status: root.line?.waiting?.status ?? ""
        }
        Line {
            objectName: "taildropPopupWaiting"
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            text: root.line?.waiting ? root.line.waiting.name + " · " + root.line.waiting.text : ""
        }
        FileButtons {
            offers: root.line?.waiting?.offers ?? []
            fileKey: root.line?.waiting?.key ?? ""
        }
    }
}
