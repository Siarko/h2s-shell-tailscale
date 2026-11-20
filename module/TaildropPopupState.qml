import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// One line of Taildrop's in the bar popup: a device's sends (TaildropRules.popupRow's
// `state`) or the received part's saves (TaildropTransferRules.popupSave). What they are
// (`label`, none for the saves), how they go, its buttons (`offers`: the "×" that asks while
// running, Clear once ended), one bar, then — while the popup is one panel — the first
// stalled file's line with its "×" (`stall`). Every label comes with its action from the
// rules; what a button does is TaildropClient's.
ColumnLayout {
    id: root

    // TaildropClient (or what a test gives) and the line (a state as described above), null none
    property var taildrop: null
    property var line: null

    // Api.theme names no spacing: it follows the small type (never a user's padding setting)
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)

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

    RowLayout {
        Layout.fillWidth: true
        spacing: root._gap
        Line {
            objectName: "taildropPopupSent"
            visible: text !== ""
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            text: root.line?.label ?? ""
            color: Api.theme.textPrimary
        }
        Line {
            objectName: "taildropPopupState"
            visible: text !== ""
            Layout.fillWidth: (root.line?.label ?? "") === ""
            Layout.maximumWidth: (root.line?.label ?? "") === "" ? -1 : root.width * 0.6
            text: root.line?.text ?? ""
            color: root.line?.tone === "success" ? Api.theme.success : root.line?.tone === "warning" ? Api.theme.warning
                : root.line?.tone === "muted" ? Api.theme.textMuted : Api.theme.textSecondary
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
    }

    // A stalled file: its name and "No progress for N min", its "×"
    RowLayout {
        visible: (root.line?.stall ?? null) !== null
        Layout.fillWidth: true
        spacing: root._gap
        Line {
            objectName: "taildropPopupStall"
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            text: root.line?.stall ? root.line.stall.name + " · " + root.line.stall.text : ""
            color: Api.theme.warning
        }
        Repeater {
            model: ScriptModel {
                values: (root.line?.stall?.offers ?? []).map(offer => offer.action)
            }
            ConfirmButton {
                required property string modelData
                readonly property var offer: (root.line?.stall?.offers ?? []).find(item => item.action === modelData) ?? null
                objectName: modelData === "cancel" ? "taildropPopupFileCancel" : "taildropPopupNow"
                size: "xs"
                kind: modelData === "cancel" ? "danger" : "secondary"
                subject: root.line?.stall?.key ?? ""
                confirm: offer?.confirm === true
                confirmLabel: offer?.confirmLabel ?? ""
                label: offer?.label ?? ""
                available: offer?.available !== false
                tooltip: offer?.tooltip ?? ""
                onClicked: {
                    const place = TaildropTransferRules.parseKey(root.line?.stall?.key ?? "");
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
}
