import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// A Taildrop file's row, the same on the page and in the bar popup's files panel
// (TaildropTransferRules.fileRow or incomingRow): its name, its text, its buttons (each label
// with its action: fileOffers — Skip, "Send now" / "Fetch now"), then its bar. Public
// elements only; what a button does is TaildropClient's.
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
            color: root.row?.bar?.kind === "danger" ? Api.theme.warning
                : root.row?.bar?.kind === "success" ? Api.theme.success
                : root.row?.bar === null ? Api.theme.textMuted : Api.theme.textSecondary
        }
        Repeater {
            model: ScriptModel {
                values: (root.offers ?? []).map(offer => offer.action)
            }
            SmallButton {
                required property string modelData
                objectName: modelData === "skip" ? "taildropSkip" : "taildropNow"
                size: "xs"
                label: (root.offers ?? []).find(offer => offer.action === modelData)?.label ?? ""
                onClicked: {
                    const place = TaildropTransferRules.parseKey(root.fileKey);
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
        visible: root.row?.bar != null
        Layout.fillWidth: true
        kind: root.row?.bar?.kind ?? "normal"
        value: root.row?.bar?.value ?? 0
    }
}
