use crate::paths;
use futures_util::{SinkExt, StreamExt};
use serde_json::Value;
use std::io::{self, BufRead};
use std::time::Duration;
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::Message;

/// A plain client for scripts and for checking the service by hand. Each line on stdin is one of
///   a JSON request, sent as it is
///   sleep <seconds>
///   wait <text>     go on once a message from the service holds that text (2 minutes at most)
/// and every message from the service is printed as a line.
pub fn run() -> i32 {
    let runtime = tokio::runtime::Runtime::new().expect("cannot start the runtime");
    runtime.block_on(async {
        let file = paths::data_dir().join("daemon.json");
        let Some(info) = std::fs::read_to_string(&file).ok().and_then(|t| serde_json::from_str::<Value>(&t).ok()) else {
            eprintln!("harnessd: the service has not run yet");
            return 1;
        };
        let mut request = format!("ws://127.0.0.1:{}/ws", info["port"]).into_client_request().unwrap();
        let bearer = format!("Bearer {}", info["token"].as_str().unwrap_or(""));
        request.headers_mut().insert("Authorization", bearer.parse().unwrap());
        let Ok((socket, _)) = tokio_tungstenite::connect_async(request).await else {
            eprintln!("harnessd: the service is not running");
            return 1;
        };
        let (mut sink, mut stream) = socket.split();
        let (tx, mut rx) = mpsc::unbounded_channel::<String>();
        tokio::spawn(async move {
            while let Some(Ok(message)) = stream.next().await {
                if let Message::Text(text) = message {
                    println!("{text}");
                    let _ = tx.send(text.to_string());
                }
            }
        });
        let (line_tx, mut lines) = mpsc::unbounded_channel::<String>();
        std::thread::spawn(move || {
            for line in io::stdin().lock().lines().map_while(Result::ok) {
                if line_tx.send(line).is_err() {
                    break;
                }
            }
        });
        while let Some(line) = lines.recv().await {
            if let Some(seconds) = line.strip_prefix("sleep ") {
                tokio::time::sleep(Duration::from_secs_f64(seconds.trim().parse().unwrap_or(1.0))).await;
            } else if let Some(text) = line.strip_prefix("wait ") {
                let found = tokio::time::timeout(Duration::from_secs(120), async {
                    while let Some(message) = rx.recv().await {
                        if message.contains(text) {
                            return true;
                        }
                    }
                    false
                })
                .await;
                if found != Ok(true) {
                    eprintln!("harnessd: no message held {text}");
                    return 1;
                }
            } else if !line.trim().is_empty() && sink.send(Message::Text(line.into())).await.is_err() {
                return 1;
            }
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
        0
    })
}
