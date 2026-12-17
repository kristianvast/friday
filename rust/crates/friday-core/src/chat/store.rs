use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use super::types::{Chat, ChatError, ChatStoreEntry, ChatSummary};

#[derive(Debug)]
pub struct ChatStore {
    folder: PathBuf,
    entries: BTreeMap<String, ChatStoreEntry>,
}

impl ChatStore {
    pub fn open(folder: PathBuf) -> Self {
        let mut store = Self {
            folder,
            entries: BTreeMap::new(),
        };
        store.reload_index();
        store
    }

    pub fn folder(&self) -> &Path {
        &self.folder
    }

    pub fn reload_index(&mut self) {
        let Some(raw) = self.read_raw("index.json") else {
            self.entries.clear();
            return;
        };
        if let Ok(parsed) = serde_json::from_str::<BTreeMap<String, ChatStoreEntry>>(&raw) {
            self.entries = parsed;
        }
    }

    pub fn entries(&self) -> &BTreeMap<String, ChatStoreEntry> {
        &self.entries
    }

    pub fn summaries(&self) -> Vec<ChatSummary> {
        let mut list: Vec<ChatSummary> = self
            .entries
            .values()
            .map(|e| e.summary.clone())
            .filter(|s| !s.archived)
            .collect();
        list.sort_by(|a, b| {
            b.pinned
                .cmp(&a.pinned)
                .then_with(|| b.updated.total_cmp(&a.updated))
        });
        list
    }

    pub fn get(&self, id: &str) -> Option<Chat> {
        let file = format!("{id}.json");
        let raw = self.read_raw(&file)?;
        serde_json::from_str::<Chat>(&raw).ok()
    }

    pub fn put(&mut self, chat: &Chat, base: Option<f64>, dirty: bool) -> Result<(), ChatError> {
        let file = format!("{}.json", chat.id);
        let serialized =
            serde_json::to_string(chat).map_err(|e| ChatError::Storage(e.to_string()))?;
        self.write_raw(&file, &serialized)?;
        self.entries.insert(
            chat.id.clone(),
            ChatStoreEntry {
                summary: chat.summary(),
                base,
                dirty,
            },
        );
        self.save_index()
    }

    pub fn delete(&mut self, id: &str) -> Result<(), ChatError> {
        let file = format!("{id}.json");
        self.delete_raw(&file)?;
        self.entries.remove(id);
        self.save_index()
    }

    pub fn read_raw(&self, name: &str) -> Option<String> {
        let path = self.safe_path(name).ok()?;
        fs::read_to_string(path).ok()
    }

    pub fn write_raw(&mut self, name: &str, content: &str) -> Result<(), ChatError> {
        let path = self.safe_path(name)?;
        write_atomic(&path, content)?;
        if name == "index.json" {
            self.reload_index();
        }
        Ok(())
    }

    pub fn delete_raw(&mut self, name: &str) -> Result<(), ChatError> {
        let path = self.safe_path(name)?;
        if path.exists() {
            fs::remove_file(&path).map_err(|e| ChatError::Storage(e.to_string()))?;
        }
        if name == "index.json" {
            self.entries.clear();
        }
        Ok(())
    }

    pub fn snapshot_files(&self) -> BTreeMap<String, String> {
        let mut out = BTreeMap::new();
        let Ok(read_dir) = fs::read_dir(&self.folder) else {
            return out;
        };
        for entry in read_dir.flatten() {
            let path = entry.path();
            let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
                continue;
            };
            if !is_safe_store_name(name) {
                continue;
            }
            if let Ok(content) = fs::read_to_string(&path) {
                out.insert(name.to_owned(), content);
            }
        }
        out
    }

    fn save_index(&self) -> Result<(), ChatError> {
        let content =
            serde_json::to_string(&self.entries).map_err(|e| ChatError::Storage(e.to_string()))?;
        let path = self.safe_path("index.json")?;
        write_atomic(&path, &content)
    }

    fn safe_path(&self, name: &str) -> Result<PathBuf, ChatError> {
        if !is_safe_store_name(name) {
            return Err(ChatError::Storage(format!(
                "invalid chat store name: {name}"
            )));
        }
        Ok(self.folder.join(name))
    }
}

pub fn is_safe_store_name(name: &str) -> bool {
    !name.is_empty()
        && Path::new(name)
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("json"))
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains("..")
        && !name.contains('\0')
}

fn write_atomic(path: &Path, content: &str) -> Result<(), ChatError> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| ChatError::Storage(e.to_string()))?;
    }
    let mut tmp = path.as_os_str().to_os_string();
    tmp.push(".tmp");
    let tmp_path = PathBuf::from(tmp);
    fs::write(&tmp_path, content).map_err(|e| ChatError::Storage(e.to_string()))?;
    // AUDIT F5: chat history is private conversation data; owner-only before rename.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let _ = fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600));
    }
    fs::rename(&tmp_path, path).map_err(|e| ChatError::Storage(e.to_string()))
}
