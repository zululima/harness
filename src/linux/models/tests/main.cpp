#include <gtest/gtest.h>

#include <QCoreApplication>

// The models need an application for their event loop and no more: no window, no platform
// plugin.
int main(int argc, char** argv) {
    QCoreApplication app(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
