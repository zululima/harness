pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import Harness.Models

// One row of a chat, drawn by its kind.
Loader {
    id: root

    required property var entry
    required property Store store
    required property string chatId

    objectName: "row-" + entry.kind
    sourceComponent: {
        switch (entry.kind) {
        case "user":
            return user;
        case "assistant":
            return assistant;
        case "tool":
            return tool;
        case "permission":
            return permission;
        case "question":
            return question;
        default:
            return notice;
        }
    }

    Component {
        id: user

        Item {
            implicitHeight: bubble.height

            Rectangle {
                id: bubble

                anchors.right: parent.right
                width: Math.min(said.implicitWidth + Kirigami.Units.largeSpacing * 2, parent.width * 0.85)
                height: said.height + Kirigami.Units.largeSpacing * 1.5
                radius: Kirigami.Units.cornerRadius
                color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.highlightColor, 0.18)

                Kirigami.SelectableLabel {
                    id: said

                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.largeSpacing * 2
                    text: root.entry.text
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                }
            }
        }
    }

    Component {
        id: assistant

        BlocksView {
            blocks: root.entry.blocks
        }
    }

    Component {
        id: tool

        ToolRow {
            entry: root.entry
        }
    }

    Component {
        id: permission

        PermissionCard {
            entry: root.entry
            onDecided: (allow, always) => root.store.decide(root.chatId, root.entry.requestId, allow, always)
        }
    }

    Component {
        id: question

        QuestionCard {
            entry: root.entry
            onAnswered: text => root.store.answer(root.chatId, root.entry.askId, text)
        }
    }

    Component {
        id: notice

        QQC2.Label {
            text: root.entry.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }
    }
}
