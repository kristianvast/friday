use std::net::SocketAddr;
use std::sync::{Arc, Mutex, PoisonError};

use serde_json::{Value, json};
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::oneshot;

#[derive(Debug, Clone)]
pub(super) struct RecordedCall {
    pub(super) auth: Option<String>,
    pub(super) model: Option<String>,
    pub(super) pot: Option<String>,
    pub(super) stream: Option<bool>,
}

pub(super) struct StubGateway {
    pub(super) addr: SocketAddr,
    calls: Arc<Mutex<Vec<RecordedCall>>>,
    stop: Option<oneshot::Sender<()>>,
}

impl StubGateway {
    pub(super) async fn start() -> Result<Self, String> {
        let listener = TcpListener::bind("127.0.0.1:0")
            .await
            .map_err(|e| e.to_string())?;
        let addr = listener.local_addr().map_err(|e| e.to_string())?;
        let calls = Arc::new(Mutex::new(Vec::new()));
        let (stop_tx, mut stop_rx) = oneshot::channel();
        let recorded = Arc::clone(&calls);

        tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = &mut stop_rx => break,
                    accepted = listener.accept() => {
                        let Ok((stream, _)) = accepted else { break };
                        let log = Arc::clone(&recorded);
                        tokio::spawn(async move {
                            handle_conn(stream, &log).await;
                        });
                    }
                }
            }
        });

        Ok(Self {
            addr,
            calls,
            stop: Some(stop_tx),
        })
    }

    pub(super) fn calls(&self) -> Vec<RecordedCall> {
        self.calls
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
    }
}

impl Drop for StubGateway {
    fn drop(&mut self) {
        if let Some(tx) = self.stop.take() {
            let _stopped = tx.send(());
        }
    }
}

async fn handle_conn(mut stream: TcpStream, calls: &Mutex<Vec<RecordedCall>>) {
    let Some((path, auth, body)) = read_http(&mut stream).await else {
        return;
    };
    let (status, content_type, reply) = if path.starts_with("/v1/token") {
        let payload = json!({
            "id_token": "stub-coding-token",
            "refresh_token": "stub-refresh",
            "expires_in": "3600",
        });
        (200, "application/json", payload.to_string())
    } else if path == "/v1/generate" {
        handle_generate(auth, &body, calls)
    } else {
        (
            404,
            "application/json",
            json!({ "error": { "message": "not found" } }).to_string(),
        )
    };
    let reason = match status {
        200 => "OK",
        429 => "Too Many Requests",
        _ => "Error",
    };
    let head = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        reply.len()
    );
    if stream.write_all(head.as_bytes()).await.is_ok() {
        let _wrote = stream.write_all(reply.as_bytes()).await;
    }
    let _shut = stream.shutdown().await;
}

fn handle_generate(
    auth: Option<String>,
    body: &str,
    calls: &Mutex<Vec<RecordedCall>>,
) -> (u16, &'static str, String) {
    let parsed: Value = serde_json::from_str(body).unwrap_or(Value::Null);
    let model = parsed
        .get("model")
        .and_then(Value::as_str)
        .map(str::to_owned);
    let pot = parsed.get("pot").and_then(Value::as_str).map(str::to_owned);
    let is_stream = parsed.get("stream").and_then(Value::as_bool);
    calls
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .push(RecordedCall {
            auth,
            model,
            pot,
            stream: is_stream,
        });

    if body.contains("TRIGGER_429") {
        return (
            429,
            "application/json",
            json!({ "error": { "message": "Coding budget reached" } }).to_string(),
        );
    }

    let response = json!({
        "candidates": [{
            "content": { "role": "model", "parts": [{ "text": "OK" }] },
            "finishReason": "STOP"
        }],
        "usageMetadata": {
            "promptTokenCount": 1,
            "candidatesTokenCount": 1,
            "totalTokenCount": 2
        }
    });
    if is_stream == Some(true) {
        (200, "text/event-stream", format!("data: {response}\n\n"))
    } else {
        (200, "application/json", response.to_string())
    }
}

async fn read_http(stream: &mut TcpStream) -> Option<(String, Option<String>, String)> {
    let mut raw = Vec::new();
    let mut buf = [0u8; 4096];
    let mut content_len = 0usize;
    let mut header_end: Option<usize> = None;
    while let Ok(n) = stream.read(&mut buf).await {
        if n == 0 {
            break;
        }
        raw.extend_from_slice(buf.get(..n)?);
        if header_end.is_none()
            && let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n")
        {
            header_end = Some(pos + 4);
            let head = String::from_utf8_lossy(raw.get(..pos)?);
            for line in head.lines() {
                if let Some((k, v)) = line.split_once(':')
                    && k.trim().eq_ignore_ascii_case("content-length")
                {
                    content_len = v.trim().parse().unwrap_or(0);
                }
            }
        }
        if let Some(end) = header_end
            && raw.len().saturating_sub(end) >= content_len
        {
            break;
        }
    }
    let end = header_end?;
    let head = String::from_utf8_lossy(raw.get(..end)?).into_owned();
    let body = String::from_utf8_lossy(raw.get(end..)?).into_owned();
    let mut lines = head.lines();
    let path = lines.next()?.split_whitespace().nth(1)?.to_owned();
    let mut auth = None;
    for line in lines {
        if let Some((k, v)) = line.split_once(':')
            && k.trim().eq_ignore_ascii_case("authorization")
        {
            auth = Some(v.trim().to_owned());
        }
    }
    Some((path, auth, body))
}
