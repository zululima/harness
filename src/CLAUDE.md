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
- The icon: `swift src/apple/scripts/draw-icon.swift` rewrites every size. After it,
  `swift src/assets/make-images.swift` redraws the README banner and the social preview card.

## Install on the Mac

`ditto src/apple/build/Build/Products/Release/Harness.app /Applications/Harness.app`. The app,
opened from `/Applications`, restarts the service when the copy inside it is newer than the one
running and no chat is running or waiting for an answer;
`/Applications/Harness.app/Contents/MacOS/harnessd install-service` restarts it at once, with no
window.

## Testing the service by hand

`harnessd client` reads requests from stdin and prints every message of the service, as the
comment at the top of `src/daemon/src/client.rs` says. A test copy runs on its own data folder
with `HARNESS_DATA_DIR`, and the app started with that variable set reads that folder and never
installs a service. A test that starts Claude Code stops only the processes it started.

## Rules

- No part reads, stores or sends a login token. Claude Code keeps the login.
- The service listens on 127.0.0.1 only, and every request but `/health` carries its token.
- A change to the messages between the service and the apps goes into `docs/design.md` in the
  same commit.
