use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

use chrono::{DateTime, Local, NaiveDate, TimeZone, Utc};
use serde_json::{Value, json};
use unicode_normalization::UnicodeNormalization;

use crate::mask::mask_secrets;
use crate::memory::error::Item;

pub const CORE_LIMIT: usize = 2000;
pub const VALID_KINDS: &[&str] = &[
    "fact",
    "preference",
    "procedure",
    "person",
    "meeting",
    "saved",
    "lesson",
    "project",
];

pub fn is_valid_kind(kind: &str) -> bool {
    VALID_KINDS.contains(&kind)
}

pub fn now_seconds() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64())
}

#[expect(
    clippy::cast_possible_truncation,
    reason = "Unix timestamps in seconds fit within i64"
)]
pub fn seconds_to_i64(seconds: f64) -> i64 {
    seconds.trunc() as i64
}

pub fn clean_text(text: &str) -> String {
    let without_nul = text.replace('\0', "");
    mask_secrets(&without_nul).trim().to_owned()
}

pub fn clean_title(text: &str) -> String {
    let collapsed = clean_text(text)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    take_chars(&collapsed, 80)
}

pub fn derive_title(text: &str) -> String {
    let joined = text
        .split_whitespace()
        .take(6)
        .collect::<Vec<_>>()
        .join(" ");
    let trimmed = joined.trim_matches(['.', ',', ':', ';', '!', '?', '-']);
    take_chars(trimmed, 60)
}

pub fn take_chars(text: &str, max_chars: usize) -> String {
    text.chars().take(max_chars).collect()
}

pub fn suffix_chars(text: &str, max_chars: usize) -> String {
    let total = text.chars().count();
    let skip = total.saturating_sub(max_chars);
    text.chars().skip(skip).collect()
}

fn fold_diacritics(text: &str) -> String {
    text.nfd()
        .filter(|ch| !is_combining_mark(*ch))
        .collect::<String>()
        .to_lowercase()
}

fn is_combining_mark(ch: char) -> bool {
    matches!(
        ch,
        '\u{0300}'..='\u{036F}'
            | '\u{1AB0}'..='\u{1AFF}'
            | '\u{1DC0}'..='\u{1DFF}'
            | '\u{20D0}'..='\u{20FF}'
            | '\u{FE20}'..='\u{FE2F}'
    )
}

pub fn slug(text: &str) -> String {
    let folded = fold_diacritics(text);
    let joined = folded
        .split(|c: char| !c.is_alphanumeric())
        .filter(|part| !part.is_empty())
        .take(6)
        .collect::<Vec<_>>()
        .join("-");
    take_chars(&joined, 48)
}

pub fn tokenize(text: &str) -> Vec<String> {
    fold_diacritics(text)
        .split(|c: char| !c.is_alphanumeric())
        .filter(|part| part.chars().count() > 1)
        .map(str::to_owned)
        .collect()
}

pub fn term_counts(text: &str) -> HashMap<String, usize> {
    let mut counts: HashMap<String, usize> = HashMap::new();
    for token in tokenize(text) {
        let entry = counts.entry(token).or_insert(0);
        *entry = entry.saturating_add(1);
    }
    counts
}

pub fn render_markdown(
    kind: &str,
    title: &str,
    updated: f64,
    body: &str,
    links: &[String],
) -> String {
    let safe_title = title.replace('\n', " ").replace('"', "'");
    let stamp = seconds_to_i64(updated);
    let link_line = if links.is_empty() {
        String::new()
    } else {
        format!("\nlinks: {}", links.join(", "))
    };
    format!("---\nkind: {kind}\ntitle: {safe_title}\nupdated: {stamp}{link_line}\n---\n{body}")
}

pub fn parse_frontmatter(raw: &str) -> (HashMap<String, String>, String) {
    let lines: Vec<&str> = raw.split('\n').map(|l| l.trim_end_matches('\r')).collect();
    if lines.first().map(|l| l.trim()) != Some("---") {
        return (HashMap::new(), raw.to_owned());
    }
    let mut meta = HashMap::new();
    for (idx, line) in lines.iter().enumerate().skip(1) {
        if line.trim() == "---" {
            let body = lines
                .get(idx.saturating_add(1)..)
                .map_or_else(String::new, |rest| rest.join("\n"));
            return (meta, body);
        }
        if let Some((raw_key, raw_val)) = line.split_once(':') {
            let key = raw_key.trim().to_lowercase();
            let val = raw_val.trim().trim_matches(['"', '\'']).to_owned();
            if !key.is_empty() {
                meta.insert(key, val);
            }
        }
    }
    (HashMap::new(), raw.to_owned())
}

pub fn parse_timestamp(value: &str) -> Option<f64> {
    if let Ok(number) = value.parse::<f64>() {
        return Some(number);
    }
    let date = NaiveDate::parse_from_str(value, "%Y-%m-%d").ok()?;
    let naive_dt = date.and_hms_opt(0, 0, 0)?;
    #[expect(
        clippy::cast_precision_loss,
        reason = "Unix epoch seconds fit accurately in f64 for calendar dates"
    )]
    Some(Utc.from_utc_datetime(&naive_dt).timestamp() as f64)
}

pub fn day_string(seconds: f64) -> String {
    let secs = seconds_to_i64(seconds);
    let dt = DateTime::<Utc>::from_timestamp(secs, 0)
        .map_or_else(Local::now, |utc| utc.with_timezone(&Local));
    dt.format("%Y-%m-%d").to_string()
}

pub fn item_json(item: &Item) -> Value {
    json!({
        "id": item.id,
        "kind": item.kind,
        "title": item.title,
        "text": item.text,
        "updated": seconds_to_i64(item.updated),
        "links": item.links,
    })
}
