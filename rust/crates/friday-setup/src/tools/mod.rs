mod declarations;

use serde_json::{Map, Value};

use crate::platform::Platform;

pub use declarations::{
    agent_sessions, agent_sessions_chat, calendar_day, calendar_event, chat_only, github, gmail,
    google_calendar, guide, hand_off, handoff_voice, keyboard, list_projects, list_threads,
    live_only, mouse, open_thread, reminders, report_issue, seeing, shared, web_search, writer,
};

pub const SHOWS_SCREEN: &[&str] = &[
    "look_at_screen",
    "show_screen",
    "calendar_event",
    "calendar_day",
    "open_app",
    "open_url",
    "switch_tab",
    "move_mouse",
    "click",
    "drag",
    "scroll",
    "type_text",
    "press_keys",
];

#[derive(Debug, Clone, Copy)]
pub struct DeclarationOptions<'a> {
    pub platform: Platform,
    pub live: bool,
    pub agents_addon: bool,
    pub omo_installed: bool,
    pub extra_tools: &'a [Value],
    pub narrated: &'a [&'a str],
}

impl DeclarationOptions<'_> {
    pub const fn voice(platform: Platform) -> Self {
        Self {
            platform,
            live: true,
            agents_addon: true,
            omo_installed: true,
            extra_tools: &[],
            narrated: &[],
        }
    }

    pub const fn chat(platform: Platform) -> Self {
        Self {
            platform,
            live: false,
            agents_addon: true,
            omo_installed: true,
            extra_tools: &[],
            narrated: &[],
        }
    }
}

pub fn all_builtin(platform: Platform) -> Vec<Value> {
    let mut out = Vec::with_capacity(56);
    out.extend(shared(platform));
    out.extend(keyboard(platform));
    out.extend(mouse());
    out.extend(chat_only(platform));
    out.extend(seeing());
    out.extend(live_only());
    out.push(guide());
    out.push(report_issue(platform));
    out.push(list_projects());
    out.push(hand_off(platform));
    out.push(list_threads());
    out.push(open_thread());
    out.extend(handoff_voice());
    out.extend(agent_sessions(platform));
    out.extend(reminders());
    out.push(calendar_event(platform));
    out.push(calendar_day());
    out.extend(google_calendar());
    out.extend(gmail());
    out.extend(github());
    out.push(web_search());
    out
}

pub fn declarations(options: &DeclarationOptions<'_>) -> Vec<Value> {
    let platform = options.platform;
    let agent_tools = if !options.agents_addon {
        Vec::new()
    } else if options.live {
        agent_sessions(platform)
    } else {
        agent_sessions_chat(platform)
    };

    let mut list = Vec::with_capacity(56 + options.extra_tools.len());
    list.extend(shared(platform));
    list.extend(seeing());
    list.extend(keyboard(platform));
    list.extend(mouse());
    list.push(guide());
    if options.omo_installed {
        list.push(list_projects());
        list.push(hand_off(platform));
        list.push(list_threads());
        list.push(open_thread());
        if options.live {
            list.extend(handoff_voice());
        }
    }
    list.push(report_issue(platform));
    list.extend(reminders());
    list.push(calendar_event(platform));
    list.push(calendar_day());
    list.extend(google_calendar());
    list.extend(gmail());
    list.extend(github());
    list.extend(agent_tools);
    list.extend(options.extra_tools.iter().cloned());

    if !options.live {
        list.extend(chat_only(platform));
        return list;
    }

    list.extend(live_only());
    list.into_iter()
        .map(|mut tool| {
            let name = tool.get("name").and_then(Value::as_str).unwrap_or_default();
            let non_blocking = name == "draw" || options.narrated.contains(&name);
            let behavior = if non_blocking {
                "NON_BLOCKING"
            } else {
                "BLOCKING"
            };
            if let Value::Object(ref mut map) = tool {
                map.insert("behavior".to_owned(), Value::String(behavior.to_owned()));
            }
            tool
        })
        .collect()
}

pub(crate) fn declaration(
    name: &str,
    description: &str,
    properties: Map<String, Value>,
    required: &[&str],
) -> Value {
    let mut map = Map::new();
    map.insert("name".to_owned(), Value::String(name.to_owned()));
    map.insert(
        "description".to_owned(),
        Value::String(description.to_owned()),
    );
    if !properties.is_empty() {
        let mut params = Map::new();
        params.insert("type".to_owned(), Value::String("OBJECT".to_owned()));
        params.insert("properties".to_owned(), Value::Object(properties));
        params.insert(
            "required".to_owned(),
            Value::Array(
                required
                    .iter()
                    .map(|item| Value::String((*item).to_owned()))
                    .collect(),
            ),
        );
        map.insert("parameters".to_owned(), Value::Object(params));
    }
    Value::Object(map)
}

pub(crate) fn simple(
    name: &str,
    description: &str,
    fields: &[(&str, &str)],
    required: &[&str],
) -> Value {
    let mut properties = Map::new();
    for (field, field_type) in fields {
        let mut spec = Map::new();
        spec.insert("type".to_owned(), Value::String((*field_type).to_owned()));
        properties.insert((*field).to_owned(), Value::Object(spec));
    }
    let mut params = Map::new();
    params.insert("type".to_owned(), Value::String("OBJECT".to_owned()));
    params.insert("properties".to_owned(), Value::Object(properties));
    params.insert(
        "required".to_owned(),
        Value::Array(
            required
                .iter()
                .map(|item| Value::String((*item).to_owned()))
                .collect(),
        ),
    );
    let mut map = Map::new();
    map.insert("name".to_owned(), Value::String(name.to_owned()));
    map.insert(
        "description".to_owned(),
        Value::String(description.to_owned()),
    );
    map.insert("parameters".to_owned(), Value::Object(params));
    Value::Object(map)
}

pub(crate) fn typed(description: &str, field_type: &str) -> Value {
    let mut map = Map::new();
    map.insert("type".to_owned(), Value::String(field_type.to_owned()));
    map.insert(
        "description".to_owned(),
        Value::String(description.to_owned()),
    );
    Value::Object(map)
}

pub(crate) fn string(description: &str) -> Value {
    typed(description, "STRING")
}

pub(crate) fn coordinate(description: &str) -> Value {
    typed(description, "NUMBER")
}

pub(crate) fn props(entries: &[(&str, Value)]) -> Map<String, Value> {
    let mut map = Map::new();
    for (key, value) in entries {
        map.insert((*key).to_owned(), value.clone());
    }
    map
}

#[cfg(test)]
mod tests;
