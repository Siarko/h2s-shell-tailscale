import QtQuick
import qs.api

// The public button that asks first (`confirm`), taking its question back when it hides and
// when what it acts on changes (`subject`): a question asked about one share, account or
// route never carries over to another, nor to the same button shown again later, where one
// click would then act at once.
//
//   ConfirmButton { kind: "danger"; label: "Remove"; subject: entry.key; onClicked: … }
SmallButton {
    // What the button acts on, as a string (an account's id, a share's key)
    property string subject: ""

    confirm: true
    onSubjectChanged: asking = false
    // On a capsule of the surface's own colour (a file's card, a device's row) a secondary
    // button's face does not show and it reads as plain text: `outlined` draws its edge, the
    // outline the theme gives a plain button while it asks
    property bool outlined: false
    // `visible` is the effective one: a row or section hidden around it counts too
    onVisibleChanged: if (!visible) asking = false

    Rectangle {
        objectName: "confirmButtonOutline"
        visible: parent.outlined && !parent.asking
        anchors.fill: parent
        color: "transparent"
        radius: Api.theme.button.radius
        border.width: Api.theme.border.width
        border.color: Api.theme.outline
        opacity: parent.available ? 1 : 0.35
    }
}
