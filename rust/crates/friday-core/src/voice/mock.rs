use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::Duration;

use friday_setup::platform::Platform;
use friday_setup::tools::{DeclarationOptions, declarations};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use thiserror::Error;
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;
use tokio_tungstenite::tungstenite::handshake::server::{ErrorResponse, Request, Response};
use tokio_tungstenite::tungstenite::{Error as WsError, Message};
use tokio_tungstenite::{WebSocketStream, accept_hdr_async};

use crate::account::{AccountConfig, SealedTransport, SystemClock, TokenExchanger};
use crate::{Account, AccountError, CoreError, FridayHome, Settings};

use super::mock_turn::caller;
use super::{CommandError, LiveOptions, LiveSession};

const IDENTITY: &str = "test:live:live@example.invalid";
const BOUND: Duration = Duration::from_secs(8);
pub(super) type MockSocket = WebSocketStream<TcpStream>;

#[derive(Debug, Error)]
pub(super) enum MockError {
    #[error("mock socket I/O failed")]
    Io(#[from] std::io::Error),
    #[error("mock settings could not be loaded")]
    Settings(#[from] CoreError),
    #[error("mock account could not be loaded")]
    Account(#[from] AccountError),
    #[error("mock WebSocket error")]
    Socket(#[from] Box<WsError>),
    #[error("mock saw a non-JSON message")]
    Json(#[from] serde_json::Error),
    #[error("unexpected Live message or event: {0}")]
    Unexpected(&'static str),
    #[error("sending a Live command failed")]
    Command(#[from] CommandError),
}

pub(super) fn account(
    home: &FridayHome,
    listener: &TcpListener,
) -> Result<Arc<Account>, MockError> {
    let url = format!("http://{}", listener.local_addr()?);
    let settings = Arc::new(Settings::load(
        home,
        BTreeMap::from([
            ("contextURL".to_owned(), url.clone()),
            ("contextTestIdentity".to_owned(), IDENTITY.to_owned()),
        ]),
    )?);
    settings.set_custom_gateway_url(&url)?;
    let config = AccountConfig {
        file: home.join("account.json"),
        test_overrides: true,
        sealed: SealedTransport::with_services(Vec::new(), None)?,
        token_exchanger: TokenExchanger::default_firebase()?,
        clock: Arc::new(SystemClock),
        on_change: None,
    };
    Ok(Arc::new(Account::with_config(settings, config)))
}

pub(super) fn options() -> LiveOptions {
    LiveOptions {
        instruction: "fixture instruction".to_owned(),
        declarations: declarations(&DeclarationOptions::voice(Platform::Mac)),
        voice: friday_setup::config::VOICES
            .first()
            .copied()
            .unwrap_or_default()
            .to_owned(),
        spoken_language: "en".to_owned(),
        holds_turns: true,
    }
}

pub(super) async fn accept(listener: &TcpListener) -> Result<MockSocket, MockError> {
    let (stream, _) = listener.accept().await?;
    accept_hdr_async(stream, |request: &Request, response: Response| {
        if request
            .uri()
            .path_and_query()
            .is_some_and(|path| path.as_str() == "/v1/live")
            && request
                .headers()
                .get("authorization")
                .and_then(|auth| auth.to_str().ok())
                == Some(concat!("Bearer ", "test:live:live@example.invalid"))
        {
            Ok(response)
        } else {
            let mut denied = ErrorResponse::new(Some("unexpected upgrade".to_owned()));
            *denied.status_mut() = tokio_tungstenite::tungstenite::http::StatusCode::FORBIDDEN;
            Err(denied)
        }
    })
    .await
    .map_err(Box::new)
    .map_err(Into::into)
}

pub(super) async fn read_json(
    socket: &mut MockSocket,
    expected: Value,
    label: &'static str,
) -> Result<(), MockError> {
    let Some(Ok(Message::Text(text))) = socket.next().await else {
        return Err(MockError::Unexpected(label));
    };
    check(
        serde_json::from_str::<Value>(text.as_str())? == expected,
        label,
    )
}

pub(super) async fn send(socket: &mut MockSocket, message: Message) -> Result<(), MockError> {
    socket
        .send(message)
        .await
        .map_err(Box::new)
        .map_err(Into::into)
}

pub(super) fn text(json: &Value) -> Message {
    Message::Text(json.to_string().into())
}

pub(super) fn check(condition: bool, label: &'static str) -> Result<(), MockError> {
    if condition {
        Ok(())
    } else {
        Err(MockError::Unexpected(label))
    }
}

async fn gateway(listener: &TcpListener) -> Result<(), MockError> {
    let mut socket = accept(listener).await?;
    read_json(&mut socket, json!({"setup":{
        "model":"models/gemini-live-1",
        "generationConfig":{"responseModalities":["AUDIO"],"speechConfig":{
            "voiceConfig":{"prebuiltVoiceConfig":{"voiceName":"Aoede"}},"languageCode":"en-US"
        }},
        "systemInstruction":{"parts":[{"text":"fixture instruction"}]},
        "tools":[{"googleSearch":{}},{"functionDeclarations":declarations(&DeclarationOptions::voice(Platform::Mac))}],
        "inputAudioTranscription":{"languageCodes":["en-US"]},
        "outputAudioTranscription":{},"contextWindowCompression":{"slidingWindow":{}},"sessionResumption":{},
        "realtimeInputConfig":{"automaticActivityDetection":{"silenceDurationMs":30000}}
    }}), "Swift setup fixture").await?;
    send(&mut socket, text(&json!({"setupComplete":{}}))).await?;
    read_json(
        &mut socket,
        json!({"realtimeInput":{"text":"Hello"}}),
        "text turn",
    )
    .await?;
    read_json(
        &mut socket,
        json!({"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":"AQD//w=="}}}),
        "input PCM",
    )
    .await?;
    read_json(&mut socket, json!({"clientContent":{"turns":[{"role":"user","parts":[{"text":"remember"}]}],"turnComplete":false}}), "context before activity").await?;
    send(
        &mut socket,
        text(&json!({"voiceActivity":{"type":"ACTIVITY_START"}})),
    )
    .await?;
    read_json(
        &mut socket,
        json!({"realtimeInput":{"audioStreamEnd":true}}),
        "deferred audio stream end",
    )
    .await?;
    send(
        &mut socket,
        text(&json!({
            "voiceActivity":{"type":"ACTIVITY_END"},
            "toolCall":{"functionCalls":[{"id":"call-1","name":"look_at_screen","args":{}}]},
            "serverContent":{"inputTranscription":{"text":"Look"}}
        })),
    )
    .await?;
    read_json(
        &mut socket,
        json!({"toolResponse":{"functionResponses":[
            {"id":"call-1","name":"look_at_screen","response":{"status":"ok"},"scheduling":"SILENT"}
        ]}}),
        "silent tool response",
    )
    .await?;
    let Some(Ok(Message::Text(screenshot))) = socket.next().await else {
        return Err(MockError::Unexpected("screenshot user turn"));
    };
    let screenshot: Value = serde_json::from_str(screenshot.as_str())?;
    check(
        screenshot.pointer("/clientContent/turnComplete") == Some(&json!(true))
            && screenshot.pointer("/clientContent/turns/0/role") == Some(&json!("user"))
            && screenshot.pointer("/clientContent/turns/0/parts/0/inlineData")
                == Some(&json!({"mimeType":"image/jpeg","data":"AQI="}))
            && screenshot
                .pointer("/clientContent/turns/0/parts/1/text")
                .and_then(Value::as_str)
                .is_some_and(|text| text.starts_with("[screenshot]")),
        "screenshot user turn",
    )?;
    send(
        &mut socket,
        Message::Text(r#"{"serverContent":{"outputTranscription":"#.into()),
    )
    .await?;
    send(&mut socket, Message::Binary(br#"{"toolCallCancellation":{"ids":["call-2"]},"serverContent":{"interrupted":true,"outputTranscription":{"text":"Hello back"},"groundingMetadata":{"webSearchQueries":["fixture"]},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AAEC/w=="}}]},"turnComplete":true}}"#.as_slice().into())).await?;
    check(
        matches!(socket.next().await, Some(Ok(Message::Close(Some(frame)))) if u16::from(frame.code) == 1000),
        "normal close",
    )?;
    socket.flush().await.map_err(Box::new)?;
    Ok(())
}

pub(super) async fn exchange(home: &FridayHome) -> Result<(), MockError> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let session = LiveSession::open(account(home, &listener)?, options());
    timeout(BOUND, async {
        tokio::try_join!(gateway(&listener), caller(session))
    })
    .await
    .map_err(|_| MockError::Unexpected("mock deadline expired"))??;
    Ok(())
}

pub(crate) async fn selftest(home: FridayHome) -> bool {
    match isolated_exchange(&home).await {
        Ok(()) => true,
        Err(error) => {
            crate::Log::write(&format!("live selftest: {error}"));
            false
        }
    }
}

async fn isolated_exchange(parent: &FridayHome) -> Result<(), MockError> {
    let scratch = tempfile::tempdir_in(parent.path())?;
    let home = FridayHome::resolve_with(scratch.path().to_str(), None)?;
    exchange(&home).await
}
