import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.api

// The page's "Taildrop". Taildrop needs this user to be Tailscale's operator (the LocalAPI's
// write access; nothing of it runs through pkexec): not the operator, the section says so and
// offers becoming it. One summary row (TaildropTransferRules.statusPills: the sends' and the
// received files' pills, each with its statuses) with
// "Files…", which opens a side panel holding everything that sends, receives and lists files
// (TaildropPanel); files dropped on the row join the send list and open it. Then the settings, each control at the right end of
// its row: where received files go, what happens when a name is taken, auto-save, how a
// transfer's notification shows. The heading's switch turns Taildrop on or off on this
// computer (TaildropRules.offState: off, one pill says so and how many wait in Tailscale's
// inbox, the auto-save switch shows off and unavailable). Everything
// it does is TaildropClient's.
ColumnLayout {
    id: root

    property var client: null
    // Kept for the page's interface: Taildrop never asks for a password
    property string need: ""
    // The side panel with the files is open
    property alias filesOpen: _files.open

    readonly property var taildrop: client?.taildrop ?? null
    readonly property bool _connected: client?.view?.phase === "running"
    readonly property bool _operator: taildrop?.isOperator ?? false
    readonly property bool _free: client !== null && !client.busy
    readonly property bool _canAdd: TaildropRules.canAddFiles(_connected, _operator) && _off.canSend
    // Files dropped on the summary row (their URLs): they join the send list and the panel
    // opens → true; files that cannot be added (not connected, not the operator) → false,
    // nothing taken, and the drop is refused
    function addDropped(urls) {
        if (!_canAdd)
            return false;
        taildrop.addPaths(urls.map(url => String(url)));
        _files.open = true;
        return true;
    }

    readonly property var _off: taildrop?.off ?? TaildropRules.offState(true, 0)
    readonly property var _pills: TaildropTransferRules.statusPills(taildrop?.transfers ?? [], taildrop?.incoming ?? [],
        (taildrop?.waitingCount ?? -1) >= 0 ? taildrop.waiting : null, _off,
        { now: taildrop?.now ?? 0, stallMs: taildrop?.stallMs, progressKnown: taildrop?.progressKnown, busWaiting: taildrop?.busWaiting === true })

    visible: taildrop !== null && client.cli === "present"
    Layout.fillWidth: true
    spacing: 4

    component Line: Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        font.family: Api.theme.fontFamily
        font.pixelSize: Api.theme.fontSizeSmall
        color: Api.theme.textSecondary
    }

    // The controls for the whole of Taildrop stand at the right end of this line
    SectionTitle {
        Layout.fillWidth: true
        text: "Taildrop"
        ToggleSwitch {
            objectName: "taildropEnabled"
            checked: root.taildrop?.enabled !== false
            onToggled: root.taildrop?.setEnabled(!checked)
            HoverTip {
                text: "Taildrop on this computer"
            }
        }
    }
    Line {
        visible: !root._connected
        text: "Works while connected"
        color: Api.theme.textMuted
    }

    // ── Not the operator: one line, one button ──
    Line {
        objectName: "taildropNeedsOperator"
        visible: !root._operator
        text: "Sending and saving files needs the operator"
        color: Api.theme.textMuted
    }
    RowLayout {
        visible: !root._operator
        spacing: 8
        PrivilegedMark {
            need: "auth"
        }
        SmallButton {
            objectName: "taildropBecomeOperator"
            label: "Let this user manage Tailscale without a password"
            available: root._free && (root.client?.userName ?? "") !== ""
            onClicked: root.client.becomeOperator()
        }
    }

    // ── The summary and "Files…"; files dropped here join the send list ──
    DropArea {
        id: _drop
        objectName: "taildropSummaryRow"
        Layout.fillWidth: true
        implicitHeight: _summaryRow.implicitHeight
        onEntered: drag => drag.accepted = drag.hasUrls && root._canAdd
        onDropped: drop => {
            if (drop.hasUrls && root.addDropped(drop.urls))
                drop.acceptProposedAction();
            else
                drop.accepted = false;
        }

        Rectangle {
            anchors.fill: parent
            radius: Api.theme.row.radius
            color: _drop.containsDrag ? Api.theme.surface : "transparent"
            border.width: _drop.containsDrag ? Api.theme.border.width : 0
            border.color: Api.theme.accent
        }

        RowLayout {
            id: _summaryRow
            width: parent.width
            spacing: 10
            // One line: "No transfers", or each status pill (Taildrop off's alone) as its label
            // and its parts' lines, in the pill's colour, joined by " · "
            RowLayout {
                id: _summary
                objectName: "taildropSummary"
                // The line as read (what a test compares)
                readonly property string text: _single ? _whole.text : root._pills.pills.map(pill => _summary.pillText(pill)).join(" · ")
                readonly property bool _single: root._pills.pills.length === 0
                readonly property var _byKey: {
                    const pills = {};
                    for (const pill of root._pills.pills)
                        pills[pill.key] = pill;
                    return pills;
                }
                function pillText(pill) {
                    return [String(pill?.label ?? "").replace(/ ·$/, "")].concat((pill?.parts ?? []).map(part => part.line)).join(" · ");
                }
                function kindColor(kind) {
                    return kind === "warning" ? Api.theme.warning : kind === "danger" ? Api.theme.error : kind === "success" ? Api.theme.success
                        : kind === "muted" ? Api.theme.textMuted : Api.theme.textPrimary;
                }
                Layout.fillWidth: true
                // Never wider than the room "Files…" leaves: what does not fit is cut
                Layout.minimumWidth: 0
                Layout.preferredWidth: 0
                clip: true
                spacing: 0
                Text {
                    id: _whole
                    objectName: "taildropSummaryLine"
                    visible: _summary._single
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    text: root._pills.none
                    font.family: Api.theme.fontFamily
                    font.pixelSize: Api.theme.fontSizeBody
                    color: Api.theme.textMuted
                }
                Repeater {
                    model: ScriptModel {
                        values: root._pills.pills.map(pill => pill.key)
                    }
                    Text {
                        required property string modelData
                        required property int index
                        readonly property var pill: _summary._byKey[modelData] ?? null
                        objectName: "taildropSummaryPart"
                        textFormat: Text.PlainText
                        wrapMode: Text.NoWrap
                        text: _summary.pillText(pill)
                        font.family: Api.theme.fontFamily
                        font.pixelSize: Api.theme.fontSizeBody
                        color: _summary.kindColor(pill?.kind ?? "normal")
                        leftPadding: index > 0 ? _separator.width : 0

                        Text {
                            id: _separator
                            visible: parent.index > 0
                            textFormat: Text.PlainText
                            text: " · "
                            font: parent.font
                            color: Api.theme.textPrimary
                        }
                    }
                }
                Item {
                    visible: !_summary._single
                    Layout.fillWidth: true
                }
            }
            SmallButton {
                objectName: "taildropFilesButton"
                label: "Files…"
                onClicked: _files.open = true
            }
        }
    }
    SidePanel {
        id: _files
        title: "Taildrop"
        size: "l"

        TaildropPanel {
            client: root.client
        }
    }

    // ── Where and how (the operator's) ──
    SettingsRow {
        objectName: "taildropFolder"
        visible: root._operator
        label: "Save to"
        value: (root.taildrop?.folder ?? "") || "No folder"
        SmallButton {
            objectName: "taildropChooseFolder"
            label: "Choose…"
            onClicked: root.taildrop.chooseFolder()
        }
        SmallButton {
            objectName: "taildropDefaultFolder"
            visible: !(root.taildrop?.folderIsDefault ?? true)
            label: "Default"
            onClicked: root.taildrop.resetFolder()
        }
    }
    Notice {
        objectName: "taildropFolderNote"
        visible: root._operator && text !== ""
        text: root.taildrop?.folderNote ?? ""
    }
    SettingsRow {
        visible: root._operator
        label: "If the name is taken"
        Dropdown {
            objectName: "taildropConflict"
            Layout.preferredWidth: 160
            options: TaildropRules.conflictPolicies.map(policy => ({ value: policy, label: TaildropRules.conflictLabels[policy] }))
            value: root.taildrop?.conflict ?? TaildropRules.defaultConflict
            onPicked: value => root.taildrop.setConflict(value)
        }
    }
    SettingsRow {
        objectName: "taildropAutoSaveRow"
        visible: root._operator
        label: "Save incoming files automatically"
        hint: root.taildrop?.autoSave === true && root.taildrop?.conflict === "overwrite" ? "Auto-save keeps both" : ""
        PrivilegedMark {
            need: root.taildrop?.canSave ? "" : "no"
        }
        ToggleSwitch {
            objectName: "taildropAutoSave"
            checked: root.taildrop?.autoSave === true
            enabled: root.taildrop?.canSave === true && root.taildrop?.enabled !== false
            onToggled: root.taildrop?.canSave && root.taildrop.setAutoSave(!checked)
        }
    }
    // How a transfer's progress notification shows (mod.tailscale.taildropNotifications)
    SettingsRow {
        visible: root._operator
        label: "Transfer notifications"
        Dropdown {
            objectName: "taildropNotifications"
            Layout.preferredWidth: 260
            options: TaildropTransferRules.notificationModes
            value: TaildropTransferRules.notificationMode(root.client?.module?.value("taildropNotifications"))
            onPicked: value => root.client?.module?.setValue("taildropNotifications", value)
        }
    }
}
