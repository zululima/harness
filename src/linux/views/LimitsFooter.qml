pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Harness.Models

// The plan's weekly limits. A click reads them again.
QQC2.ItemDelegate {
    id: root

    required property Store store

    objectName: "limits"
    onClicked: store.refreshUsage(true)
    QQC2.ToolTip.text: "Click to read the limits again"
    QQC2.ToolTip.visible: hovered
    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay

    contentItem: ColumnLayout {
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: root.store.limits

            delegate: ColumnLayout {
                id: limit

                required property var modelData

                Layout.fillWidth: true
                spacing: 2

                RowLayout {
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: limit.modelData.label
                        elide: Text.ElideRight
                    }

                    QQC2.Label {
                        text: limit.modelData.percent + "%"
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Kirigami.Units.smallSpacing
                    radius: height / 2
                    color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.textColor, 0.15)

                    Rectangle {
                        width: parent.width * Math.min(100, limit.modelData.percent) / 100
                        height: parent.height
                        radius: parent.radius
                        color: limit.modelData.percent >= 90 ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.highlightColor
                    }
                }
            }
        }

        QQC2.Label {
            objectName: "limitsCaption"
            Layout.fillWidth: true
            text: root.store.limitsCaption
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            wrapMode: Text.Wrap
        }
    }
}
