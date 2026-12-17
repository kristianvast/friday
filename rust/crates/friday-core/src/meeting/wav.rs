use std::fs::{self, File};
use std::io::{Seek, SeekFrom, Write};
use std::path::Path;

use crate::error::CoreError;

pub const RATE: usize = 16_000;

pub(super) struct WavWriter {
    file: File,
    data_bytes: u32,
}

impl WavWriter {
    pub(super) fn create(path: &Path) -> Result<Self, CoreError> {
        let mut file = File::create(path).map_err(|source| CoreError::Io {
            path: path.to_path_buf(),
            source,
        })?;
        // AUDIT F5: meeting recordings are private audio; owner-only.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            let _ = file.set_permissions(fs::Permissions::from_mode(0o600));
        }
        file.write_all(&wav_header(0))
            .map_err(|source| CoreError::Io {
                path: path.to_path_buf(),
                source,
            })?;
        Ok(Self {
            file,
            data_bytes: 0,
        })
    }

    pub(super) fn write_samples(&mut self, samples: &[f32]) {
        let mut buf = Vec::with_capacity(samples.len().saturating_mul(2));
        for &s in samples {
            let clamped = s.clamp(-1.0, 1.0);
            #[expect(
                clippy::cast_possible_truncation,
                reason = "normalized f32 PCM scaled by i16::MAX fits in i16"
            )]
            let sample = (clamped * f32::from(i16::MAX)) as i16;
            buf.extend_from_slice(&sample.to_le_bytes());
        }
        if self.file.write_all(&buf).is_ok() {
            let added = u32::try_from(buf.len()).unwrap_or(u32::MAX);
            self.data_bytes = self.data_bytes.saturating_add(added);
        }
    }

    pub(super) fn finalize(mut self) {
        if self.file.seek(SeekFrom::Start(0)).is_ok() {
            let _written = self.file.write_all(&wav_header(self.data_bytes));
            let _flushed = self.file.flush();
        }
    }
}

fn wav_header(data_bytes: u32) -> [u8; 44] {
    let mut hdr = [0u8; 44];
    let riff_size = data_bytes.saturating_add(36).to_le_bytes();
    let sample_rate = u32::try_from(RATE).unwrap_or(16_000).to_le_bytes();
    let byte_rate = u32::try_from(RATE * 2).unwrap_or(32_000).to_le_bytes();
    let data_len = data_bytes.to_le_bytes();
    hdr[0..4].copy_from_slice(b"RIFF");
    hdr[4..8].copy_from_slice(&riff_size);
    hdr[8..12].copy_from_slice(b"WAVE");
    hdr[12..16].copy_from_slice(b"fmt ");
    hdr[16..20].copy_from_slice(&16u32.to_le_bytes());
    hdr[20..22].copy_from_slice(&1u16.to_le_bytes());
    hdr[22..24].copy_from_slice(&1u16.to_le_bytes());
    hdr[24..28].copy_from_slice(&sample_rate);
    hdr[28..32].copy_from_slice(&byte_rate);
    hdr[32..34].copy_from_slice(&2u16.to_le_bytes());
    hdr[34..36].copy_from_slice(&16u16.to_le_bytes());
    hdr[36..40].copy_from_slice(b"data");
    hdr[40..44].copy_from_slice(&data_len);
    hdr
}
