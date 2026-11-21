import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// A Taildrop file's capsule (TaildropTransferRules.fileRow or incomingRow), the same wherever
// a file is listed: a rounded card like the popup's device rows; its name alone on the first
// line, so that nothing beside it takes its room; under it its status icon
// (TaildropStatusIcon) and its text in the status's colour, its buttons (fileOffers: "Send
// now" / "Fetch now", the "×" that asks "Cancel?") at the right end, so a question grows
// leftwards; then its bar, waving while the file moves (`wave`). Public elements only; what a
// button does is TaildropClient's.
Rectangle {
    id: root
    objectName: "taildropFileCard"

    // TaildropClient (or what a test gives)
    property var taildrop: null
    property var row: null
    property var offers: []
    // Its key ("<transfer id>/<index>": TaildropTransferRules.fileKey); "" for a file still
    // coming in (no buttons)
    property string fileKey: ""
    // A file picked in the popup and not sent yet: { deviceId, path } (its "×" drops it)
    property var chosen: null

    // Api.theme names no spacing: the inner margins follow the small type (never a user's
    // padding setting), the sides the theme's rows
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)

    Layout.fillWidth: true
    // A holder sized by its content gets the capsule's own width, not 0
    implicitWidth: _column.implicitWidth + 2 * Api.theme.row.horizontalPadding
    implicitHeight: _column.implicitHeight + 2 * _gap
    radius: Api.theme.row.radius
    color: Api.theme.surface

    component Line: Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.NoWrap
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    ColumnLayout {
        id: _column
        x: Api.theme.row.horizontalPadding
        y: root._gap
        width: root.width - 2 * Api.theme.row.horizontalPadding
        spacing: Math.round(root._gap / 2)

        Line {
            objectName: "taildropFileName"
            elide: Text.ElideMiddle
            text: root.row?.name ?? ""
            color: Api.theme.textPrimary
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: root._gap
            TaildropStatusIcon {
                id: _icon
                status: root.row?.status ?? ""
            }
            Line {
                objectName: "taildropFileState"
                elide: Text.ElideRight
                text: root.row?.text ?? ""
                color: _icon.textColor
            }
            Repeater {
                model: ScriptModel {
                    values: (root.offers ?? []).map(offer => offer.action)
                }
                ConfirmButton {
                    required property string modelData
                    readonly property var offer: (root.offers ?? []).find(item => item.action === modelData) ?? null
                    objectName: modelData === "cancel" ? "taildropFileCancel" : modelData === "drop" ? "taildropChosenDrop" : "taildropNow"
                    size: "xs"
                    kind: modelData === "cancel" ? "danger" : "secondary"
                    // "Send now" on the card's surface: its face drawn
                    outlined: modelData === "now"
                    subject: root.fileKey
                    confirm: offer?.confirm === true
                    confirmLabel: offer?.confirmLabel ?? ""
                    label: offer?.label ?? ""
                    available: offer?.available !== false
                    tooltip: offer?.tooltip ?? ""
                    onClicked: {
                        if (modelData === "drop") {
                            if (root.chosen !== null)
                                root.taildrop.dropChosenFile(root.chosen.deviceId, root.chosen.path);
                            return;
                        }
                        const place = TaildropTransferRules.parseKey(root.fileKey);
                        if (place === null)
                            return;
                        if (modelData === "cancel")
                            root.taildrop.skipFile(place.transferId, place.index);
                        else
                            root.taildrop.nowFile(place.transferId, place.index);
                    }
                }
            }
        }
        ProgressBar {
            objectName: "taildropFileBar"
            visible: root.row?.bar != null
            Layout.fillWidth: true
            kind: root.row?.bar?.kind ?? "normal"
            value: root.row?.bar?.value ?? 0
            wave: root.row?.wave === true
        }
    }
}
