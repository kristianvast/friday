use serde_json::{Map, Value, json};

use crate::home::FridayHome;
use crate::memory::Memory;
use crate::memory::format::item_json;

use super::activity;

#[derive(Debug, Clone, Copy)]
pub struct McpToolSpec {
    pub name: &'static str,
    pub description: &'static str,
    pub fields: &'static [(&'static str, &'static str)],
    pub required: &'static [&'static str],
}

impl McpToolSpec {
    pub fn schema(&self) -> Value {
        let mut properties = Map::new();
        for &(field, desc) in self.fields {
            properties.insert(
                field.to_owned(),
                json!({ "type": "string", "description": desc }),
            );
        }
        let required: Vec<Value> = self
            .required
            .iter()
            .map(|r| Value::String((*r).to_owned()))
            .collect();
        json!({
            "name": self.name,
            "description": self.description,
            "inputSchema": {
                "type": "object",
                "properties": properties,
                "required": required,
                "additionalProperties": false,
            }
        })
    }
}

pub const TOOLS: &[McpToolSpec] = &[
    McpToolSpec {
        name: "friday_core_memory",
        description: "Read Friday's short standing core notes about the user (memory/core.md).",
        fields: &[],
        required: &[],
    },
    McpToolSpec {
        name: "friday_recall",
        description: "Search Friday's Markdown memory (facts, preferences, procedures, people), daily summaries, and screen activity. Pass scope 'all' (default), 'memory', 'activity', 'recent' (minutes in query, default 30), or 'summary'. Open snapshot ids with friday_snapshots before quoting.",
        fields: &[
            (
                "query",
                "Terms to look up, empty or '*' for recent notes, or minutes for scope=recent",
            ),
            ("scope", "all, memory, activity, recent, or summary"),
            ("days", "Days back for activity search, default 30"),
        ],
        required: &[],
    },
    McpToolSpec {
        name: "friday_remember",
        description: "Save a durable note to Friday's Markdown memory, or kind 'core' to add a standing core note.",
        fields: &[
            ("text", "One self-contained note"),
            (
                "kind",
                "fact, preference, procedure, person, lesson, saved, or core; defaults to fact",
            ),
            ("title", "Optional short title"),
            ("source", "Optional link or origin of a saved item"),
            (
                "collection",
                "Optional short plural label for a saved item, e.g. Recipes",
            ),
            (
                "project",
                "Absolute path of the project folder when the note is about that project only",
            ),
        ],
        required: &["text"],
    },
    McpToolSpec {
        name: "friday_snapshots",
        description: "Read the full captured text of activity snapshots by comma-separated id.",
        fields: &[("ids", "Comma-separated snapshot ids from friday_recall")],
        required: &["ids"],
    },
    McpToolSpec {
        name: "friday_chronicle",
        description: "Read Friday's daily summaries of what the user did in a period.",
        fields: &[(
            "period",
            "today, yesterday, this week, last week, this month, last month, or YYYY-MM-DD",
        )],
        required: &["period"],
    },
];

pub fn tool_schemas() -> Vec<Value> {
    TOOLS.iter().map(McpToolSpec::schema).collect()
}

pub fn find_tool(name: &str) -> Option<&'static McpToolSpec> {
    TOOLS.iter().find(|spec| spec.name == name)
}

pub fn validate_arguments(tool: &McpToolSpec, args: &Map<String, Value>) -> bool {
    let all_known_strings = args.iter().all(|(key, val)| {
        tool.fields.iter().any(|(field, _)| *field == key.as_str()) && val.is_string()
    });
    if !all_known_strings {
        return false;
    }
    tool.required.iter().all(|req| {
        args.get(*req)
            .and_then(Value::as_str)
            .is_some_and(|s| !s.trim().is_empty())
    })
}

pub fn recall_with_activity(
    home: &FridayHome,
    memory: &Memory,
    query: &str,
    scope: &str,
    days: i64,
) -> Value {
    let kind = scope.trim().to_lowercase();
    let trimmed = query.trim();
    match kind.as_str() {
        "memory" => {
            let limit = if trimmed.is_empty() || trimmed == "*" {
                50
            } else {
                10
            };
            let matches: Vec<Value> = memory
                .search(trimmed, limit)
                .iter()
                .map(item_json)
                .collect();
            json!({ "memories": matches })
        }
        "recent" => {
            let minutes = trimmed.parse::<i64>().unwrap_or(30);
            activity::recent_activity(home, minutes)
        }
        "summary" => {
            let period = if trimmed.is_empty() { "today" } else { trimmed };
            activity::activity_summary(home, period)
        }
        "activity" => {
            if trimmed.is_empty() {
                activity::recent_activity(home, 30)
            } else {
                activity::search_activity(home, trimmed, days)
            }
        }
        _ => {
            let limit = if trimmed.is_empty() || trimmed == "*" {
                20
            } else {
                8
            };
            let memories: Vec<Value> = memory
                .search(trimmed, limit)
                .iter()
                .map(item_json)
                .collect();
            if trimmed.is_empty() || trimmed == "*" {
                let mut out = Map::new();
                out.insert("memories".to_owned(), Value::Array(memories));
                if let Some(recent) = activity::recent_activity(home, 30).get("activity").cloned() {
                    out.insert("activity".to_owned(), recent);
                }
                return Value::Object(out);
            }
            let act = activity::search_activity(home, trimmed, days);
            let mut out = Map::new();
            out.insert("memories".to_owned(), Value::Array(memories));
            if let Some(snaps) = act.get("snapshots").cloned() {
                out.insert("snapshots".to_owned(), snaps);
            }
            if let Some(sums) = act.get("summaries").cloned() {
                out.insert("summaries".to_owned(), sums);
            }
            Value::Object(out)
        }
    }
}

pub fn call_tool(
    home: &FridayHome,
    memory: &Memory,
    name: &str,
    args: &Map<String, Value>,
) -> Result<Value, String> {
    let get_str = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or("");
    let result = match name {
        "friday_core_memory" => return Ok(json!({ "core": memory.core() })),
        "friday_recall" => {
            let query = get_str("query");
            let trimmed_query = query.trim();
            let scope = get_str("scope").trim();
            let days = get_str("days").trim().parse::<i64>().unwrap_or(30);
            let effective_scope = if !scope.is_empty() {
                scope
            } else if trimmed_query.is_empty() || trimmed_query == "*" {
                "memory"
            } else {
                "all"
            };
            recall_with_activity(home, memory, query, effective_scope, days)
        }
        "friday_remember" => {
            let kind = get_str("kind").trim();
            let title = get_str("title").trim();
            let source = get_str("source").trim();
            let collection = get_str("collection").trim();
            let has_origin = !source.is_empty() || !collection.is_empty();
            let effective_kind = if kind.is_empty() {
                if has_origin { "saved" } else { "fact" }
            } else {
                kind
            };
            let stored = memory.add(
                effective_kind,
                get_str("text"),
                (!title.is_empty()).then_some(title),
                true,
            );
            return Ok(json!({ "stored": stored }));
        }
        "friday_snapshots" => activity::read_snapshots(home, get_str("ids")),
        "friday_chronicle" => activity::activity_summary(home, get_str("period")),
        _ => return Err(format!("Unknown tool {name}")),
    };
    if let Some(error) = result.get("error").and_then(Value::as_str) {
        return Err(error.to_owned());
    }
    Ok(result)
}
