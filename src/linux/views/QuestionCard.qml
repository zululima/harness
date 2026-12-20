pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

// A question Claude asks, with its options as buttons and a field for another answer.
Rectangle {
    id: root

    required property var entry

    signal answered(string text)

    function own() {
        const text = field.text.trim();
        if (text !== "")
            root.answered(text);
    }

    implicitHeight: parts.implicitHeight + Kirigami.Units.largeSpacing * 2
    radius: Kirigami.Units.cornerRadius
    color: "transparent"
    border.width: 1
    border.color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.highlightColor, root.entry.answered ? 0.3 : 0.9)

    ColumnLayout {
        id: parts

        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        spacing: Kirigami.Units.smallSpacing * 2

        Kirigami.Heading {
            Layout.fillWidth: true
            level: 4
            text: root.entry.question
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        QQC2.Label {
            objectName: "questionOutcome"
            Layout.fillWidth: true
            visible: root.entry.answered
            text: root.entry.outcome
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            opacity: 0.7
        }

        Flow {
            Layout.fillWidth: true
            visible: !root.entry.answered && root.entry.options.length > 0
            spacing: Kirigami.Units.smallSpacing

            Repeater {
                model: root.entry.answered ? [] : root.entry.options

                delegate: QQC2.Button {
                    required property string modelData
                    required property int index

                    objectName: "option-" + modelData
                    text: modelData
                    highlighted: index === 0
                    onClicked: root.answered(modelData)
                }
            }
        }

        RowLayout {
            visible: !root.entry.answered
            spacing: Kirigami.Units.smallSpacing

            QQC2.TextField {
                id: field

                objectName: "ownAnswer"
                Layout.fillWidth: true
                placeholderText: "Your own answer"
                onAccepted: root.own()
            }

            QQC2.Button {
                objectName: "answer"
                text: "Answer"
                enabled: field.text.trim() !== ""
                onClicked: root.own()
            }
        }
    }
}
