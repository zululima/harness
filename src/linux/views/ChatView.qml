pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Harness.Models

// One chat: what was said, the reply as it is written, and the field for the next message.
ColumnLayout {
    id: root

    required property Store store
    required property string chatId
    readonly property var chat: store.selectedChat
    readonly property Transcript transcript: store.transcript(chatId)
    readonly property real textWidth: Kirigami.Units.gridUnit * 48
    readonly property real edge: Kirigami.Units.gridUnit

    spacing: 0
    onChatIdChanged: flick.stick = true

    QQC2.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true

        Flickable {
            id: flick

            // Whether the view follows the end of the chat, which it does until the reader
            // moves away from it.
            property bool stick: true
            property bool settling: false
            // The distance to the end to keep while earlier messages come in above.
            property real fromEnd: -1

            function settle() {
                settling = true;
                if (stick)
                    contentY = Math.max(0, contentHeight - height);
                else if (fromEnd >= 0)
                    contentY = Math.max(0, contentHeight - fromEnd);
                settling = false;
            }

            objectName: "transcript"
            clip: true
            contentWidth: width
            contentHeight: rows.height + root.edge * 2
            onContentHeightChanged: settle()
            onHeightChanged: settle()
            onContentYChanged: {
                if (settling)
                    return;
                stick = contentY >= contentHeight - height - 2;
                fromEnd = -1;
            }

            // Not a ListView: a list guesses the height of rows it has not drawn, which can
            // leave the end of a reopened chat, its approval buttons, out of reach.
            ColumnLayout {
                id: rows

                width: Math.min(flick.width - root.edge * 2, root.textWidth)
                x: (flick.width - width) / 2
                y: root.edge
                spacing: Kirigami.Units.largeSpacing

                Kirigami.LinkButton {
                    objectName: "earlier"
                    visible: root.transcript.hasEarlier
                    text: "Show earlier messages"
                    onClicked: {
                        flick.fromEnd = flick.contentHeight - flick.contentY;
                        root.transcript.showEarlier();
                    }
                }

                Repeater {
                    model: root.transcript

                    delegate: RowView {
                        Layout.fillWidth: true
                        store: root.store
                        chatId: root.chatId
                    }
                }

                BlocksView {
                    objectName: "live"
                    Layout.fillWidth: true
                    visible: root.transcript.live !== ""
                    blocks: root.transcript.liveBlocks
                    selectable: false
                }

                RowLayout {
                    objectName: "working"
                    visible: root.transcript.live === "" && root.chat.state === "running"
                    spacing: Kirigami.Units.smallSpacing * 2

                    QQC2.BusyIndicator {
                        implicitWidth: Kirigami.Units.iconSizes.smallMedium
                        implicitHeight: Kirigami.Units.iconSizes.smallMedium
                        running: parent.visible
                    }

                    QQC2.Label {
                        text: root.transcript.thinking ? "Thinking" : "Working"
                        opacity: 0.7
                    }
                }
            }
        }
    }

    Kirigami.Separator {
        Layout.fillWidth: true
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.maximumWidth: root.textWidth + root.edge * 2
        Layout.alignment: Qt.AlignHCenter
        Layout.margins: Kirigami.Units.largeSpacing
        spacing: Kirigami.Units.smallSpacing

        Composer {
            id: composer

            Layout.fillWidth: true
            running: root.chat.state !== undefined && root.chat.state !== "idle"
            onSend: {
                const text = composer.text;
                composer.text = "";
                flick.stick = true;
                root.store.send(root.chatId, text);
            }
            onStop: root.store.interrupt(root.chatId)
        }

        OptionsBar {
            Layout.fillWidth: true
            store: root.store
            model: root.chat.model ?? ""
            effort: root.chat.effort ?? ""
            mode: root.chat.mode ?? ""
            chrome: root.chat.chrome ?? false
            folder: root.store.shortFolder(root.chat.cwd ?? "")
            onPicked: (key, value) => root.store.update(root.chatId, {[key]: value})
        }
    }
}
