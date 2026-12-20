pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// One tool call on one line. A click opens what it was given and what came back.
Rectangle {
    id: root

    required property var entry
    property bool open: false

    implicitHeight: parts.implicitHeight + Kirigami.Units.smallSpacing * 2
    radius: Kirigami.Units.cornerRadius
    color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.textColor, 0.04)

    ColumnLayout {
        id: parts

        anchors.fill: parent
        anchors.margins: Kirigami.Units.smallSpacing
        spacing: Kirigami.Units.smallSpacing

        QQC2.ItemDelegate {
            objectName: "toolLine-" + root.entry.name
            Layout.fillWidth: true
            padding: Kirigami.Units.smallSpacing
            onClicked: root.open = !root.open
            Accessible.name: root.entry.name + ", " + (root.entry.failed ? "failed" : root.entry.finished ? "done" : "running")

            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing * 2

                Kirigami.Icon {
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                    source: root.entry.failed ? "dialog-error" : root.entry.finished ? "dialog-ok-apply" : "content-loading-symbolic"
                }

                QQC2.Label {
                    text: root.entry.name
                    font.weight: Font.Medium
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    text: root.entry.summary
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    font: Kirigami.Theme.fixedWidthFont
                    opacity: 0.7
                }

                Kirigami.Icon {
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                    source: root.open ? "go-down-symbolic" : "go-next-symbolic"
                }
            }
        }

        CodeBox {
            objectName: "toolDetail"
            Layout.fillWidth: true
            visible: root.open && root.entry.detail !== ""
            text: root.open ? root.entry.detail : ""
        }

        CodeBox {
            objectName: "toolResult"
            Layout.fillWidth: true
            visible: root.open && root.entry.result !== ""
            text: root.open ? root.entry.result : ""
        }
    }
}
