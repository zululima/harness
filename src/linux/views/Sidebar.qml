pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Harness.Models

// The chats with each one's state, and the plan's weekly limits under them.
QQC2.Page {
    id: root

    required property Store store
    property date now: new Date()

    Kirigami.Theme.colorSet: Kirigami.Theme.View
    Kirigami.Theme.inherit: false

    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
    }

    header: QQC2.ToolBar {
        RowLayout {
            anchors.fill: parent

            Kirigami.Heading {
                Layout.fillWidth: true
                Layout.leftMargin: Kirigami.Units.largeSpacing
                level: 4
                text: "Chats"
            }

            QQC2.ToolButton {
                objectName: "newChat"
                icon.name: "document-new"
                text: "New Chat"
                display: QQC2.AbstractButton.IconOnly
                onClicked: root.store.selected = ""
                QQC2.ToolTip.text: "New chat"
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
            }
        }
    }

    QQC2.ScrollView {
        anchors.fill: parent

        ListView {
            objectName: "chats"
            clip: true
            model: root.store.chats

            delegate: QQC2.ItemDelegate {
                id: row

                required property string chatId
                required property string title
                required property string folder
                required property date updated
                required property string chatState

                objectName: "chat-" + chatId
                width: ListView.view.width
                highlighted: chatId === root.store.selected
                onClicked: root.store.selected = chatId
                Accessible.name: title + ", " + (chatState === "waiting" ? "waits for you" : chatState)

                contentItem: RowLayout {
                    spacing: Kirigami.Units.smallSpacing * 2

                    Item {
                        implicitWidth: Kirigami.Units.iconSizes.smallMedium
                        implicitHeight: Kirigami.Units.iconSizes.smallMedium

                        QQC2.BusyIndicator {
                            anchors.fill: parent
                            visible: row.chatState === "running"
                            running: visible
                        }

                        Kirigami.Icon {
                            anchors.fill: parent
                            visible: row.chatState !== "running"
                            source: row.chatState === "waiting" ? "dialog-question" : "dialog-messages"
                            opacity: row.chatState === "waiting" ? 1 : 0.6
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        QQC2.Label {
                            Layout.fillWidth: true
                            text: row.title
                            elide: Text.ElideRight
                            color: row.highlighted ? Kirigami.Theme.highlightedTextColor : Kirigami.Theme.textColor
                        }

                        QQC2.Label {
                            Layout.fillWidth: true
                            text: row.folder + ", " + root.store.ago(row.updated, root.now)
                            elide: Text.ElideRight
                            font: Kirigami.Theme.smallFont
                            opacity: 0.7
                            color: row.highlighted ? Kirigami.Theme.highlightedTextColor : Kirigami.Theme.textColor
                        }
                    }
                }

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: {
                        chatMenu.chatId = row.chatId;
                        chatMenu.chatTitle = row.title;
                        chatMenu.popup();
                    }
                }
            }
        }
    }

    footer: LimitsFooter {
        store: root.store
    }

    QQC2.Menu {
        id: chatMenu

        property string chatId
        property string chatTitle

        QQC2.MenuItem {
            objectName: "stopClaude"
            icon.name: "process-stop"
            text: "Stop Claude Code"
            onTriggered: root.store.stopClaude(chatMenu.chatId)
        }

        QQC2.MenuItem {
            objectName: "deleteChat"
            icon.name: "edit-delete"
            text: "Delete Chat"
            onTriggered: {
                deleting.chatId = chatMenu.chatId;
                deleting.subtitle = chatMenu.chatTitle + " is removed from Harness. Claude Code keeps its own copy of the conversation.";
                deleting.open();
            }
        }
    }

    Kirigami.PromptDialog {
        id: deleting

        property string chatId

        objectName: "deleting"
        parent: QQC2.Overlay.overlay
        title: "Delete this chat?"
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: Kirigami.Action {
            objectName: "confirmDelete"
            text: "Delete"
            icon.name: "edit-delete"
            onTriggered: {
                root.store.remove(deleting.chatId);
                deleting.close();
            }
        }
    }
}
