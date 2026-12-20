use crate::paths;
use serde_json::{json, Value};
use std::io::{self, BufRead, Read, Write};
use std::net::TcpStream;
use std::sync::{Arc, Mutex};
use std::{env, fs, thread};

/// A small blocking HTTP request to the service on this computer.
pub fn http(method: &str, path: &str, body: Option<&str>) -> Result<(u16, String), String> {
    let file = paths::data_dir().join("daemon.json");
    let info: Value = fs::read_to_string(&file)
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok())
        .ok_or("the Harness service has not run yet")?;
    let port = info["port"].as_u64().ok_or("no port in daemon.json")?;
    let mut stream = TcpStream::connect(("127.0.0.1", port as u16)).map_err(|_| "the Harness service is not running")?;
    let body = body.unwrap_or("");
    let request = format!(
        "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        info["token"].as_str().unwrap_or(""),
        body.len()
    );
    stream.write_all(request.as_bytes()).map_err(|e| e.to_string())?;
    let mut response = String::new();
    stream.read_to_string(&mut response).map_err(|e| e.to_string())?;
    let status = response.split(' ').nth(1).and_then(|code| code.parse().ok()).ok_or("the Harness service closed the connection")?;
    let text = response.split_once("\r\n\r\n").map(|(_, body)| body.to_string()).unwrap_or_default();
    Ok((status, text))
}

fn ask(args: &Value) -> Result<String, String> {
    let session = env::var("HARNESS_SESSION").map_err(|_| "HARNESS_SESSION is not set")?;
    let body = json!({"session": session, "question": args["question"], "options": args["options"]}).to_string();
    let (status, text) = http("POST", "/ask", Some(&body))?;
    let reply: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
    match (status, reply["answer"].as_str()) {
        (200, Some(answer)) => Ok(answer.to_string()),
        _ => Err(reply["error"].as_str().unwrap_or("the question got no answer").to_string()),
    }
}

/// The question tool, as an MCP server on stdin and stdout that Claude Code starts in each chat.
pub fn run() -> i32 {
    let out = Arc::new(Mutex::new(io::stdout()));
    let reply = |out: &Arc<Mutex<io::Stdout>>, id: &Value, result: Value| {
        let mut out = out.lock().unwrap();
        let _ = writeln!(out, "{}", json!({"jsonrpc": "2.0", "id": id, "result": result}));
        let _ = out.flush();
    };
    for line in io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        let Ok(msg) = serde_json::from_str::<Value>(&line) else { continue };
        let id = msg["id"].clone();
        if id.is_null() {
            continue;
        }
        match msg["method"].as_str().unwrap_or("") {
            "initialize" => {
                let version = msg["params"]["protocolVersion"].as_str().unwrap_or("2025-06-18");
                let result = json!({"protocolVersion": version, "capabilities": {"tools": {}},
                    "serverInfo": {"name": "harness", "version": env!("CARGO_PKG_VERSION")}});
                reply(&out, &id, result);
            }
            "tools/list" => reply(&out, &id, json!({"tools": [{
                "name": "ask",
                "description": "Ask the user a question and wait for the answer. The app shows the question with a button for each option and a field for a free answer. Use it for a decision or a fact only the user has.",
                "inputSchema": {"type": "object", "required": ["question"], "properties": {
                    "question": {"type": "string", "description": "The question, complete without the text around it"},
                    "options": {"type": "array", "items": {"type": "string"}, "description": "Up to 6 short answers, the recommended one first"}
                }}
            }]})),
            "tools/call" => {
                let (out, args) = (out.clone(), msg["params"]["arguments"].clone());
                thread::spawn(move || {
                    let (text, failed) = match ask(&args) {
                        Ok(answer) => (answer, false),
                        Err(error) => (format!("No answer: {error}."), true),
                    };
                    reply(&out, &id, json!({"content": [{"type": "text", "text": text}], "isError": failed}));
                });
            }
            "ping" => reply(&out, &id, json!({})),
            _ => {
                let mut out = out.lock().unwrap();
                let _ = writeln!(out, "{}", json!({"jsonrpc": "2.0", "id": id, "error": {"code": -32601, "message": "method not found"}}));
                let _ = out.flush();
            }
        }
    }
    0
}
