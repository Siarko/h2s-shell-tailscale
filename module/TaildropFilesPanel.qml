import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// The bar popup's files panel, beside its main panel while it shows more than 2 files
// (TaildropTransferRules.popupSplit): Taildrop's one file list (TaildropFileList, the popup's
// transfers: a header per device with its "Cancel all" that asks or Clear, each file's capsule, the
// saves under "Received files"), scrolling on its own within the height it is given.
Item {
    id: root
    objectName: "taildropFilesPanel"

    // TaildropClient (or what a test gives)
    property var taildrop: null
    // Built a tick after the popup (its _ready: "The Repeater crash")
    property bool ready: false

    implicitHeight: _list.implicitHeight

    Flickable {
        id: _scroll
        objectName: "taildropFilesScroll"
        anchors.fill: parent
        contentWidth: width
        contentHeight: _list.implicitHeight
        clip: contentHeight > height
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds

        TaildropFileList {
            id: _list
            width: _scroll.width
            taildrop: root.taildrop
            view: "popup"
            ready: root.ready
        }
    }
}
