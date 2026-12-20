pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// Claude Code's ask to use a tool, with its answers as buttons. Once answered it keeps its
// title and the answer.
Rectangle {
    id: root

    required property var entry

    signal decided(bool allow, bool always)

    implicitHeight: parts.implicitHeight + Kirigami.Units.largeSpacing * 2
    radius: Kirigami.Units.cornerRadius
    color: "transparent"
    border.width: 1
    border.color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.neutralTextColor, root.entry.answered ? 0.3 : 0.9)

    ColumnLayout {
        id: parts

        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        spacing: Kirigami.Units.smallSpacing * 2

        RowLayout {
            spacing: Kirigami.Units.smallSpacing * 2

            Kirigami.Icon {
                implicitWidth: Kirigami.Units.iconSizes.smallMedium
                implicitHeight: Kirigami.Units.iconSizes.smallMedium
                source: "dialog-question"
            }

            Kirigami.Heading {
                Layout.fillWidth: true
                level: 4
                text: "Claude wants to use " + root.entry.tool
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
            }
        }

        QQC2.Label {
            Layout.fillWidth: true
            visible: root.entry.note !== ""
            text: root.entry.note
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            opacity: 0.7
        }

        CodeBox {
            objectName: "permissionDetail"
            Layout.fillWidth: true
            visible: !root.entry.answered && root.entry.detail !== ""
            text: root.entry.answered ? "" : root.entry.detail
            maximumLines: 14
        }

        QQC2.Label {
            objectName: "permissionOutcome"
            visible: root.entry.answered
            text: root.entry.outcome
            opacity: 0.7
        }

        RowLayout {
            visible: !root.entry.answered
            spacing: Kirigami.Units.smallSpacing

            QQC2.Button {
                objectName: "allow"
                text: "Allow"
                icon.name: "dialog-ok-apply"
                highlighted: true
                onClicked: root.decided(true, false)
            }

            QQC2.Button {
                objectName: "alwaysAllow"
                visible: root.entry.canAlways
                text: "Always allow"
                onClicked: root.decided(true, true)
            }

            QQC2.Button {
                objectName: "deny"
                text: "Deny"
                icon.name: "dialog-cancel"
                onClicked: root.decided(false, false)
            }
        }
    }
}
