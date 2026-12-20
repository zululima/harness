# Installing Harness

What installing Harness puts where on a Mac, what it changes and how each part comes out again.
A coding agent such as Claude Code can install or remove it from this page, in a clone of this
repository. There is no release: the app is built from the clone with the commands in
[CLAUDE.md](CLAUDE.md). Linux and the iPhone have no app yet.

## What goes where

| What | Where | From |
| --- | --- | --- |
| The Mac app | `/Applications/Harness.app`, bundle identifier `io.github.zululima.harness.mac`, 4 MB, with the service `harnessd` in its `Contents/MacOS` | the signed build, `src/apple/build/Build/Products/Release/Harness.app`, copied with `ditto` |
| The service's login start | `~/Library/LaunchAgents/io.github.zululima.harness.daemon.plist`, which starts `harnessd serve` at login and again whenever it ends | written by `harnessd install-service`, which the app runs when it is opened from `/Applications` and no current service answers |
| Chats and the service's files | `~/Library/Application Support/harness` | the service |
| The app's choices for a new chat | the defaults domain `io.github.zululima.harness.mac` | the app |
| The build | `src/daemon/target`, `src/apple/build`, `src/apple/Harness.xcodeproj` and `src/apple/HarnessKit/.build`, git-ignored | cargo, XcodeGen, Xcode and `swift test` |

The app is not sandboxed: it starts the service, which runs Claude Code with the user's own
rights. macOS shows a "Background Items Added" notice when the login start is first written.

## What it changes

Nothing outside the places above. The service listens on 127.0.0.1, port 47615. Claude Code,
which the service runs, writes its own transcripts under `~/.claude/projects` and acts in the
folder of each chat, as it does from a terminal.

## Taking it out

- The login start, and the running service with the Claude Code processes it started:
  `/Applications/Harness.app/Contents/MacOS/harnessd uninstall-service`. The chats stay.
- The app: delete `/Applications/Harness.app`.
- The chats: delete `~/Library/Application Support/harness`. Claude Code's own transcripts under
  `~/.claude/projects` stay.
- The app's choices: `defaults delete io.github.zululima.harness.mac`.
