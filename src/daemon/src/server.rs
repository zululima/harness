use crate::paths::{self, now_ms};
use crate::session::App;
use crate::usage;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::State;
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::signal::unix::{signal, SignalKind};
use tokio::sync::{broadcast, Mutex};

pub fn run() -> i32 {
    let runtime = tokio::runtime::Runtime::new().expect("cannot start the runtime");
    match runtime.block_on(serve()) {
        Ok(()) => 0,
        Err(error) => {
            eprintln!("harnessd: {error}");
            1
        }
    }
}

async fn serve() -> Result<(), String> {
    let data = paths::data_dir();
    fs::create_dir_all(data.join("sessions")).map_err(|e| format!("{}: {e}", data.display()))?;
    let token_file = data.join("token");
    let token = match fs::read_to_string(&token_file) {
        Ok(token) if token.trim().len() >= 32 => token.trim().to_string(),
        _ => {
            let token = paths::random_hex(32);
            paths::write_private(&token_file, &token).map_err(|e| e.to_string())?;
            token
        }
    };
    let path = paths::login_path();
    let (tx, _) = broadcast::channel(4096);
    let app = Arc::new(App {
        claude: paths::find_claude(&path),
        exe: std::env::current_exe().map_err(|e| e.to_string())?,
        data: data.clone(),
        token,
        path,
        tx,
        sessions: Mutex::new(HashMap::new()),
        models: std::sync::Mutex::new(Value::Null),
        usage: Mutex::new(None),
    });
    let loaded = app.load_sessions();
    eprintln!("harnessd {}: {} chats, Claude Code at {}", env!("CARGO_PKG_VERSION"), loaded.len(), app.claude.display());
    *app.sessions.lock().await = loaded;

    let port = std::env::var("HARNESS_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(paths::DEFAULT_PORT);
    let listener = match TcpListener::bind(("127.0.0.1", port)).await {
        Ok(listener) => listener,
        Err(_) => TcpListener::bind(("127.0.0.1", 0)).await.map_err(|e| e.to_string())?,
    };
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let info = json!({"port": port, "token": app.token, "pid": std::process::id(), "version": env!("CARGO_PKG_VERSION")});
    paths::write_private(&data.join("daemon.json"), &info.to_string()).map_err(|e| e.to_string())?;
    eprintln!("harnessd: listening on 127.0.0.1:{port}");

    let reaper = app.clone();
    tokio::spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(60)).await;
            reaper.reap().await;
        }
    });

    // The first read of the limits also brings the model list, before any chat has started.
    tokio::spawn(crate::usage::refresh(app.clone()));

    // The app compares these with its own copy of this program, to restart an older one, which it
    // puts off while `busy` counts a chat that is running or waiting for an answer.
    let health = json!({
        "ok": true, "name": "harnessd", "version": env!("CARGO_PKG_VERSION"),
        "exe": app.exe.to_string_lossy(), "started": now_ms(),
    });
    let counted = app.clone();
    let router = Router::new()
        .route("/health", get(move || {
            let mut health = health.clone();
            let app = counted.clone();
            async move {
                health["busy"] = json!(app.list().await.iter().filter(|meta| meta.state != "idle").count());
                Json(health)
            }
        }))
        .route("/ws", get(upgrade))
        .route("/ask", post(ask))
        .with_state(app.clone());
    let mut terminate = signal(SignalKind::terminate()).map_err(|e| e.to_string())?;
    tokio::select! {
        served = axum::serve(listener, router) => served.map_err(|e| e.to_string()),
        _ = terminate.recv() => {
            // Logout or an update: tell each Claude Code to stop, so none is left running alone.
            app.stop_all().await;
            tokio::time::sleep(Duration::from_secs(2)).await;
            Ok(())
        }
    }
}

fn authorized(app: &App, headers: &HeaderMap) -> bool {
    let given = headers
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "))
        .unwrap_or("");
    let (a, b) = (given.as_bytes(), app.token.as_bytes());
    a.len() == b.len() && a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

async fn ask(State(app): State<Arc<App>>, headers: HeaderMap, Json(body): Json<Value>) -> Response {
    if !authorized(&app, &headers) {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    let session = body["session"].as_str().unwrap_or("");
    let question = body["question"].as_str().unwrap_or("");
    match app.ask(session, question, body["options"].clone()).await {
        Ok(answer) => Json(json!({"answer": answer})).into_response(),
        Err(error) => (StatusCode::GONE, Json(json!({"error": error}))).into_response(),
    }
}

async fn upgrade(State(app): State<Arc<App>>, headers: HeaderMap, ws: WebSocketUpgrade) -> Response {
    if !authorized(&app, &headers) {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    ws.max_message_size(256 << 20).max_frame_size(256 << 20).on_upgrade(move |socket| client(app, socket))
}

async fn client(app: Arc<App>, mut socket: WebSocket) {
    let mut events = app.tx.subscribe();
    let hello = json!({"hello": {
        "version": env!("CARGO_PKG_VERSION"),
        "home": paths::home(),
        "sessions": app.list().await,
        "models": app.models.lock().unwrap().clone(),
        "usage": app.usage.lock().await.as_ref().map(|(_, usage)| usage.clone()),
    }});
    if socket.send(Message::Text(hello.to_string().into())).await.is_err() {
        return;
    }
    loop {
        let out = tokio::select! {
            incoming = socket.recv() => match incoming {
                Some(Ok(Message::Text(text))) => handle(&app, text.as_str()).await,
                Some(Ok(Message::Close(_))) | Some(Err(_)) | None => break,
                Some(Ok(_)) => continue,
            },
            event = events.recv() => match event {
                Ok(text) => text,
                // The app missed events and reads each open chat's history again.
                Err(broadcast::error::RecvError::Lagged(_)) => json!({"lagged": true}).to_string(),
                Err(broadcast::error::RecvError::Closed) => break,
            },
        };
        if socket.send(Message::Text(out.into())).await.is_err() {
            break;
        }
    }
}

async fn handle(app: &Arc<App>, text: &str) -> String {
    let Ok(msg) = serde_json::from_str::<Value>(text) else {
        return json!({"reply": null, "ok": false, "error": "not JSON"}).to_string();
    };
    let id = msg["id"].clone();
    let session = msg["session"].as_str().unwrap_or("");
    let result: Result<Value, String> = match msg["op"].as_str().unwrap_or("") {
        "list" => Ok(json!({"sessions": app.list().await})),
        "create" => app.create(&msg).await.map(|meta| json!({"session": meta})),
        "history" => {
            let after = msg["after"].as_u64().unwrap_or(0);
            let tail = msg["tail"].as_u64().unwrap_or(0) as usize;
            return match app.history(session, after, tail).await {
                Ok(events) => format!("{{\"reply\":{id},\"ok\":true,\"session\":{},\"events\":{events}}}", json!(session)),
                Err(error) => json!({"reply": id, "ok": false, "error": error}).to_string(),
            };
        }
        "send" => app.send(session, msg["text"].as_str().unwrap_or("")).await.map(|_| json!({})),
        "permission" => app.permission(session, &msg).await.map(|_| json!({})),
        "answer" => app
            .answer(session, msg["ask_id"].as_str().unwrap_or(""), msg["answer"].as_str().unwrap_or(""))
            .await
            .map(|_| json!({})),
        "interrupt" => app.interrupt(session).await.map(|_| json!({})),
        "stop" => app.stop(session).await.map(|_| json!({})),
        "update" => app.update(session, &msg).await.map(|meta| json!({"session": meta})),
        "delete" => app.delete(session).await.map(|_| json!({})),
        "usage" => {
            let cached = app.usage.lock().await.clone();
            let fresh = cached.as_ref().is_some_and(|(at, _)| now_ms() - at < 180_000);
            if !fresh || msg["force"] == true {
                tokio::spawn(usage::refresh(app.clone()));
            }
            Ok(json!({"usage": cached.map(|(_, usage)| usage), "refreshing": !fresh}))
        }
        other => Err(format!("unknown op {other}")),
    };
    match result {
        Ok(Value::Object(mut fields)) => {
            fields.insert("reply".into(), id);
            fields.insert("ok".into(), Value::Bool(true));
            Value::Object(fields).to_string()
        }
        Ok(_) => json!({"reply": id, "ok": true}).to_string(),
        Err(error) => json!({"reply": id, "ok": false, "error": error}).to_string(),
    }
}
