import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// The bar popup's files panel, beside its main panel while it shows more than 2 files
// (TaildropTransferRules.popupSplit): a header per device the popup sends to (its name, the
// "×" that asks or Clear for its sends there), its files' rows under it (TaildropFileRow: the
// bar, the text, "Send now", "×"); the saves under "Received files" ("Fetch now"). It scrolls on its own
// within the height it is given. The Repeater's model is keys (TaildropTransferRules
// .fileList); each delegate looks its item up by key, so a row keeps its identity while
// transfers come and go. Public elements only; every decision the rules', every action
// TaildropClient's.
Item {
    id: root
    objectName: "taildropFilesPanel"

    // TaildropClient (or what a test gives)
    property var taildrop: null
    // Built a tick after the popup (its _ready: "The Repeater crash")
    property bool ready: false

    readonly property var _panel: TaildropTransferRules.fileList(taildrop?.transfers ?? [], "popup")
    // What fileOffers is asked with: the transfers past their check, the clock, the limits
    readonly property var _offerable: (taildrop?.transfers ?? []).filter(transfer => transfer.checking !== true)
    readonly property var _offerOptions: ({ now: taildrop?.now ?? 0, stallMs: taildrop?.stallMs, maxParallel: taildrop?.maxParallel,
                                            progressKnown: taildrop?.progressKnown })
    readonly property var _byId: {
        const map = {};
        for (const transfer of taildrop?.transfers ?? [])
            map[String(transfer.id)] = transfer;
        return map;
    }

    implicitHeight: _column.implicitHeight

    Flickable {
        id: _scroll
        objectName: "taildropFilesScroll"
        anchors.fill: parent
        contentWidth: width
        contentHeight: _column.implicitHeight
        clip: contentHeight > height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: _column
            width: _scroll.width
            spacing: 4

            Repeater {
                model: ScriptModel {
                    values: root.ready ? root._panel.keys : []
                }
                ColumnLayout {
                    id: _item
                    required property string modelData
                    required property int index
                    readonly property var entry: root._panel.byKey[modelData] ?? null
                    readonly property bool isHeader: entry?.kind === "header"
                    readonly property var transfer: entry?.kind === "file" ? root._byId[entry.transferId] ?? null : null
                    readonly property var file: transfer !== null ? transfer.files[entry.index] ?? null : null
                    objectName: "taildropPanelItem"
                    Layout.fillWidth: true
                    Layout.topMargin: isHeader && index > 0 ? 6 : 0
                    spacing: 0

                    RowLayout {
                        visible: _item.isHeader
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            objectName: "taildropPanelTitle"
                            textFormat: Text.PlainText
                            Layout.fillWidth: true
                            elide: Text.ElideRight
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
                                objectName: modelData === "cancel" ? "taildropPanelCancel" : "taildropPanelClear"
                                size: "xs"
                                kind: modelData === "cancel" ? "danger" : "secondary"
                                subject: _item.modelData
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
                    TaildropFileRow {
                        visible: _item.file !== null
                        taildrop: root.taildrop
                        textMaxWidth: root.width * 0.5
                        fileKey: _item.file !== null ? _item.modelData : ""
                        row: _item.file !== null ? TaildropTransferRules.fileRow(_item.transfer, _item.file, root.taildrop?.now ?? 0, root.taildrop?.stallMs, root.taildrop?.progressKnown) : null
                        offers: _item.file !== null ? TaildropTransferRules.fileOffers(root._offerable, _item.modelData, root._offerOptions) : []
                    }
                }
            }
        }
    }
}
