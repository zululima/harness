#pragma once

#include <QCoreApplication>
#include <QThread>

#include <functional>
#include <ostream>

// A failed comparison prints the text, not its bytes.
inline void PrintTo(const QString& text, std::ostream* out) {
    *out << '"' << text.toStdString() << '"';
}

namespace harness::test {

// Runs the event loop until the condition holds, for two seconds unless told longer, without a
// fixed sleep.
inline bool eventually(const std::function<bool()>& condition, int seconds = 2) {
    for (int i = 0; i < seconds * 200; ++i) {
        if (condition()) return true;
        QCoreApplication::processEvents(QEventLoop::AllEvents, 5);
        QThread::msleep(5);
    }
    return condition();
}

}  // namespace harness::test
