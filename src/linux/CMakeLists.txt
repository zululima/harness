cmake_minimum_required(VERSION 3.28)
project(harness VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2 WebSockets Widgets)
# The views import Kirigami, which is loaded as the app starts.
find_package(KF6Kirigami REQUIRED)
qt_standard_project_setup(REQUIRES 6.8)

# An executable names the two QML modules of this project itself. Without this, Qt looks for a
# library to link for each Kirigami module too, and warns that there is none.
function(harness_links_its_own_modules target)
  set_target_properties(${target} PROPERTIES QT_QML_MODULE_NO_IMPORT_SCAN TRUE)
endfunction()
set(QT_QML_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/qml")

# What the app knows of one Harness service, as HarnessKit's Store and Transcript on the Mac.
qt_add_library(harness_models STATIC
  models/src/chat_list.cpp
  models/src/connection.cpp
  models/src/daemon.cpp
  models/src/markdown.cpp
  models/src/store.cpp
  models/src/transcript.cpp
  models/include/harness/models/chat_list.h
  models/include/harness/models/connection.h
  models/include/harness/models/daemon.h
  models/include/harness/models/markdown.h
  models/include/harness/models/store.h
  models/include/harness/models/transcript.h)
qt_add_qml_module(harness_models URI Harness.Models VERSION 1.0)
# The generated type registration includes each header by its bare name.
target_include_directories(harness_models PUBLIC models/include
  PRIVATE models/include/harness/models)
target_link_libraries(harness_models PUBLIC Qt6::Core Qt6::Gui Qt6::Qml Qt6::WebSockets)
target_compile_options(harness_models PRIVATE -Wall -Wextra)

# The QML views. No logic beyond bindings: every value comes from the store.
qt_add_library(harness_views STATIC)
qt_add_qml_module(harness_views URI Harness.Views VERSION 1.0
  QML_FILES
    views/Main.qml
    views/Sidebar.qml
    views/LimitsFooter.qml
    views/NewChatView.qml
    views/ChatView.qml
    views/Composer.qml
    views/OptionsBar.qml
    views/RowView.qml
    views/BlocksView.qml
    views/CodeBox.qml
    views/ToolRow.qml
    views/PermissionCard.qml
    views/QuestionCard.qml
  IMPORTS Harness.Models)
target_link_libraries(harness_views PRIVATE harness_models Qt6::Quick Qt6::QuickControls2)

qt_add_executable(harness app/main.cpp)
harness_links_its_own_modules(harness)
target_link_libraries(harness PRIVATE harness_models harness_modelsplugin harness_views
  harness_viewsplugin Qt6::Widgets Qt6::Quick Qt6::QuickControls2)
target_compile_options(harness PRIVATE -Wall -Wextra)

include(GNUInstallDirs)
set(HARNESS_APP_ID io.github.zululima.harness)
install(TARGETS harness RUNTIME DESTINATION "${CMAKE_INSTALL_BINDIR}")
configure_file(app/${HARNESS_APP_ID}.desktop.in ${HARNESS_APP_ID}.desktop @ONLY)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/${HARNESS_APP_ID}.desktop"
  DESTINATION "${CMAKE_INSTALL_DATADIR}/applications")
install(FILES app/${HARNESS_APP_ID}.svg
  DESTINATION "${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps")

option(HARNESS_BUILD_TESTS "Build the tests of the models and the views" ON)
if(HARNESS_BUILD_TESTS)
  enable_testing()
  find_package(GTest 1.14 REQUIRED)
  find_package(Qt6 6.8 REQUIRED COMPONENTS Test)
  include(GoogleTest)

  # A service that answers from memory, for the tests of the store and the views.
  qt_add_library(harness_testing STATIC
    models/tests/fake_service.cpp
    models/tests/fake_service.h)
  target_include_directories(harness_testing PUBLIC models/tests)
  target_link_libraries(harness_testing PUBLIC harness_models Qt6::WebSockets)

  # The models with no window. The live test in it runs only with HARNESS_TEST_DATA.
  qt_add_executable(harness_models_tests
    models/tests/main.cpp
    models/tests/transcript_tests.cpp
    models/tests/store_tests.cpp
    models/tests/live_tests.cpp)
  harness_links_its_own_modules(harness_models_tests)
  target_link_libraries(harness_models_tests PRIVATE harness_testing GTest::gtest Qt6::Test)
  gtest_discover_tests(harness_models_tests
    PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 600)

  # The window, drawn offscreen and clicked as a person would. With HARNESS_VIEW_SHOTS it
  # also writes a picture of each state into that folder.
  qt_add_executable(harness_views_tests
    views/tests/main.cpp
    views/tests/window.h
    views/tests/views_tests.cpp
    views/tests/live_window_tests.cpp)
  harness_links_its_own_modules(harness_views_tests)
  target_link_libraries(harness_views_tests PRIVATE harness_testing harness_modelsplugin
    harness_views harness_viewsplugin GTest::gtest Qt6::Test Qt6::Widgets Qt6::Quick
    Qt6::QuickControls2)
  gtest_discover_tests(harness_views_tests
    PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen" TIMEOUT 600)
endif()
