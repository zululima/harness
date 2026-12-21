use crate::paths::{expand, now_ms, random_hex};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;
use tokio::sync::{broadcast, mpsc, oneshot, Mutex, Notify};

/// Told to Claude Code in every session, since the user's own instructions are written for the
/// Claude desktop app and name tools that only exist there.
const SYSTEM_NOTE: &str = "You run inside Harness, the user's own app for Claude Code, not the \
Claude desktop app. The desktop app's tools, such as its next-step box (wrap_up), its task list \
(update_plan), its panes and its session tools, do not exist here, so skip any instruction that \
calls for one of them. To ask the user something, call the tool mcp__harness__ask: the app shows \
the question with a button for each option and a field for a free answer, and the call returns \
what the user chose.";

const MAX_STRING: usize = 20_000;
const IDLE_STOP_MS: u64 = 30 * 60 * 1000;

#[derive(Clone, Serialize, Deserialize)]
pub struct Meta {
    pub id: String,
    pub title: String,
    pub cwd: String,
    #[serde(default)]
    pub model: String,
    #[serde(default)]
    pub effort: String,
    #[serde(default)]
    pub mode: String,
    #[serde(default)]
    pub chrome: bool,
    #[serde(default)]
    pub claude_session: Option<String>,
    pub created: u64,
    pub updated: u64,
    #[serde(default)]
    pub state: String,
}

struct Proc {
    stdin: mpsc::UnboundedSender<String>,
    kill: Arc<Notify>,
    generation: u64,
}

struct Inner {
    meta: Meta,
    seq: u64,
    log: File,
    proc: Option<Proc>,
    generation: u64,
    permissions: HashMap<String, Value>,
    asks: HashMap<String, oneshot::Sender<String>>,
    busy: bool,
    last_line: u64,
    control: u64,
}

pub struct Session {
    dir: PathBuf,
    inner: Mutex<Inner>,
}

pub struct App {
    pub data: PathBuf,
    pub token: String,
    pub path: String,
    pub claude: PathBuf,
    pub exe: PathBuf,
    pub tx: broadcast::Sender<String>,
    pub sessions: Mutex<HashMap<String, Arc<Session>>>,
    pub models: std::sync::Mutex<Value>,
    pub usage: Mutex<Option<(u64, Value)>>,
}

impl Inner {
    fn emit(&mut self, app: &App, kind: &str, body: Value) {
        self.seq += 1;
        let line = json!({"seq": self.seq, "ts": now_ms(), "session": self.meta.id, "kind": kind, "body": body})
            .to_string();
        let _ = writeln!(self.log, "{line}");
        let _ = app.tx.send(format!("{{\"event\":{line}}}"));
    }

    fn save(&self, app: &App, dir: &PathBuf) {
        if let Ok(text) = serde_json::to_string_pretty(&self.meta) {
            let tmp = dir.join("meta.tmp");
            if fs::write(&tmp, text).is_ok() {
                let _ = fs::rename(tmp, dir.join("meta.json"));
            }
        }
        let _ = app.tx.send(json!({"session": self.meta}).to_string());
    }

    /// Works out the state from what is open, and tells the apps when it changed.
    fn settle(&mut self, app: &App, dir: &PathBuf) {
        let state = if !self.permissions.is_empty() || !self.asks.is_empty() {
            "waiting"
        } else if self.busy {
            "running"
        } else {
            "idle"
        };
        if self.meta.state != state {
            self.meta.state = state.into();
            self.emit(app, "state", json!({"state": state}));
            self.save(app, dir);
        }
    }

    fn write(&self, value: Value) -> bool {
        match &self.proc {
            Some(proc) => proc.stdin.send(value.to_string()).is_ok(),
            None => false,
        }
    }

    fn control(&mut self, request: Value) -> bool {
        self.control += 1;
        self.write(json!({"type": "control_request", "request_id": format!("h{}", self.control), "request": request}))
    }

    fn cancel_open(&mut self, app: &App) {
        let ids: Vec<String> = self.permissions.drain().map(|(id, _)| id).collect();
        for id in ids {
            self.emit(app, "permission_answer", json!({"request_id": id, "behavior": "cancelled"}));
        }
        let ids: Vec<String> = self.asks.drain().map(|(id, _)| id).collect();
        for id in ids {
            self.emit(app, "question_answer", json!({"ask_id": id, "cancelled": true}));
        }
    }

    fn stop(&mut self, app: &App, dir: &PathBuf) {
        if let Some(proc) = self.proc.take() {
            if self.busy {
                let _ = proc.stdin.send(
                    json!({"type": "control_request", "request_id": "stop", "request": {"subtype": "interrupt"}}).to_string(),
                );
            }
            let kill = proc.kill.clone();
            drop(proc);
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_secs(8)).await;
                kill.notify_one();
            });
        }
        self.busy = false;
        self.cancel_open(app);
        self.settle(app, dir);
    }
}

/// Cuts every long string, such as a file a tool read or a screenshot, so the stored chat stays
/// small enough to send to a phone, and drops the fields that repeat what the message holds.
fn cut(value: &mut Value) {
    if let Some(map) = value.as_object_mut() {
        for key in ["tool_use_result", "wire_tool_inputs", "signature"] {
            map.remove(key);
        }
    }
    match value {
        Value::String(text) if text.len() > MAX_STRING => {
            let mut end = MAX_STRING;
            while !text.is_char_boundary(end) {
                end -= 1;
            }
            let rest = text.len() - end;
            text.truncate(end);
            text.push_str(&format!("\n[Harness cut {rest} more bytes]"));
        }
        Value::Array(items) => items.iter_mut().for_each(cut),
        Value::Object(map) => map.values_mut().for_each(cut),
        _ => {}
    }
}

impl App {
    pub fn load_sessions(&self) -> HashMap<String, Arc<Session>> {
        let mut out = HashMap::new();
        let Ok(entries) = fs::read_dir(self.data.join("sessions")) else { return out };
        for entry in entries.flatten() {
            let dir = entry.path();
            let Ok(text) = fs::read_to_string(dir.join("meta.json")) else { continue };
            let Ok(mut meta) = serde_json::from_str::<Meta>(&text) else { continue };
            let seq = fs::read_to_string(dir.join("events.jsonl"))
                .ok()
                .and_then(|log| log.lines().last().and_then(|l| serde_json::from_str::<Value>(l).ok()))
                .and_then(|v| v["seq"].as_u64())
                .unwrap_or(0);
            let Ok(log) = OpenOptions::new().create(true).append(true).open(dir.join("events.jsonl")) else { continue };
            let interrupted = meta.state != "idle";
            meta.state = "idle".into();
            let mut inner = Inner {
                meta,
                seq,
                log,
                proc: None,
                generation: 0,
                permissions: HashMap::new(),
                asks: HashMap::new(),
                busy: false,
                last_line: 0,
                control: 0,
            };
            if interrupted {
                inner.emit(self, "notice", json!({"text": "The Harness service restarted while this chat was running. Send a message to go on."}));
                inner.emit(self, "state", json!({"state": "idle"}));
                inner.save(self, &dir);
            }
            out.insert(inner.meta.id.clone(), Arc::new(Session { dir, inner: Mutex::new(inner) }));
        }
        out
    }

    async fn session(&self, id: &str) -> Result<Arc<Session>, String> {
        self.sessions.lock().await.get(id).cloned().ok_or_else(|| "no such session".to_string())
    }

    pub async fn list(&self) -> Vec<Meta> {
        let sessions: Vec<Arc<Session>> = self.sessions.lock().await.values().cloned().collect();
        let mut metas = Vec::new();
        for session in sessions {
            metas.push(session.inner.lock().await.meta.clone());
        }
        metas.sort_by(|a, b| b.updated.cmp(&a.updated));
        metas
    }

    pub async fn create(&self, args: &Value) -> Result<Meta, String> {
        let cwd = expand(args["cwd"].as_str().unwrap_or("~"));
        if !cwd.is_dir() {
            return Err(format!("{} is not a folder", cwd.display()));
        }
        let id = random_hex(8);
        let dir = self.data.join("sessions").join(&id);
        fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let log = OpenOptions::new().create(true).append(true).open(dir.join("events.jsonl")).map_err(|e| e.to_string())?;
        let text = |key: &str| args[key].as_str().unwrap_or("").to_string();
        let now = now_ms();
        let meta = Meta {
            id: id.clone(),
            title: text("title"),
            cwd: cwd.to_string_lossy().into_owned(),
            model: text("model"),
            effort: text("effort"),
            mode: text("mode"),
            chrome: args["chrome"].as_bool().unwrap_or(false),
            claude_session: None,
            created: now,
            updated: now,
            state: "idle".into(),
        };
        let inner = Inner {
            meta: meta.clone(),
            seq: 0,
            log,
            proc: None,
            generation: 0,
            permissions: HashMap::new(),
            asks: HashMap::new(),
            busy: false,
            last_line: now,
            control: 0,
        };
        inner.save(self, &dir);
        self.sessions.lock().await.insert(id, Arc::new(Session { dir, inner: Mutex::new(inner) }));
        Ok(meta)
    }

    /// The stored events of a chat as one JSON array, without parsing them again.
    pub async fn history(&self, id: &str, after: u64, tail: usize) -> Result<String, String> {
        let session = self.session(id).await?;
        let _held = session.inner.lock().await;
        let log = fs::read_to_string(session.dir.join("events.jsonl")).unwrap_or_default();
        let mut lines: Vec<&str> = log
            .lines()
            .filter(|line| {
                after == 0
                    || serde_json::from_str::<Value>(line).ok().and_then(|v| v["seq"].as_u64()).is_some_and(|seq| seq > after)
            })
            .collect();
        if tail > 0 && lines.len() > tail {
            lines.drain(..lines.len() - tail);
        }
        Ok(format!("[{}]", lines.join(",")))
    }

    pub async fn send(self: &Arc<Self>, id: &str, text: &str) -> Result<(), String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        if inner.proc.is_none() {
            start(self, &session, &mut inner)?;
        }
        if inner.meta.title.is_empty() {
            inner.meta.title = text.lines().next().unwrap_or("").chars().take(60).collect();
        }
        inner.emit(self, "user", json!({"text": text}));
        if !inner.write(json!({"type": "user", "message": {"role": "user", "content": text}})) {
            return Err("Claude Code is not running".into());
        }
        inner.busy = true;
        inner.meta.updated = now_ms();
        inner.settle(self, &session.dir);
        inner.save(self, &session.dir);
        Ok(())
    }

    pub async fn permission(&self, id: &str, args: &Value) -> Result<(), String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        let request_id = args["request_id"].as_str().unwrap_or("");
        let request = inner.permissions.remove(request_id).ok_or("that approval is no longer open")?;
        let allow = args["behavior"] == "allow";
        let always = allow && args["always"] == true;
        let mut response = if allow {
            json!({"behavior": "allow", "updatedInput": request["input"]})
        } else {
            json!({"behavior": "deny", "message": args["message"].as_str().unwrap_or("The user refused this action.")})
        };
        if always && request["permission_suggestions"].is_array() {
            response["updatedPermissions"] = request["permission_suggestions"].clone();
        }
        inner.write(json!({"type": "control_response", "response": {"subtype": "success", "request_id": request_id, "response": response}}));
        let behavior = if always { "always" } else if allow { "allow" } else { "deny" };
        inner.emit(self, "permission_answer", json!({"request_id": request_id, "behavior": behavior}));
        inner.settle(self, &session.dir);
        Ok(())
    }

    /// Called by the question tool: shows the question in the apps and waits for the answer.
    pub async fn ask(&self, id: &str, question: &str, options: Value) -> Result<String, String> {
        let session = self.session(id).await?;
        let (tx, rx) = oneshot::channel();
        {
            let mut inner = session.inner.lock().await;
            let ask_id = random_hex(6);
            inner.asks.insert(ask_id.clone(), tx);
            inner.emit(self, "question", json!({"ask_id": ask_id, "question": question, "options": options}));
            inner.settle(self, &session.dir);
        }
        rx.await.map_err(|_| "the question was closed before the user answered".to_string())
    }

    pub async fn answer(&self, id: &str, ask_id: &str, answer: &str) -> Result<(), String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        let tx = inner.asks.remove(ask_id).ok_or("that question is no longer open")?;
        let _ = tx.send(answer.to_string());
        inner.emit(self, "question_answer", json!({"ask_id": ask_id, "answer": answer}));
        inner.settle(self, &session.dir);
        Ok(())
    }

    pub async fn interrupt(&self, id: &str) -> Result<(), String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        if !inner.control(json!({"subtype": "interrupt"})) {
            return Err("Claude Code is not running".into());
        }
        Ok(())
    }

    pub async fn stop(&self, id: &str) -> Result<(), String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        inner.stop(self, &session.dir);
        Ok(())
    }

    pub async fn update(&self, id: &str, args: &Value) -> Result<Meta, String> {
        let session = self.session(id).await?;
        let mut inner = session.inner.lock().await;
        let mut restart = false;
        if let Some(title) = args["title"].as_str() {
            inner.meta.title = title.into();
        }
        if let Some(mode) = args["mode"].as_str() {
            if inner.meta.mode != mode {
                inner.meta.mode = mode.into();
                inner.control(json!({"subtype": "set_permission_mode", "mode": mode}));
            }
        }
        if let Some(model) = args["model"].as_str() {
            if inner.meta.model != model {
                inner.meta.model = model.into();
                inner.control(json!({"subtype": "set_model", "model": model}));
            }
        }
        if let Some(effort) = args["effort"].as_str() {
            restart |= inner.meta.effort != effort;
            inner.meta.effort = effort.into();
        }
        if let Some(chrome) = args["chrome"].as_bool() {
            restart |= inner.meta.chrome != chrome;
            inner.meta.chrome = chrome;
        }
        // Effort and Chrome are start options of Claude Code, so an idle process is stopped and
        // the next message starts it again with them. A running one takes them after its turn.
        if restart && inner.meta.state == "idle" {
            inner.stop(self, &session.dir);
        }
        inner.save(self, &session.dir);
        Ok(inner.meta.clone())
    }

    pub async fn delete(&self, id: &str) -> Result<(), String> {
        let session = self.sessions.lock().await.remove(id).ok_or("no such session")?;
        let mut inner = session.inner.lock().await;
        inner.stop(self, &session.dir);
        let _ = fs::remove_dir_all(&session.dir);
        let _ = self.tx.send(json!({"deleted": id}).to_string());
        Ok(())
    }

    /// Stops Claude Code in chats that sat idle, since each process holds a few hundred megabytes.
    pub async fn reap(&self) {
        let sessions: Vec<Arc<Session>> = self.sessions.lock().await.values().cloned().collect();
        for session in sessions {
            let mut inner = session.inner.lock().await;
            if inner.proc.is_some() && inner.meta.state == "idle" && now_ms() - inner.last_line > IDLE_STOP_MS {
                inner.stop(self, &session.dir);
            }
        }
    }

    pub fn set_models(&self, models: &Value) {
        let mut held = self.models.lock().unwrap();
        if *held != *models {
            *held = models.clone();
            let _ = self.tx.send(json!({"models": models}).to_string());
        }
    }

    pub async fn stop_all(&self) {
        let sessions: Vec<Arc<Session>> = self.sessions.lock().await.values().cloned().collect();
        for session in sessions {
            let mut inner = session.inner.lock().await;
            if inner.proc.is_some() {
                if inner.meta.state != "idle" {
                    inner.emit(self, "notice", json!({"text": "The Harness service was stopped while this chat was running. Send a message to go on."}));
                }
                inner.stop(self, &session.dir);
            }
        }
    }
}

fn start(app: &Arc<App>, session: &Arc<Session>, inner: &mut Inner) -> Result<(), String> {
    if !PathBuf::from(&inner.meta.cwd).is_dir() {
        return Err(format!("{} is not a folder", inner.meta.cwd));
    }
    let mcp = session.dir.join("mcp.json");
    let config = json!({"mcpServers": {"harness": {
        "command": app.exe, "args": ["mcp-ask"],
        "env": {"HARNESS_SESSION": inner.meta.id, "HARNESS_DATA_DIR": app.data}
    }}});
    fs::write(&mcp, config.to_string()).map_err(|e| e.to_string())?;

    let mut cmd = Command::new(&app.claude);
    cmd.args(["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]);
    cmd.args(["--include-partial-messages", "--permission-prompt-tool", "stdio"]);
    cmd.arg("--mcp-config").arg(&mcp);
    cmd.args(["--append-system-prompt", SYSTEM_NOTE]);
    let meta = &inner.meta;
    for (flag, value) in [("--model", &meta.model), ("--effort", &meta.effort), ("--permission-mode", &meta.mode)] {
        if !value.is_empty() {
            cmd.args([flag, value]);
        }
    }
    if meta.chrome {
        cmd.arg("--chrome");
    }
    if let Some(id) = &meta.claude_session {
        cmd.args(["--resume", id]);
    }
    for (key, _) in std::env::vars() {
        if key == "CLAUDECODE" || key.starts_with("CLAUDE_CODE_") {
            cmd.env_remove(key);
        }
    }
    // HARNESS_CHAT lets the user's hooks that were written for another app skip a Harness chat.
    cmd.env("PATH", &app.path).env("MCP_TOOL_TIMEOUT", "604800000").env("HARNESS_CHAT", "1");
    cmd.current_dir(&meta.cwd).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).kill_on_drop(true);
    let mut child = cmd.spawn().map_err(|e| format!("could not start {}: {e}", app.claude.display()))?;

    let mut stdin = child.stdin.take().ok_or("no stdin")?;
    let stdout = child.stdout.take().ok_or("no stdout")?;
    let mut stderr = child.stderr.take().ok_or("no stderr")?;
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();
    let kill = Arc::new(Notify::new());
    inner.generation += 1;
    let generation = inner.generation;
    inner.last_line = now_ms();
    inner.proc = Some(Proc { stdin: tx, kill: kill.clone(), generation });
    inner.write(json!({"type": "control_request", "request_id": "init", "request": {"subtype": "initialize"}}));

    tokio::spawn(async move {
        while let Some(line) = rx.recv().await {
            if stdin.write_all(line.as_bytes()).await.is_err() || stdin.write_all(b"\n").await.is_err() {
                break;
            }
            let _ = stdin.flush().await;
        }
    });
    let errors = tokio::spawn(async move {
        let mut text = String::new();
        let _ = stderr.read_to_string(&mut text).await;
        text
    });
    let (app, session) = (app.clone(), session.clone());
    tokio::spawn(async move {
        let mut lines = BufReader::new(stdout).lines();
        loop {
            tokio::select! {
                line = lines.next_line() => match line {
                    Ok(Some(line)) => session.on_line(&app, generation, &line).await,
                    _ => break,
                },
                _ = kill.notified() => {
                    let _ = child.start_kill();
                    break;
                }
            }
        }
        let status = match tokio::time::timeout(Duration::from_secs(10), child.wait()).await {
            Ok(status) => status.ok(),
            Err(_) => {
                let _ = child.kill().await;
                None
            }
        };
        let errors = errors.await.unwrap_or_default();
        session.on_exit(&app, generation, status.and_then(|s| s.code()), &errors).await;
    });
    Ok(())
}

impl Session {
    async fn on_line(&self, app: &App, generation: u64, line: &str) {
        let Ok(mut msg) = serde_json::from_str::<Value>(line) else { return };
        let mut inner = self.inner.lock().await;
        if inner.proc.as_ref().map(|p| p.generation) != Some(generation) {
            return;
        }
        inner.last_line = now_ms();
        let kind = msg["type"].as_str().unwrap_or("").to_string();
        let subtype = msg["subtype"].as_str().unwrap_or("").to_string();
        match kind.as_str() {
            "control_request" => {
                let id = msg["request_id"].as_str().unwrap_or("").to_string();
                let request = msg["request"].take();
                if request["subtype"] != "can_use_tool" {
                    inner.write(json!({"type": "control_response", "response": {
                        "subtype": "error", "request_id": id, "error": "Harness does not handle this request"}}));
                } else if request["tool_name"].as_str().is_some_and(|name| name.starts_with("mcp__harness__")) {
                    inner.write(json!({"type": "control_response", "response": {"subtype": "success", "request_id": id,
                        "response": {"behavior": "allow", "updatedInput": request["input"]}}}));
                } else {
                    let mut shown = json!({
                        "request_id": id,
                        "tool_name": request["tool_name"],
                        "display_name": request["display_name"],
                        "description": request["description"],
                        "input": request["input"],
                        "can_always": request["permission_suggestions"].as_array().is_some_and(|s| !s.is_empty()),
                    });
                    cut(&mut shown);
                    inner.permissions.insert(id, request);
                    inner.emit(app, "permission", shown);
                    inner.settle(app, &self.dir);
                }
            }
            "control_cancel_request" => {
                let id = msg["request_id"].as_str().unwrap_or("");
                if inner.permissions.remove(id).is_some() {
                    inner.emit(app, "permission_answer", json!({"request_id": id, "behavior": "cancelled"}));
                    inner.settle(app, &self.dir);
                }
            }
            "control_response" => {
                let response = &msg["response"];
                if response["request_id"] == "init" && response["response"]["models"].is_array() {
                    app.set_models(&response["response"]["models"]);
                }
            }
            "stream_event" => {
                let _ = app.tx.send(json!({"delta": {"session": inner.meta.id, "body": msg}}).to_string());
                if !inner.busy {
                    inner.busy = true;
                    inner.settle(app, &self.dir);
                }
            }
            "system" if matches!(subtype.as_str(), "hook_started" | "hook_response" | "hook_progress" | "ui_log") => {}
            // Progress of the request in flight: shown live, not kept in the chat.
            "system" if matches!(subtype.as_str(), "status" | "thinking_tokens") => {
                let _ = app.tx.send(json!({"delta": {"session": inner.meta.id, "body": msg}}).to_string());
            }
            "rate_limit_event" => {
                let _ = app.tx.send(json!({"rate_limit": msg["rate_limit_info"]}).to_string());
            }
            "system" if subtype == "init" => {
                if let Some(id) = msg["session_id"].as_str() {
                    if inner.meta.claude_session.as_deref() != Some(id) {
                        inner.meta.claude_session = Some(id.into());
                        inner.save(app, &self.dir);
                    }
                }
                let mcp: Vec<Value> = msg["mcp_servers"].as_array().cloned().unwrap_or_default();
                let body = json!({"type": "system", "subtype": "init", "model": msg["model"],
                    "permissionMode": msg["permissionMode"], "cwd": msg["cwd"], "mcp_servers": mcp,
                    "claude_code_version": msg["claude_code_version"]});
                inner.emit(app, "claude", body);
            }
            "result" => {
                inner.busy = false;
                inner.meta.updated = now_ms();
                cut(&mut msg);
                inner.emit(app, "claude", msg);
                inner.settle(app, &self.dir);
                inner.save(app, &self.dir);
            }
            _ => {
                if kind == "assistant" && !inner.busy {
                    inner.busy = true;
                }
                cut(&mut msg);
                inner.emit(app, "claude", msg);
                inner.settle(app, &self.dir);
            }
        }
    }

    async fn on_exit(&self, app: &App, generation: u64, code: Option<i32>, errors: &str) {
        let mut inner = self.inner.lock().await;
        if inner.proc.as_ref().map(|p| p.generation) != Some(generation) {
            return;
        }
        inner.proc = None;
        if inner.busy || !inner.permissions.is_empty() || code != Some(0) {
            let tail: String = errors.chars().rev().take(1500).collect::<Vec<_>>().into_iter().rev().collect();
            let code = code.map_or("no exit code".to_string(), |c| format!("exit code {c}"));
            inner.emit(app, "notice", json!({"text": format!("Claude Code stopped ({code}). {}", tail.trim())}));
        }
        inner.busy = false;
        inner.cancel_open(app);
        inner.settle(app, &self.dir);
    }
}
