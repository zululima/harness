# Design

## The parts

- **The service**, `harnessd` (`src/daemon`), runs on each computer from login on. For each
  active chat it runs one Claude Code process, the installed `claude` unmodified, talks to it in
  JSON lines over stdin and stdout, and stores everything a chat said. Claude Code stays signed
  in on the user's plan as it is in the terminal, and loads the user's settings, hooks, skills
  and MCP servers.
- **The apps** hold no chat state of their own. They connect to the service over a WebSocket,
  read a chat's stored events and follow the new ones. The Mac app is `src/apple/Harness`, the
  iPhone app `src/apple/HarnessPhone`, and the code the two share is the Swift package
  `src/apple/HarnessKit`. The Linux app for KDE is `src/linux`, in C++ and Qt 6 with Kirigami.

## How the service starts Claude Code

```text
claude -p --input-format stream-json --output-format stream-json --verbose
  --include-partial-messages --permission-prompt-tool stdio
  --mcp-config <chat folder>/mcp.json --append-system-prompt <note>
  [--model <id>] [--effort <level>] [--permission-mode <mode>] [--chrome] [--resume <id>]
```

It runs in the chat's folder with the PATH of a login shell and with `HARNESS_CHAT=1` in its
environment, which every hook it runs inherits, so a hook can tell a Harness chat from any other
Claude Code session. `--permission-prompt-tool stdio` makes Claude Code send each approval as a
`control_request` of subtype `can_use_tool`, which the service stores, hands to the apps and
answers with `allow` or `deny`. The MCP config names one server, `harnessd mcp-ask`, whose tool
`ask` puts a question with options to the user through the service's `POST /ask`. A process idle
for 30 minutes is stopped, and the next message starts it again with `--resume` and the
conversation id Claude Code gave.

The plan's weekly limits come from `/usage` sent to a short-lived process started with
`--safe-mode --no-session-persistence --model haiku`, which answers without a model request.
The same process gives the list of models.

## What the service keeps

In its data folder, `~/Library/Application Support/harness` on macOS and
`$XDG_DATA_HOME/harness` or `~/.local/share/harness` on Linux, or the folder
`HARNESS_DATA_DIR` names:

- `token`: the secret every request carries, readable by its owner only.
- `daemon.json`: the port, the token, the process id and the version of the running service,
  readable by its owner only. The apps and `harnessd client` find the service through it.
- `sessions/<id>/meta.json`, `events.jsonl` and `mcp.json`: a chat's settings, its events one
  per line, and its MCP config.
- `harnessd.log`.

Claude Code keeps its own transcript of each conversation under `~/.claude/projects`.

## The service's address

It listens on 127.0.0.1, on the port `HARNESS_PORT` names or 47615 (0 picks a free one).

- `GET /health`, no token: `{ok, name: "harnessd", version, exe, started, busy}`, where `busy`
  counts the chats that are running or waiting for an answer.
- `GET /ws` with `Authorization: Bearer <token>`: the WebSocket below.
- `POST /ask` with the token: used by `harnessd mcp-ask`, answers once the user has.

## Messages on the WebSocket

All are JSON text frames. The service opens with
`{"hello": {version, home, sessions, models, usage}}`.

A request is `{"id": n, "op": "...", ...}` and gets `{"reply": n, "ok": true, ...}` or
`{"reply": n, "ok": false, "error": "..."}`.

| op | fields | reply |
| --- | --- | --- |
| `list` | | `sessions` |
| `create` | `cwd`, and optionally `title`, `model`, `effort`, `mode`, `chrome` | `session` |
| `history` | `session`, and optionally `after` (a seq) or `tail` (a count) | `events` |
| `send` | `session`, `text` | |
| `permission` | `session`, `request_id`, `behavior` (`allow` or `deny`), optionally `message`, `always` | |
| `answer` | `session`, `ask_id`, `answer` | |
| `interrupt` | `session`: stops the turn | |
| `stop` | `session`: stops the Claude Code process | |
| `update` | `session`, and any of `title`, `model`, `mode`, `effort`, `chrome` | `session` |
| `delete` | `session` | |
| `usage` | optionally `force` | `usage`, `refreshing` |

A session is `{id, title, cwd, model, effort, mode, chrome, claude_session, created, updated,
state}`. An empty `model`, `effort` or `mode` means Claude Code's own default, and `state` is
`idle`, `running` or `waiting`, the last while an approval or a question waits for the user.

The service sends these on its own:

| message | when |
| --- | --- |
| `{"event": {seq, ts, session, kind, body}}` | an event was stored |
| `{"delta": {session, body}}` | a piece of a streaming reply, not stored |
| `{"session": meta}` | a chat was created or changed |
| `{"deleted": id}` | a chat was deleted |
| `{"usage": {at, limits, extra_usage}}`, `{"usage_error": text}` | the limits were read |
| `{"models": [...]}` | the list of models changed |
| `{"rate_limit": ...}` | Claude Code reported a rate limit |
| `{"lagged": true}` | this client missed messages and should read `history` again |

An event's `kind` is `user` (`{text}`), `claude` (a line Claude Code printed: `assistant`,
`user` with tool results, `system`, `result`), `permission`, `permission_answer`, `question`,
`question_answer`, `state` or `notice`. A `claude` body whose `parent_tool_use_id` is not null
comes from a subagent.

## The iPhone app

The iPhone app is a remote for the computers and runs nothing itself. It keeps a list of
computers, each an entry with a name, an address, a port, whether the route is encrypted with
TLS, and that computer's token. The entries are saved in the app's defaults and each token in
the iPhone's keychain, readable only while the phone is unlocked and never part of a backup to
another device. For each entry it opens the same WebSocket as the other apps,
`ws://<address>:<port>/ws` or `wss://` with TLS, and only while the app is on screen.

The service listens on 127.0.0.1 only, so the address of an entry is that of a route to the
computer, such as a private network's proxy to port 47615, and never the service itself. Which
route that is has not been decided, and the app does not depend on the choice. The service
checks neither the `Host` nor the `Origin` header, so a proxy can pass a request on as it is.

The app answers two links of the scheme `harness`:

- `harness://search` opens the empty text field. What is typed there is sent with `create` as a
  new chat, in the home folder the service's `hello` names unless another folder is picked, on
  the computer picked last. The Lock Screen widget opens this link, and the control for the
  Lock Screen, the Control Center and the Action button does the same through the app.
- `harness://pair?name=<name>&host=<address>&port=<port>&tls=1&token=<token>` opens the form
  for a new entry filled in, and nothing is saved before Save is tapped. `port` and `tls` may
  be left out, for 47615 and no TLS. A link holds the token, so it is shown only where the phone
  can read it, such as a QR code on the computer's own screen.

## Known gaps

- The iPhone app follows a chat only while it is on screen: it sends no notification when a
  turn ends or an approval waits, and it loads a chat's whole history when the chat is opened.
- Every app of one computer shares that service's one token, so taking a lost phone's access
  away means a new token for every app: delete the file `token` and restart the service.

- A service killed outright, with SIGKILL, leaves its Claude Code processes running until they
  end by themselves. A SIGTERM stops them first.
- The user's hooks run in a Harness chat as in any Claude Code session. A hook written for the
  Claude desktop app, such as a Stop hook that asks for its next-step box, sends a turn back for
  something Harness does not have, unless the hook itself exits when `HARNESS_CHAT` is set.
