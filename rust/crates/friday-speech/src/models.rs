use std::{
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    time::Duration,
};

use sha2::{Digest, Sha256};

use crate::SpeechError;

struct Asset {
    folder: &'static str,
    tag: &'static str,
    file: &'static str,
    size: u64,
    sha256: &'static str,
}

const PARAKEET: Asset = Asset {
    folder: "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8",
    tag: "asr-models",
    file: "sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2",
    size: 487_211_443,
    sha256: "1495e91b59d7fc53ddca91f3431758ec99f8fa253fdb0e1e851be0f72b14b0f9",
};
const KOKORO: Asset = Asset {
    folder: "kokoro-en-v0_19",
    tag: "tts-models",
    file: "kokoro-en-v0_19.tar.bz2",
    size: 319_625_534,
    sha256: "912804855a04745fa77a30be545b3f9a5d15c4d66db00b88cbcd4921df605ac7",
};
const SILERO: Asset = Asset {
    folder: "",
    tag: "asr-models",
    file: "silero_vad.onnx",
    size: 643_854,
    sha256: "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6",
};

pub(crate) struct Models {
    pub(crate) parakeet: PathBuf,
    pub(crate) kokoro: PathBuf,
    pub(crate) silero: PathBuf,
}

impl Models {
    pub(crate) fn prepare(root: &Path) -> Result<Self, SpeechError> {
        fs::create_dir_all(root)?;
        let http = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(900)))
            .timeout_connect(Some(Duration::from_secs(15)))
            .max_idle_connections(2)
            .build()
            .new_agent();
        Ok(Self {
            parakeet: PARAKEET.install(root, &http)?,
            kokoro: KOKORO.install(root, &http)?,
            silero: SILERO.install(root, &http)?,
        })
    }
}

impl Asset {
    fn install(&self, root: &Path, http: &ureq::Agent) -> Result<PathBuf, SpeechError> {
        let dest = root.join(if self.folder.is_empty() {
            self.file
        } else {
            self.folder
        });
        if self.folder.is_empty() && dest.is_file() {
            self.verify(&dest)?;
            return Ok(dest);
        }
        if !self.folder.is_empty() && dest.is_dir() {
            return Ok(dest);
        }

        let staging = tempfile::tempdir_in(root)?;
        let archive = staging.path().join(self.file);
        let url = format!(
            "https://github.com/k2-fsa/sherpa-onnx/releases/download/{}/{}",
            self.tag, self.file
        );
        let response = http.get(&url).call().map_err(Box::new)?;
        let mut body = response.into_body().into_reader().take(self.size + 1);
        {
            // AUDIT F5: staged model archive; owner-only while it downloads.
            let mut archive_file = fs::File::create(&archive)?;
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt as _;
                let _ = archive_file.set_permissions(fs::Permissions::from_mode(0o600));
            }
            io::copy(&mut body, &mut archive_file)?;
        }
        self.verify(&archive)?;
        let source = if self.folder.is_empty() {
            archive
        } else {
            let decoder = bzip2::read::BzDecoder::new(fs::File::open(archive)?);
            tar::Archive::new(decoder).unpack(staging.path())?;
            staging.path().join(self.folder)
        };
        match fs::rename(source, &dest) {
            Ok(()) => Ok(dest),
            Err(_) if !self.folder.is_empty() && dest.is_dir() => Ok(dest),
            Err(_) if self.folder.is_empty() && dest.is_file() => {
                self.verify(&dest)?;
                Ok(dest)
            }
            Err(error) => Err(error.into()),
        }
    }

    fn verify(&self, path: &Path) -> Result<(), SpeechError> {
        let mut file = fs::File::open(path)?;
        let mut digest = Sha256::new();
        if file.metadata()?.len() == self.size {
            io::copy(&mut file, &mut digest)?;
            if format!("{:x}", digest.finalize()) == self.sha256 {
                return Ok(());
            }
        }
        Err(SpeechError::Checksum(self.file))
    }
}

pub(crate) fn model_path(path: &Path) -> Result<String, SpeechError> {
    let path = path
        .to_str()
        .filter(|s| !s.contains('\0'))
        .ok_or(SpeechError::Path)?;
    Ok(path.to_owned())
}
