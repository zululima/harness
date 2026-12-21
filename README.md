<p align="center">
  <img src="src/assets/readme-banner.png" width="520" alt="Harness: a window for Claude Code on your own Claude plan, with chats that keep running, approvals as buttons and the weekly limits">
</p>

Harness is a window for [Claude Code](https://code.claude.com/docs) on your own Claude plan. A
background service on each computer runs the unmodified Claude Code and keeps its chats going
when the window is closed. The apps show a chat as it streams, ask for approvals with buttons
and show the plan's weekly limits. The login stays in Claude Code.

| Part | Where | State |
| --- | --- | --- |
| The service, `harnessd`, in Rust | `src/daemon` | runs on macOS and Linux |
| The Mac app, in Swift | `src/apple` | works |
| The Linux app for KDE, in C++ and Qt 6 | `src/linux` | tested, not yet seen on a screen |
| The iPhone app, a remote for the computers | `src/apple` | simulator only, not on a phone |

[Installing](src/installing.md), [design](src/docs/design.md), [building](src/CLAUDE.md). The
code is under [AGPL-3.0-or-later](LICENSE), the rest under [CC BY-SA 4.0](LICENSE-PROSE).
