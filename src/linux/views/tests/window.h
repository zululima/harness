#pragma once

#include <gtest/gtest.h>

#include <QDir>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTest>

#include <functional>
#include <memory>

#include "eventually.h"
#include "harness/models/store.h"

namespace harness::test {

// The app's window over a store, drawn in memory. It is read and clicked through its items,
// as a person reads and clicks the window.
class Window {
public:
    explicit Window(models::Store* store, QSize size = {1040, 700}) {
        QObject::connect(&engine_, &QQmlEngine::warnings, &engine_,
                         [this](const QList<QQmlError>& warnings) {
                             for (const QQmlError& warning : warnings)
                                 this->warnings.append(warning.toString());
                         });
        QQmlComponent component(&engine_);
        component.loadFromModule("Harness.Views", "Main");
        root_.reset(component.createWithInitialProperties({{"store", QVariant::fromValue(store)}}));
        if (!root_) {
            warnings.append(component.errorString());
            return;
        }
        window_ = qobject_cast<QQuickWindow*>(root_.get());
        window_->resize(size);
        window_->show();
        window_->requestActivate();
        (void)QTest::qWaitForWindowExposed(window_);
        settle();
    }

    QStringList warnings;

    QQuickWindow* window() const { return window_; }

    // Lets bindings, loaders and animations come to rest.
    void settle(int ms = 60) const { QTest::qWait(ms); }

    // The first item on show that the test holds for, with a wait for it.
    QQuickItem* find(const std::function<bool(QQuickItem*)>& test, int seconds = 2) const {
        QQuickItem* found = nullptr;
        eventually([&] { return (found = search(window_->contentItem(), test)) != nullptr; },
                   seconds);
        return found;
    }

    QQuickItem* named(const QString& name, int seconds = 2) const {
        return find([&](QQuickItem* item) { return item->objectName() == name; }, seconds);
    }

    // An item whose text is exactly this, such as a button or a menu entry.
    QQuickItem* withText(const QString& text, int seconds = 2) const {
        return find([&](QQuickItem* item) { return item->property("text").toString() == text; },
                    seconds);
    }

    bool gone(const QString& name) const {
        return eventually([&] {
            return search(window_->contentItem(),
                          [&](QQuickItem* item) { return item->objectName() == name; }) == nullptr;
        });
    }

    // Whether some text on show holds these words.
    bool shows(const QString& words, int seconds = 2) const {
        return find([&](QQuickItem* item) { return item->property("text").toString().contains(words); },
                    seconds) != nullptr;
    }

    QStringList texts() const {
        QStringList texts;
        collect(window_->contentItem(), texts);
        return texts;
    }

    // Whether the whole item lies inside the window, where a click can reach it.
    bool reachable(QQuickItem* item) const {
        if (!item) return false;
        const QRectF frame = item->mapRectToScene(QRectF(0, 0, item->width(), item->height()));
        return QRectF(0, 0, window_->width(), window_->height()).contains(frame);
    }

    void click(QQuickItem* item, Qt::MouseButton button = Qt::LeftButton) const {
        ASSERT_TRUE(item) << "no such item to click";
        ASSERT_TRUE(reachable(item)) << "the item lies outside the window";
        const QPointF centre = item->mapToScene(QPointF(item->width() / 2, item->height() / 2));
        QTest::mouseClick(window_, button, {}, centre.toPoint());
        settle();
    }

    void type(const QString& text) const {
        for (const QChar letter : text) QTest::keyClick(window_, letter.toLatin1());
        settle();
    }

    void press(Qt::Key key, Qt::KeyboardModifiers modifiers = {}) const {
        QTest::keyClick(window_, key, modifiers);
        settle();
    }

    // With HARNESS_VIEW_SHOTS, a picture of the window as it stands, in that folder.
    void shot(const QString& name) const {
        const QString folder = qEnvironmentVariable("HARNESS_VIEW_SHOTS");
        if (folder.isEmpty()) return;
        settle(300);
        QDir().mkpath(folder);
        window_->grabWindow().save(QDir(folder).filePath(name + ".png"));
    }

private:
    static bool onShow(QQuickItem* item) {
        return item->isVisible() && item->width() > 0 && item->height() > 0;
    }

    static QQuickItem* search(QQuickItem* item, const std::function<bool(QQuickItem*)>& test) {
        if (!item->isVisible()) return nullptr;
        if (onShow(item) && test(item)) return item;
        const QList<QQuickItem*> children = item->childItems();
        // Later children are drawn on top, as a dialog is.
        for (auto child = children.crbegin(); child != children.crend(); ++child)
            if (QQuickItem* found = search(*child, test)) return found;
        return nullptr;
    }

    static void collect(QQuickItem* item, QStringList& texts) {
        if (!item->isVisible()) return;
        const QString text = item->property("text").toString();
        if (!text.isEmpty() && onShow(item) && !texts.contains(text)) texts.append(text);
        for (QQuickItem* child : item->childItems()) collect(child, texts);
    }

    QQmlEngine engine_;
    std::unique_ptr<QObject> root_;
    QQuickWindow* window_ = nullptr;
};

}  // namespace harness::test
