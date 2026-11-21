import QtQuick
import QtQuick.Layouts
import qs.api

// The row under a device in the bar popup (TaildropRules.popupRow): the files picked for it
// with Send and "×"; the sends to it the popup shows on one line (what they are, how they go, the
// asking "×" or Clear, one bar; while the popup is one panel, a stalled file's line with its "×":
// TaildropPopupState); under it why its chooser did not open, with "×". Everything it
// does is TaildropClient's. Public elements only.
ColumnLayout {
    id: root

    // TaildropClient (or what a test gives) and the device's id
    property var taildrop: null
    property string deviceId: ""
    // The popup shows its files in a second panel: the files' own lines are there
    property bool split: false

    // Several files picked: their label ("3 files") was clicked — the popup opens its files
    // panel, which lists each
    signal filesClicked()

    // The sends to the device the popup shows, read as one (TaildropTransferRules.popupDevice), null none
    readonly property var device: TaildropTransferRules.popupDevice(taildrop?.transfers ?? [], deviceId, {
        now: taildrop?.now ?? 0, stallMs: taildrop?.stallMs, maxParallel: taildrop?.maxParallel, progressKnown: taildrop?.progressKnown
    })
    readonly property var row: TaildropRules.popupRow(taildrop?.popupChoices ?? null, device, deviceId, split)
    readonly property string note: String(taildrop?.popupNotes?.[deviceId] ?? "")

    // Api.theme names no spacing: it follows the small type (never a user's padding setting)
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)

    visible: row !== null || note !== ""
    spacing: Math.round(_gap / 3)

    component Line: Text {
        textFormat: Text.PlainText
        wrapMode: Text.NoWrap
        elide: Text.ElideRight
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    // The files picked, not sent yet
    RowLayout {
        visible: (root.row?.choice ?? null) !== null
        Layout.fillWidth: true
        spacing: root._gap
        Line {
            objectName: "taildropPopupFiles"
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            text: root.row?.choice?.label ?? ""
            color: _filesArea.lit ? Api.theme.accent : Api.theme.textPrimary
            font.underline: root.row?.choice?.opensFiles === true

            PointerArea {
                id: _filesArea
                objectName: "taildropPopupFilesArea"
                anchors.fill: parent
                centred: false
                enabled: root.row?.choice?.opensFiles === true
                onClicked: root.filesClicked()
            }
        }
        SmallButton {
            objectName: "taildropPopupSend"
            label: "Send"
            kind: "primary"
            size: "xs"
            tooltip: root.row?.choice?.names ?? ""
            available: root.row?.choice?.canSend === true
            onClicked: root.taildrop.sendChoice(root.deviceId)
        }
        SmallButton {
            objectName: "taildropPopupDrop"
            visible: root.row?.choice?.canDrop === true
            label: "×"
            size: "xs"
            tooltip: "Drop"
            onClicked: root.taildrop.dropChoice(root.deviceId)
        }
    }

    // The sends to it
    TaildropPopupState {
        objectName: "taildropPopupSends"
        Layout.fillWidth: true
        taildrop: root.taildrop
        line: root.row?.state ?? null
    }

    // Why the chooser did not open (another one open, an error)
    RowLayout {
        visible: root.note !== ""
        Layout.fillWidth: true
        spacing: root._gap
        Line {
            objectName: "taildropPopupNote"
            Layout.fillWidth: true
            text: root.note
            color: Api.theme.warning
        }
        SmallButton {
            objectName: "taildropPopupNoteDrop"
            label: "×"
            size: "xs"
            tooltip: "Clear"
            onClicked: root.taildrop.dropPopupNote(root.deviceId)
        }
    }
}
