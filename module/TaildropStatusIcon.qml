import QtQuick
import qs.api

// A file's status icon (TaildropTransferRules.statuses: one glyph and one kind per status),
// the same before the state text in a file's capsule and on the popup's lines. Its colour
// is its kind's: "normal" the accent, "muted", "warning", "danger" (the error colour),
// "success". `textColor` is what the text beside it takes: an accent status keeps its text
// secondary, the others their colour. No status, no icon.
Text {
    id: root
    objectName: "taildropStatusIcon"

    // One of TaildropTransferRules.statuses' keys; "" none
    property string status: ""

    readonly property string kind: TaildropTransferRules.statuses[status]?.kind ?? "normal"
    readonly property color kindColor: kind === "muted" ? Api.theme.textMuted : kind === "warning" ? Api.theme.warning
        : kind === "danger" ? Api.theme.error : kind === "success" ? Api.theme.success : Api.theme.accent
    readonly property color textColor: kind === "normal" ? Api.theme.textSecondary : kindColor

    visible: text !== ""
    textFormat: Text.PlainText
    text: TaildropTransferRules.statuses[status]?.icon ?? ""
    color: kindColor
    font.family: Api.theme.fontFamily
    font.pixelSize: Api.theme.fontSizeSmall
}
