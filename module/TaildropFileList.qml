import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// Taildrop's one file list (TaildropTransferRules.fileList), the same wherever transfers are
// listed: per group (a device sent to, the saves) a header — its title, "Cancel all", which
// asks and stops every running transfer under it, or Clear once they ended — then each file's
// capsule (TaildropFileCard), in the order they go, a 1-px rule above every header but the
// first. In the popup, the files picked for a device and not sent yet follow its transfers'
// files, each a capsule with its "×" (TaildropTransferRules.fileList's `choices`). The
// Repeater's model is
// keys; each delegate looks its item up by key, so a capsule keeps its identity while
// transfers come and go. It does not scroll: its holder does. Public elements only; every
// decision the rules', every action TaildropClient's.
ColumnLayout {
    id: root
    objectName: "taildropFileList"

    // TaildropClient (or what a test gives)
    property var taildrop: null
    // Which view's transfers and titles: "popup" or "page" (TaildropTransferRules.shownIn)
    property string view: "popup"
    // Built a tick after its holder ("The Repeater crash")
    property bool ready: false

    readonly property var _list: TaildropTransferRules.fileList(taildrop?.transfers ?? [], view, view === "popup" ? {
        choices: taildrop?.popupChoices ?? {},
        names: (taildrop?.targets ?? []).reduce((names, target) => Object.assign(names, { [String(target.id)]: String(target.name ?? "") }), {})
    } : {})
    // How many items it shows (headers and files): 0 until it is ready
    readonly property int count: ready ? _list.keys.length : 0
    // What fileOffers is asked with: the transfers past their check
    readonly property var _offerable: (taildrop?.transfers ?? []).filter(transfer => transfer.checking !== true)
    readonly property var _byId: {
        const map = {};
        for (const transfer of taildrop?.transfers ?? [])
            map[String(transfer.id)] = transfer;
        return map;
    }

    // Api.theme names no spacing: it follows the small type
    readonly property int _gap: Math.round(Api.theme.fontSizeSmall / 2)

    spacing: Math.round(_gap / 2)

    Repeater {
        model: ScriptModel {
            values: root.ready ? root._list.keys : []
        }
        ColumnLayout {
            id: _item
            required property string modelData
            readonly property var entry: root._list.byKey[modelData] ?? null
            readonly property bool isHeader: entry?.kind === "header"
            readonly property var transfer: entry?.kind === "file" ? root._byId[entry.transferId] ?? null : null
            readonly property var file: transfer !== null ? transfer.files[entry.index] ?? null : null
            readonly property var chosen: entry?.kind === "chosen" ? entry : null
            objectName: "taildropListItem"
            Layout.fillWidth: true
            spacing: root._gap

            // The rule between groups
            Rectangle {
                objectName: "taildropListRule"
                visible: _item.isHeader && _item.entry.rule === true
                Layout.fillWidth: true
                // The gap above the rule as below it (the item's spacing): the list's own
                // spacing plus this margin
                Layout.topMargin: root._gap - root.spacing
                implicitHeight: 1
                color: Api.theme.divider
            }
            RowLayout {
                visible: _item.isHeader
                Layout.fillWidth: true
                spacing: root._gap
                Text {
                    objectName: "taildropListTitle"
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                    text: _item.isHeader ? _item.entry.title : ""
                    font.family: Api.theme.fontFamily
                    font.pixelSize: Api.theme.fontSizeBody
                    color: Api.theme.textPrimary
                }
                Repeater {
                    model: ScriptModel {
                        values: _item.isHeader ? _item.entry.offers.map(offer => offer.action) : []
                    }
                    ConfirmButton {
                        required property string modelData
                        readonly property var offer: _item.entry?.offers?.find(item => item.action === modelData) ?? null
                        objectName: modelData === "cancel" ? "taildropListCancel" : "taildropListClear"
                        size: "xs"
                        kind: modelData === "cancel" ? "danger" : "secondary"
                        // What a confirming click acts on: a transfer started between the two
                        // clicks drops the question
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
                                    root.taildrop.dismissTransfer(id, root.view);
                            }
                        }
                    }
                }
            }
            TaildropFileCard {
                visible: _item.file !== null || _item.chosen !== null
                taildrop: root.taildrop
                fileKey: _item.file !== null || _item.chosen !== null ? _item.modelData : ""
                chosen: _item.chosen
                row: _item.file !== null ? TaildropTransferRules.fileRow(_item.transfer, _item.file, root.taildrop?.now ?? 0, root.taildrop?.stallMs, root.taildrop?.progressKnown)
                    : _item.chosen !== null ? TaildropTransferRules.chosenRow(_item.chosen.path) : null
                offers: _item.file !== null ? TaildropTransferRules.fileOffers(root._offerable, _item.modelData)
                    : _item.chosen !== null ? TaildropTransferRules.chosenOffers() : []
            }
        }
    }
}
