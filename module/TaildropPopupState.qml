import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// One line of Taildrop's in the bar popup: a device's sends (TaildropRules.popupRow's
// `state`) or the received part's saves (TaildropTransferRules.popupSave). What they are
// (`label`, none for the saves), how they go, Cancel while running or "×" once ended,
// one bar, then — while the popup is one panel — the first stalled file's line with Skip and
// "Send now" / "Fetch now" (`stall`). Every label comes with its action from the rules;
// what a button does is TaildropClient's.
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
        SmallButton {
            objectName: "taildropPopupCancel"
            visible: root.line?.canCancel === true
            label: "Cancel"
            size: "xs"
            onClicked: {
                for (const id of root.line?.cancelIds ?? [])
                    root.taildrop.cancelTransfer(id);
            }
        }
        SmallButton {
            objectName: "taildropPopupClear"
            visible: root.line?.canClear === true
            label: "×"
            size: "xs"
            tooltip: "Clear"
            onClicked: {
                for (const id of root.line?.clearIds ?? [])
                    root.taildrop.dismissTransfer(id, "popup");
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

    // A stalled file: its name and "No progress for N min", Skip, "Send now" / "Fetch now"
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
            SmallButton {
                required property string modelData
                objectName: modelData === "skip" ? "taildropPopupSkip" : "taildropPopupNow"
                size: "xs"
                label: (root.line?.stall?.offers ?? []).find(offer => offer.action === modelData)?.label ?? ""
                onClicked: {
                    const place = TaildropTransferRules.parseKey(root.line?.stall?.key ?? "");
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
