# Installing Harness

What installing Harness puts where on a Mac and on Linux, what it changes and how each part
comes out again. A coding agent such as Claude Code can install or remove it from this page, in
a clone of this repository. There is no release: the apps are built from the clone with the
commands in [CLAUDE.md](CLAUDE.md). The iPhone app builds and runs in the iOS Simulator; its
install on a phone, and the route from the phone to the computers, are not worked out yet.

## What goes where on a Mac

| What | Where | From |
| --- | --- | --- |
| The Mac app | `/Applications/Harness.app`, bundle identifier `io.github.zululima.harness.mac`, 4 MB, with the service `harnessd` in its `Contents/MacOS` | the signed build, `src/apple/build/Build/Products/Release/Harness.app`, copied with `ditto` |
| The service's login start | `~/Library/LaunchAgents/io.github.zululima.harness.daemon.plist`, which starts `harnessd serve` at login and again whenever it ends | written by `harnessd install-service`, which the app runs when it is opened from `/Applications` and no current service answers |
| Chats and the service's files | `~/Library/Application Support/harness` | the service |
| The app's choices for a new chat | the defaults domain `io.github.zululima.harness.mac` | the app |
| The build | `src/daemon/target`, `src/apple/build`, `src/apple/Harness.xcodeproj` and `src/apple/HarnessKit/.build`, git-ignored | cargo, XcodeGen, Xcode and `swift test` |

The app is not sandboxed: it starts the service, which runs Claude Code with the user's own
rights. macOS shows a "Background Items Added" notice when the login start is first written.

## What goes where on Linux

The install is for one user, under `~/.local`, and needs no root. The build needs Rust, CMake,
Ninja, Qt 6.8 or newer with its declarative, WebSockets and SVG modules, Kirigami, the
`org.kde.desktop` style and the Breeze icons, and for the tests GoogleTest. On Arch Linux those
are the packages `rust`, `cmake`, `ninja`, `qt6-base`, `qt6-declarative`, `qt6-websockets`,
`qt6-svg`, `kirigami`, `qqc2-desktop-style`, `breeze-icons` and `gtest`.

| What | Where | From |
| --- | --- | --- |
| The service | `~/.local/bin/harnessd`, 3 MB | `src/daemon/target/release/harnessd`, copied with `install -Dm755` |
| The service's login start | `~/.config/systemd/user/harness.service`, enabled for `default.target`, which starts `harnessd serve` at login and again when it fails | written, enabled and started by `~/.local/bin/harnessd install-service` |
| The app | `~/.local/bin/harness`, 1 MB | `cmake --install src/linux/build-release` |
| The app's menu entry | `~/.local/share/applications/io.github.zululima.harness.desktop` | the same install; `kbuildsycoca6` adds it to Plasma's menu at once |
| The app's icon | `~/.local/share/icons/hicolor/scalable/apps/io.github.zululima.harness.svg` | the same install |
| Chats and the service's files | `~/.local/share/harness`, or `harness` under `XDG_DATA_HOME` when that is set | the service |
| The app's choices for a new chat | `~/.config/harness/harness.conf` | the app, at the first choice made |
| The build | `src/daemon/target`, `src/linux/build` and `src/linux/build-release`, git-ignored | cargo and CMake |

The app never installs or restarts the service: systemd does. After a new build of the service,
the copy and `install-service` are run again, which restarts it. The service writes to the
journal, which `journalctl --user -u harness.service` shows.

## What it changes

Nothing outside the places above. The service listens on 127.0.0.1, port 47615. Claude Code,
which the service runs, writes its own transcripts under `~/.claude/projects` and acts in the
folder of each chat, as it does from a terminal.

## Taking it out of a Mac

- The login start, and the running service with the Claude Code processes it started:
  `/Applications/Harness.app/Contents/MacOS/harnessd uninstall-service`. The chats stay.
- The app: delete `/Applications/Harness.app`.
- The chats: delete `~/Library/Application Support/harness`. Claude Code's own transcripts under
  `~/.claude/projects` stay.
- The app's choices: `defaults delete io.github.zululima.harness.mac`.

## Taking it out of Linux

- The login start, and the running service with the Claude Code processes it started:
  `~/.local/bin/harnessd uninstall-service`, which also deletes the unit file. The chats stay.
- The service and the app: delete `~/.local/bin/harnessd`, `~/.local/bin/harness`, the menu
  entry and the icon named above, then run `kbuildsycoca6`.
- The chats: delete `~/.local/share/harness`. Claude Code's own transcripts under
  `~/.claude/projects` stay.
- The app's choices: delete `~/.config/harness`.
