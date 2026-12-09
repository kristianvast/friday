use sha2::{Digest, Sha256};
use std::env;
use std::error::Error;
use std::fs;
use std::path::{Path, PathBuf};

const STUB_BYTES: &[u8] = b"FRIDAY_DEV_STUB_PAYLOAD";

fn main() -> Result<(), Box<dyn Error>> {
    println!("cargo:rerun-if-env-changed=FRIDAY_PAYLOAD_EXE");
    println!("cargo:rerun-if-env-changed=FRIDAY_PAYLOAD_VERSION");

    let out_dir = PathBuf::from(env::var("OUT_DIR")?);
    let version = env::var("FRIDAY_PAYLOAD_VERSION")
        .ok()
        .filter(|v| !v.trim().is_empty())
        .unwrap_or(env::var("CARGO_PKG_VERSION")?);

    let (payload_file, is_stub, digest) = if let Some(raw) = env::var("FRIDAY_PAYLOAD_EXE")
        .ok()
        .filter(|p| !p.trim().is_empty())
    {
        let path = PathBuf::from(&raw);
        println!("cargo:rerun-if-changed={}", path.display());
        let bytes = fs::read(&path)?;
        let digest = sha256_bytes(&bytes);
        (path, false, digest)
    } else {
        let stub_path = out_dir.join("friday_stub.bin");
        fs::write(&stub_path, STUB_BYTES)?;
        (stub_path, true, sha256_bytes(STUB_BYTES))
    };

    let escaped_path = escape_path(&payload_file);
    let escaped_version = version.replace('\\', "\\\\").replace('"', "\\\"");
    let generated = format!(
        "pub const PAYLOAD_BYTES: &[u8] = include_bytes!(\"{escaped_path}\");\n\
         pub const PAYLOAD_SHA256: [u8; 32] = {digest:?};\n\
         pub const PAYLOAD_VERSION: &str = \"{escaped_version}\";\n\
         pub const PAYLOAD_IS_STUB: bool = {is_stub};\n"
    );

    fs::write(out_dir.join("payload_meta.rs"), generated)?;

    if env::var("CARGO_CFG_TARGET_OS")? == "windows" {
        let mut details = tauri_winres::WindowsResource::new();
        details
            .set("ProductName", "Friday")
            .set("FileDescription", "Friday Setup")
            .set("CompanyName", "AGROINTEL AS");
        details.compile()?;
    }
    Ok(())
}

fn sha256_bytes(bytes: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    hasher.finalize().into()
}

fn escape_path(path: &Path) -> String {
    path.to_string_lossy()
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
}
