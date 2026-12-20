pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// A reply as its parts: text, headings and code.
ColumnLayout {
    id: root

    required property var blocks
    // Off for the reply still being written, which is laid out again at every redraw.
    property bool selectable: true
    readonly property string linkStyle: "<style>a { color: " + Kirigami.Theme.linkColor + "; }</style>"

    spacing: Kirigami.Units.largeSpacing

    Repeater {
        model: root.blocks

        delegate: Loader {
            id: part

            required property var modelData

            Layout.fillWidth: true
            sourceComponent: modelData.kind === "code" ? code : root.selectable ? text : live

            Component {
                id: text

                Kirigami.SelectableLabel {
                    text: root.linkStyle + part.modelData.text
                    textFormat: TextEdit.RichText
                    wrapMode: TextEdit.Wrap
                    font.weight: part.modelData.kind === "heading" ? Font.DemiBold : Font.Normal
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * (part.modelData.kind === "heading" ? 1.1 : 1)
                    onLinkActivated: link => Qt.openUrlExternally(link)
                }
            }

            Component {
                id: live

                QQC2.Label {
                    text: root.linkStyle + part.modelData.text
                    textFormat: Text.RichText
                    wrapMode: Text.Wrap
                    font.weight: part.modelData.kind === "heading" ? Font.DemiBold : Font.Normal
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * (part.modelData.kind === "heading" ? 1.1 : 1)
                }
            }

            Component {
                id: code

                CodeBox {
                    text: part.modelData.text
                    selectable: root.selectable
                }
            }
        }
    }
}
