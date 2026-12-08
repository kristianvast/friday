use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;

pub(super) fn make_b_txt_tar_gz() -> String {
    let payload = b"from-selftest";
    let mut header = [0u8; 512];
    for (i, b) in b"b.txt".iter().enumerate() {
        if let Some(slot) = header.get_mut(i) {
            *slot = *b;
        }
    }
    write_octal(&mut header, 100, 0o644, 8);
    write_octal(&mut header, 108, 0, 8);
    write_octal(&mut header, 116, 0, 8);
    write_octal(&mut header, 124, payload.len() as u64, 12);
    write_octal(&mut header, 136, 0, 12);
    for slot in header.get_mut(148..156).into_iter().flatten() {
        *slot = b' ';
    }
    if let Some(slot) = header.get_mut(156) {
        *slot = b'0';
    }
    let cksum: u64 = header.iter().map(|&b| u64::from(b)).sum();
    write_octal(&mut header, 148, cksum, 7);
    let mut raw_tar = Vec::with_capacity(2048);
    raw_tar.extend_from_slice(&header);
    raw_tar.extend_from_slice(payload);
    raw_tar.resize(512 + 512 + 1024, 0);
    BASE64.encode(gzip_store(&raw_tar))
}

fn write_octal(buf: &mut [u8], offset: usize, value: u64, width: usize) {
    let formatted = format!("{value:0>w$o}\0", w = width.saturating_sub(1));
    for (i, b) in formatted.bytes().enumerate() {
        if let Some(slot) = buf.get_mut(offset + i) {
            *slot = b;
        }
    }
}

fn gzip_store(data: &[u8]) -> Vec<u8> {
    let mut out = vec![0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0, 0xff, 0x01];
    let len = u16::try_from(data.len()).unwrap_or(0);
    out.extend_from_slice(&len.to_le_bytes());
    out.extend_from_slice(&(!len).to_le_bytes());
    out.extend_from_slice(data);
    out.extend_from_slice(&crc32(data).to_le_bytes());
    out.extend_from_slice(&u32::try_from(data.len()).unwrap_or(0).to_le_bytes());
    out
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc: u32 = 0xFFFF_FFFF;
    for &byte in bytes {
        crc ^= u32::from(byte);
        for _ in 0..8 {
            crc = if crc & 1 != 0 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}
