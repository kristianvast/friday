use std::collections::BTreeSet;
use std::fs;

use serde_json::{Value, json};

use crate::account::CloudRequest;
use crate::log::Log;

use super::crypto::{
    CloudContextError, file_extension, file_id, open, saved_file_path, sha256_hex, store_saved_file,
};
use super::{CloudContext, FacePreferences, REQUEST_TIMEOUT, SyncRecord, now_secs};

impl CloudContext {
    pub fn load_preferences(&self) -> FacePreferences {
        fs::read(&self.prefs_file)
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default()
    }

    pub fn save_preferences(&self, prefs: &FacePreferences) -> Result<(), CloudContextError> {
        fs::write(&self.prefs_file, serde_json::to_vec(prefs)?)?;
        Ok(())
    }

    pub(super) async fn pull_inbox(
        &mut self,
        key: &[u8; 32],
        uid: &str,
    ) -> Result<(), CloudContextError> {
        let bytes = self
            .account
            .context_request(&CloudRequest::get("context/inbox", REQUEST_TIMEOUT), false)
            .await?;
        let reply: Value = serde_json::from_slice(&bytes)?;
        let items = reply
            .get("items")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        let mut handled = Vec::new();
        for item in items {
            let Some(id) = item.get("id").and_then(Value::as_str) else {
                continue;
            };
            handled.push(id.to_owned());
            let Some(sealed) = item.get("data").and_then(Value::as_str) else {
                continue;
            };
            let Ok(plain) = open(sealed, key, &format!("{uid}|{id}")) else {
                Log::write(&format!("cloud context: could not open inbox item {id}"));
                continue;
            };
            let Ok(entry) = serde_json::from_slice::<Value>(&plain) else {
                continue;
            };
            self.handle_inbox_entry(&entry).await;
        }
        if !handled.is_empty() {
            let body = serde_json::to_vec(&json!({ "ids": handled }))?;
            let _resp = self
                .account
                .context_request(
                    &CloudRequest::post("context/inbox/ack", Some(&body), REQUEST_TIMEOUT),
                    false,
                )
                .await?;
        }
        Ok(())
    }

    async fn handle_inbox_entry(&mut self, entry: &Value) {
        match entry.get("tool").and_then(Value::as_str) {
            Some("friday_remember") => {
                let Some(text) = entry.get("text").and_then(Value::as_str) else {
                    return;
                };
                if let Some(fid) = entry.get("file").and_then(Value::as_str)
                    && !fid.is_empty()
                {
                    self.download_file(fid).await;
                }
                let kind = entry
                    .get("kind")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| {
                        if entry.get("file").is_some() || entry.get("collection").is_some() {
                            "saved"
                        } else {
                            "fact"
                        }
                    });
                let title = entry
                    .get("title")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty());
                let _added = self.memory.add(kind, text, title, true);
            }
            Some("friday_task") => {
                if let Some(text) = entry.get("text").and_then(Value::as_str)
                    && let Some(consent) = &self.on_task
                {
                    let _approved = consent(text);
                }
            }
            _ => {}
        }
    }

    pub(super) async fn sync_preferences(&self) -> Result<(), CloudContextError> {
        let local = self.load_preferences();
        match self
            .account
            .context_request(
                &CloudRequest::get("context/preferences", REQUEST_TIMEOUT),
                false,
            )
            .await
        {
            Ok(bytes) => {
                if let Ok(remote) = serde_json::from_slice::<FacePreferences>(&bytes) {
                    if remote.updated > local.updated {
                        self.save_preferences(&remote)?;
                    } else if local.updated > remote.updated {
                        self.push_preferences(&local).await?;
                    }
                }
                Ok(())
            }
            Err(crate::AccountError::ServiceError { status: 404, .. }) => {
                let mut seed = local;
                if seed.updated == 0.0 {
                    seed.updated = now_secs();
                    self.save_preferences(&seed)?;
                }
                self.push_preferences(&seed).await
            }
            Err(err) => Err(err.into()),
        }
    }

    async fn push_preferences(&self, prefs: &FacePreferences) -> Result<(), CloudContextError> {
        let body = serde_json::to_vec(prefs)?;
        let req = CloudRequest {
            path: "context/preferences",
            method: reqwest::Method::PUT,
            body: Some(&body),
            timeout: REQUEST_TIMEOUT,
        };
        let _resp = self.account.context_request(&req, false).await?;
        Ok(())
    }

    pub(super) async fn upload_files(&mut self) -> Result<(), CloudContextError> {
        let files_dir = self.memory.root().join("files");
        let Ok(entries) = fs::read_dir(&files_dir) else {
            return Ok(());
        };
        let mut done: BTreeSet<String> = self
            .state
            .as_ref()
            .map(|s| s.files.iter().cloned().collect())
            .unwrap_or_default();
        for entry in entries.flatten() {
            let Ok(data) = fs::read(entry.path()) else {
                continue;
            };
            let id = file_id(&data);
            if done.contains(&id) {
                continue;
            }
            let path = format!("context/files/{id}");
            let req = CloudRequest {
                path: &path,
                method: reqwest::Method::PUT,
                body: Some(&data),
                timeout: REQUEST_TIMEOUT,
            };
            let _resp = self.account.context_request(&req, false).await?;
            done.insert(id);
            if let Some(state) = &mut self.state {
                state.files = done.iter().cloned().collect();
            }
            self.save_state()?;
        }
        Ok(())
    }

    async fn download_file(&mut self, id: &str) {
        if saved_file_path(self.memory.root(), id).is_some() {
            return;
        }
        let path = format!("context/files/{id}");
        let Ok(data) = self
            .account
            .context_request(&CloudRequest::get(&path, REQUEST_TIMEOUT), false)
            .await
        else {
            return;
        };
        if file_id(&data) != id {
            Log::write(&format!("cloud context: {id} did not match its hash"));
            return;
        }
        let ext = file_extension(&data);
        if store_saved_file(self.memory.root(), &data, ext).is_ok()
            && let Some(state) = &mut self.state
            && !state.files.iter().any(|existing| existing == id)
        {
            state.files.push(id.to_owned());
            let _saved = self.save_state();
        }
    }

    pub(super) fn collect_records(&self) -> Vec<SyncRecord> {
        let now = now_secs();
        let mut raw = vec![
            ("meta".to_owned(), json!({ "synced": now, "weekStart": 2 })),
            ("core".to_owned(), json!({ "text": self.memory.core() })),
        ];
        for note in self.memory.all_notes() {
            let opaque: String = sha256_hex(note.id.as_bytes()).chars().take(32).collect();
            raw.push((
                format!("note:{opaque}"),
                json!({
                    "id": note.id, "kind": note.kind, "title": note.title,
                    "text": note.text, "updated": note.updated,
                }),
            ));
        }
        raw.into_iter()
            .filter_map(|(id, value)| {
                let plain = serde_json::to_vec(&value).ok()?;
                let hash = sha256_hex(&plain);
                Some(SyncRecord {
                    id,
                    plain,
                    hash,
                    delete_after: None,
                })
            })
            .collect()
    }

    pub(super) fn save_state(&self) -> Result<(), CloudContextError> {
        if let Some(state) = &self.state {
            fs::write(&self.state_file, serde_json::to_vec_pretty(state)?)?;
        }
        Ok(())
    }
}
