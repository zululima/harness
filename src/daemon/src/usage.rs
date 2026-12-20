use crate::paths::now_ms;
use crate::session::App;
use serde_json::{json, Value};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;

static RUNNING: AtomicBool = AtomicBool::new(false);

/// Reads the plan's limits the way the terminal does, by asking a short-lived Claude Code for
/// `/usage`, and sends them to the apps. No request to a model is made.
pub async fn refresh(app: Arc<App>) {
    if RUNNING.swap(true, Ordering::SeqCst) {
        return;
    }
    let result = tokio::time::timeout(Duration::from_secs(60), read(&app)).await;
    RUNNING.store(false, Ordering::SeqCst);
    let message = match result {
        Ok(Ok(usage)) => {
            *app.usage.lock().await = Some((now_ms(), usage.clone()));
            json!({"usage": usage})
        }
        Ok(Err(error)) => json!({"usage_error": error}),
        Err(_) => json!({"usage_error": "Claude Code did not answer /usage in 60 seconds"}),
    };
    let _ = app.tx.send(message.to_string());
}

async fn read(app: &App) -> Result<Value, String> {
    let mut cmd = Command::new(&app.claude);
    cmd.args(["-p", "--safe-mode", "--no-session-persistence", "--model", "haiku"]);
    cmd.args(["--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]);
    for (key, _) in std::env::vars() {
        if key == "CLAUDECODE" || key.starts_with("CLAUDE_CODE_") {
            cmd.env_remove(key);
        }
    }
    cmd.env("PATH", &app.path).current_dir(&app.data);
    cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).kill_on_drop(true);
    let mut child = cmd.spawn().map_err(|e| e.to_string())?;
    let mut stdin = child.stdin.take().ok_or("no stdin")?;
    let stdout = child.stdout.take().ok_or("no stdout")?;
    let input = concat!(
        r#"{"type":"control_request","request_id":"init","request":{"subtype":"initialize"}}"#,
        "\n",
        r#"{"type":"user","message":{"role":"user","content":"/usage"}}"#,
        "\n"
    );
    stdin.write_all(input.as_bytes()).await.map_err(|e| e.to_string())?;
    let mut lines = BufReader::new(stdout).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        let Ok(msg) = serde_json::from_str::<Value>(&line) else { continue };
        let models = &msg["response"]["response"]["models"];
        if models.is_array() {
            app.set_models(models);
        }
        let limits = &msg["usage_report"]["rate_limits"];
        if limits.is_object() {
            return Ok(json!({"at": now_ms(), "limits": limits["limits"], "extra_usage": limits["extra_usage"]}));
        }
        if msg["type"] == "result" {
            break;
        }
    }
    Err("Claude Code gave no limits for /usage".into())
}
