import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// A Taildrop file's row, the same on the page and in the bar popup's files panel
// (TaildropTransferRules.fileRow or incomingRow): its name, its text in its tone, its buttons
// (fileOffers: each label with its action — "Send now" / "Fetch now", the "×" that asks
// "Cancel?"), then its bar. Public elements only; what a button does is TaildropClient's.
ColumnLayout {
    id: root

    // TaildropClient (or what a test gives)
    property var taildrop: null
    property var row: null
    property var offers: []
    // Its key ("<transfer id>/<index>": TaildropTransferRules.fileKey); "" for a file still
    // coming in (no buttons)
    property string fileKey: ""
    // The most its text beside the name may take (its holder's; a width of its own would
    // depend on this row's)
    property real textMaxWidth: 200

    Layout.fillWidth: true
    spacing: 2

    component Line: Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.NoWrap
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        Line {
            objectName: "taildropFileName"
            elide: Text.ElideMiddle
            text: root.row?.name ?? ""
            color: Api.theme.textPrimary
        }
        Line {
            objectName: "taildropFileState"
            Layout.fillWidth: false
            Layout.maximumWidth: root.textMaxWidth
            elide: Text.ElideRight
            text: root.row?.text ?? ""
            color: root.row?.tone === "warning" ? Api.theme.warning
                : root.row?.tone === "success" ? Api.theme.success
                : root.row?.tone === "muted" ? Api.theme.textMuted : Api.theme.textSecondary
        }
        Repeater {
            model: ScriptModel {
                values: (root.offers ?? []).map(offer => offer.action)
            }
            ConfirmButton {
                required property string modelData
                readonly property var offer: (root.offers ?? []).find(item => item.action === modelData) ?? null
                objectName: modelData === "cancel" ? "taildropFileCancel" : "taildropNow"
                size: "xs"
                kind: modelData === "cancel" ? "danger" : "secondary"
                subject: root.fileKey
                confirm: offer?.confirm === true
                confirmLabel: offer?.confirmLabel ?? ""
                label: offer?.label ?? ""
                available: offer?.available !== false
                tooltip: offer?.tooltip ?? ""
                onClicked: {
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
    }
}
