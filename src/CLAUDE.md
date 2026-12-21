# Harness

What each part is and how they talk is in [docs/design.md](docs/design.md). What an install puts
where is in [installing.md](installing.md).

## Build and test

Paths are given from the repository's root. `cargo` on the Mac needs
`PATH=/opt/homebrew/opt/rustup/bin:$PATH`.

- The service: `cargo build --release` in `src/daemon`. No warnings.
- The shared Swift code: `swift test` in `src/apple/HarnessKit`. One of its tests runs a real chat
  on the Claude plan, on the model haiku at low effort, and only when `HARNESS_TEST_DATA` names
  the data folder of a running test copy of the service, started as
  `HARNESS_DATA_DIR=<folder> HARNESS_PORT=0 src/daemon/target/debug/harnessd serve`.
  `HARNESS_TEST_SHOT=<file.png>` also writes a picture of that chat's rows.
- The Mac app, after the release build of the service, which rides inside it: in `src/apple`,
  `xcodegen generate`, then `xcodebuild -project Harness.xcodeproj -scheme Harness
  -configuration Release -derivedDataPath build CODE_SIGN_STYLE=Manual
  CODE_SIGN_IDENTITY=<identity> DEVELOPMENT_TEAM=<team> build`. The identity and team stay out
  of the repository.
- The iPhone app, for the iOS Simulator, which needs no signing: in `src/apple`, `xcodegen
  generate`, then `xcodebuild -project Harness.xcodeproj -scheme HarnessPhone -destination
  'platform=iOS Simulator,name=<simulator>' -derivedDataPath build build`. The scheme builds the
  app, its widget extension `HarnessPhoneWidgets` with the Lock Screen button, and the window
  tests.
- The iPhone app's window tests, after `cargo build` in `src/daemon`:
  `src/apple/scripts/phone-tests.sh <simulator name or UDID> [folder for pictures]`. It starts
  a test copy of the service, types and taps through the app in the simulator with no window,
  deletes its chats and stops that copy. One of the two tests runs a real chat on the Claude
  plan, on the model haiku at low effort; `-only-testing:HarnessPhoneUITests/PhoneTests/<test>`
  after the folder runs one test. The simulator stays booted: `xcrun simctl shutdown <UDID>`.
- The icon: `swift src/apple/scripts/draw-icon.swift` rewrites every size. After it,
  `swift src/assets/make-images.swift` redraws the README banner and the social preview card.
  The Linux icon, `src/linux/app/io.github.zululima.harness.svg`, is written by hand from the
  same numbers.
- The Linux app: `cmake -S src/linux -B src/linux/build -G Ninja`, then
  `cmake --build src/linux/build`. No warnings from CMake or the compiler.
  `cmake --build src/linux/build --target harness_views_qmllint harness_models_qmllint` lints
  the QML and prints nothing when it is clean.
- The Linux tests: `ctest --test-dir src/linux/build`. The models are tested without a window
  against a stand-in for the service, `models/tests/fake_service.cpp`, and the views in a
  window on Qt's offscreen platform, which the tests click and read. Two tests run a real chat
  on the Claude plan, on the model haiku at low effort, and only when `HARNESS_TEST_DATA` names
  the data folder of a running test copy of the service: `harness_models_tests
  --gtest_filter='LiveTests.*'` through the models and `harness_views_tests
  --gtest_filter='LiveWindowTests.*'` typed and clicked through the window, both in
  `src/linux/build` with `QT_QPA_PLATFORM=offscreen`. `HARNESS_VIEW_SHOTS=<folder>` also writes
  pictures of the window as the view tests go.

## Install on the Mac

`ditto src/apple/build/Build/Products/Release/Harness.app /Applications/Harness.app`. The app,
opened from `/Applications`, restarts the service when the copy inside it is newer than the one
running and no chat is running or waiting for an answer;
`/Applications/Harness.app/Contents/MacOS/harnessd install-service` restarts it at once, with no
window.

## Install on Linux

The service: `install -Dm755 src/daemon/target/release/harnessd ~/.local/bin/harnessd`, then
`~/.local/bin/harnessd install-service`, which writes the systemd user unit and restarts the
service at once. The restart ends the Claude Code process of every chat that runs. The app:
`cmake -S src/linux -B src/linux/build-release -G Ninja -DCMAKE_BUILD_TYPE=Release
-DCMAKE_INSTALL_PREFIX=$HOME/.local -DHARNESS_BUILD_TESTS=OFF`, then `cmake --build
src/linux/build-release`, `cmake --install src/linux/build-release` and `kbuildsycoca6`.

## Testing the service by hand

`harnessd client` reads requests from stdin and prints every message of the service, as the
comment at the top of `src/daemon/src/client.rs` says. A test copy runs on its own data folder
with `HARNESS_DATA_DIR`, and the app started with that variable set reads that folder and never
installs a service. A test that starts Claude Code stops only the processes it started.

## Rules

- No part reads, stores or sends a login token. Claude Code keeps the login.
- The service listens on 127.0.0.1 only, and every request but `/health` carries its token.
  The iPhone app reaches a computer through a route to that address, never a wider one.
- A change to the messages between the service and the apps goes into `docs/design.md` in the
  same commit.
- The Linux app is laid out in `src/linux` as `models`, tested without a window, `views` in
  QML with Kirigami, and `app`. It never installs or restarts the service.
