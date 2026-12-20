pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// The message field. Enter sends, Shift+Enter starts a new line.
RowLayout {
    id: root

    property alias text: field.text
    // While Claude Code works and the field is empty, the button stops it.
    property bool running: false
    readonly property bool empty: field.text.trim() === ""

    signal send
    signal stop

    function submit() {
        if (!root.empty)
            root.send();
    }

    spacing: Kirigami.Units.smallSpacing

    QQC2.ScrollView {
        Layout.fillWidth: true
        Layout.maximumHeight: Kirigami.Units.gridUnit * 12

        QQC2.TextArea {
            id: field

            objectName: "message"
            placeholderText: "Message Claude"
            wrapMode: TextEdit.Wrap
            Component.onCompleted: forceActiveFocus()
            Keys.onReturnPressed: event => {
                if (event.modifiers & Qt.ShiftModifier)
                    event.accepted = false;
                else
                    root.submit();
            }
            Keys.onEnterPressed: event => {
                if (event.modifiers & Qt.ShiftModifier)
                    event.accepted = false;
                else
                    root.submit();
            }
        }
    }

    QQC2.Button {
        objectName: "stop"
        Layout.alignment: Qt.AlignBottom
        visible: root.running && root.empty
        icon.name: "media-playback-stop"
        text: "Stop Claude"
        display: QQC2.AbstractButton.IconOnly
        onClicked: root.stop()
        QQC2.ToolTip.text: text
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
    }

    QQC2.Button {
        objectName: "send"
        Layout.alignment: Qt.AlignBottom
        visible: !(root.running && root.empty)
        enabled: !root.empty
        icon.name: "document-send"
        text: "Send"
        display: QQC2.AbstractButton.IconOnly
        onClicked: root.submit()
        QQC2.ToolTip.text: text
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
    }
}
