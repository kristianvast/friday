use std::sync::Arc;
use std::time::Duration;

use serde_json::{Value, json};
use tokio::io::AsyncWriteExt as _;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::oneshot;

use crate::account::{Account, AccountError, CloudRequest};
use crate::log::Log;

use super::wire::{
    ParsedRequest, constant_time_eq, ends_sse_event, parse_route, query_param, read_request,
    response_head,
};
use super::{CloudCodingError, MODELS};

const GATEWAY_TIMEOUT: Duration = Duration::from_secs(600);

pub(super) async fn spawn_server(
    account: Arc<Account>,
    secret: String,
    port: u16,
) -> Result<(u16, oneshot::Sender<()>), CloudCodingError> {
    let listener = match TcpListener::bind(("127.0.0.1", port)).await {
        Ok(listener) => listener,
        Err(err) if port != 0 => {
            Log::write(&format!(
                "cloud coding: port {port} unavailable ({err}), using a free port"
            ));
            TcpListener::bind(("127.0.0.1", 0))
                .await
                .map_err(|source| CloudCodingError::Bind { port: 0, source })?
        }
        Err(source) => return Err(CloudCodingError::Bind { port, source }),
    };
    let bound_port = listener
        .local_addr()
        .map_err(|source| CloudCodingError::Bind { port, source })?
        .port();
    let (stop_tx, mut stop_rx) = oneshot::channel();
    let secret = Arc::new(secret);

    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = &mut stop_rx => break,
                accepted = listener.accept() => {
                    let Ok((stream, _)) = accepted else { break };
                    let acc = Arc::clone(&account);
                    let key = Arc::clone(&secret);
                    tokio::spawn(async move {
                        serve_connection(stream, &acc, &key).await;
                    });
                }
            }
        }
    });

    Ok((bound_port, stop_tx))
}

async fn serve_connection(mut stream: TcpStream, account: &Account, secret: &str) {
    let Some(req) = read_request(&mut stream).await else {
        let _shut = stream.shutdown().await;
        return;
    };
    handle_request(&mut stream, &req, account, secret).await;
    let _shut = stream.shutdown().await;
}

async fn handle_request(
    stream: &mut TcpStream,
    req: &ParsedRequest,
    account: &Account,
    secret: &str,
) {
    let (path, query) = req.target.split_once('?').unwrap_or((&req.target, ""));
    let Some((model, is_stream)) = parse_route(&req.method, path) else {
        send_error(stream, 404, "Not found").await;
        return;
    };
    let supplied_key = req
        .headers
        .get("x-goog-api-key")
        .map(String::as_str)
        .or_else(|| query_param(query, "key"));
    if !supplied_key.is_some_and(|k| constant_time_eq(k.as_bytes(), secret.as_bytes())) {
        send_error(stream, 401, "Wrong or missing key").await;
        return;
    }
    if !MODELS.iter().any(|entry| entry.id == model) {
        send_error(
            stream,
            404,
            &format!("{model} is not on Friday Cloud for coding"),
        )
        .await;
        return;
    }
    let Ok(body_json) = serde_json::from_slice::<Value>(&req.body) else {
        send_error(stream, 400, "Expected a JSON body").await;
        return;
    };
    if !body_json.is_object() {
        send_error(stream, 400, "Expected a JSON body").await;
        return;
    }
    let payload = match serde_json::to_vec(&json!({
        "model": model,
        "body": body_json,
        "stream": is_stream,
        "pot": "coding",
    })) {
        Ok(bytes) => bytes,
        Err(err) => {
            send_error(stream, 500, &err.to_string()).await;
            return;
        }
    };

    if !is_stream {
        let cloud_req = CloudRequest::post("generate", Some(&payload), GATEWAY_TIMEOUT);
        match account.request(&cloud_req).await {
            Ok(reply) => {
                let head = response_head(200, "application/json", Some(reply.len()));
                if stream.write_all(head.as_bytes()).await.is_ok() {
                    let _written = stream.write_all(&reply).await;
                }
            }
            Err(err) => send_account_error(stream, &err).await,
        }
        return;
    }

    match account.stream("generate", &payload, GATEWAY_TIMEOUT).await {
        Ok(mut response) => {
            let head = response_head(200, "text/event-stream", None);
            if stream.write_all(head.as_bytes()).await.is_err() {
                return;
            }
            let mut event = Vec::new();
            while let Ok(Some(chunk)) = response.chunk().await {
                for byte in chunk {
                    event.push(byte);
                    if byte == b'\n' && ends_sse_event(&event) {
                        if stream.write_all(&event).await.is_err() {
                            return;
                        }
                        event.clear();
                    }
                }
            }
            if !event.is_empty() {
                let _written = stream.write_all(&event).await;
            }
        }
        Err(err) => send_account_error(stream, &err).await,
    }
}

async fn send_account_error(stream: &mut TcpStream, err: &AccountError) {
    let status = match err {
        AccountError::ServiceError { status, .. } => *status,
        _ => 502,
    };
    send_error(stream, status, &err.to_string()).await;
}

async fn send_error(stream: &mut TcpStream, status: u16, message: &str) {
    let status_name = if status == 429 {
        "RESOURCE_EXHAUSTED"
    } else {
        "FAILED_PRECONDITION"
    };
    let body = serde_json::to_vec(&json!({
        "error": {
            "code": status,
            "message": message,
            "status": status_name,
        }
    }))
    .unwrap_or_default();
    let head = response_head(status, "application/json", Some(body.len()));
    if stream.write_all(head.as_bytes()).await.is_ok() {
        let _written = stream.write_all(&body).await;
    }
}
