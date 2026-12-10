// allow: SIZE_OK — pure data table mirroring all 56 built-in tool declarations from Sources/Friday/Setup.swift

use serde_json::{Map, Value, json};

use super::{coordinate, declaration, props, simple, string, typed};
use crate::platform::Platform;

pub fn writer(platform: Platform) -> Vec<Value> {
    shared(platform)
        .into_iter()
        .filter(|tool| {
            matches!(
                tool.get("name").and_then(Value::as_str),
                Some("recall" | "read_snapshots")
            )
        })
        .collect()
}

#[expect(
    clippy::too_many_lines,
    reason = "pure data table mirroring Setup.swift Tools.shared"
)]
pub fn shared(platform: Platform) -> Vec<Value> {
    let p = platform.profile();
    vec![
        declaration(
            "list_open",
            "List the screens, every running app with its window titles and which screen each window is on.",
            Map::new(),
            &[],
        ),
        declaration(
            "open_app",
            &format!(
                "Open or bring forward a {} app. It searches the installed apps by name (part of the name is enough); when several match, nothing opens and it returns their names to choose from.",
                p.machine
            ),
            props(&[(
                "name",
                string(&format!(
                    "App name or part of it, for example {}",
                    p.example_apps
                )),
            )]),
            &["name"],
        ),
        declaration(
            "list_tabs",
            &format!(
                "List the open tabs in {} (those that are running) with each tab's id, title and address.",
                p.browsers
            ),
            Map::new(),
            &[],
        ),
        declaration(
            "switch_tab",
            &format!(
                "Bring a {} tab to the front by its id from list_tabs.",
                p.browser_or
            ),
            props(&[("id", string("Tab id from list_tabs"))]),
            &["id"],
        ),
        declaration(
            "open_url",
            "Open a URL in the default browser.",
            props(&[("url", string("Full URL including https://"))]),
            &["url"],
        ),
        declaration(
            "draw",
            "Draw on the user's screen, each mark tied to a short spoken line: either a clean 3D hologram (built from boxes, cylinders, cones, spheres, capsules, toruses, tubes, 3D arrows, pipes, gears, springs, polyhedra, extrusions, lathes and organic blobs, with crisp labels and subtle motion) or 2D marks (rings, arrows, frames, name pills, notes) on what is visible. Prefer 3D generously for explanations, concepts, system architectures, flows, mechanisms, objects and scenes; use 2D marks when pointing at specific UI elements on screen. Call it on your own, without being asked, whenever a picture would explain better than words. Never refuse a drawing or 3D request because the subject is abstract, complex or stylized: always call draw and try your best. It looks at the screen itself and starts drawing at once. In voice mode, say a brief 2 to 4 word intro as it starts, then speak each explanation line smoothly as it arrives without calling other tools.",
            props(&[(
                "request",
                string(
                    "What to show, then the two to five short points you will say about it, in order",
                ),
            )]),
            &["request"],
        ),
        declaration(
            "replay_lesson",
            "Replay a drawing that was saved earlier, spoken aloud. Leave name empty for the latest.",
            props(&[("name", string("Part of the lesson's title, or empty"))]),
            &[],
        ),
        declaration(
            "recall",
            "Search Friday's Markdown memory (facts, preferences, procedures, people), daily summaries, and screen activity. Use scope 'all' (default), 'memory', 'activity', 'recent' (pass minutes in query or empty for 30), or 'summary' (pass today, yesterday, this week, last week, or YYYY-MM-DD in query).",
            props(&[
                (
                    "query",
                    string(
                        "What to look for, a period for scope=summary, or minutes for scope=recent",
                    ),
                ),
                ("scope", string("all, memory, activity, recent, or summary")),
                (
                    "days",
                    typed("Days back for activity search, default 30", "INTEGER"),
                ),
            ]),
            &["query"],
        ),
        declaration(
            "remember",
            "Save a lasting fact, preference, procedure, or person note to Friday's memory, or pass kind 'core' to add a standing line to core.md. Also keeps things the user wants to find again: pass url for a link, page or file (list_tabs gives the page they are on) and Friday reads and files it; in text chat pass attachment true to keep the image or file they just sent, with your own summary as text. Save links, images and files the user sends unless it is only a quick question about a screenshot.",
            props(&[
                (
                    "text",
                    string(
                        "One self-contained sentence; for a saved item, what it is and what is worth finding later",
                    ),
                ),
                (
                    "kind",
                    string("fact, preference, procedure, person, or core"),
                ),
                ("title", string("Optional short 2-5 word title")),
                (
                    "url",
                    string(
                        "Link or file path to read and save, e.g. https://... or ~/Downloads/menu.pdf",
                    ),
                ),
                (
                    "attachment",
                    typed(
                        "Text chat only: keep the image or file in the user's latest message",
                        "BOOLEAN",
                    ),
                ),
                ("source", string("Where it came from, when known")),
                (
                    "collection",
                    string(
                        "Short plural label for saved items, e.g. Recipes, Ideas, Reads, Places",
                    ),
                ),
            ]),
            &["text"],
        ),
        declaration(
            "read_snapshots",
            "Read the full verbatim captured text of activity snapshots by comma-separated id. Always call this before quoting exact wording or numbers from a screen search.",
            props(&[("ids", string("Comma-separated snapshot ids from recall"))]),
            &["ids"],
        ),
        declaration(
            "list_files",
            &format!(
                "List a folder's files and subfolders (three levels deep) on the {}, read-only. Use it to find your way around the user's projects (list_projects gives their folders) and their docs: README, AGENTS.md, docs/.",
                p.machine
            ),
            props(&[(
                "path",
                string(&format!(
                    "Folder, absolute or starting with ~, for example {}/friday",
                    p.projects_dir
                )),
            )]),
            &["path"],
        ),
        declaration(
            "read_file",
            &format!(
                "Read a text file on the {}, read-only, such as source code, a README or other documentation. Long files come in parts: pass next_line from the result as from_line to read on.",
                p.machine
            ),
            props(&[
                ("path", string("File, absolute or starting with ~")),
                (
                    "from_line",
                    typed("First line to read, default 1", "INTEGER"),
                ),
            ]),
            &["path"],
        ),
        declaration(
            "search_files",
            &format!(
                "Find files under a folder on the {}, read-only, case-insensitive. names lists files and folders whose name contains the query (instant, so search by a word from the name first); matches lists file:line: text where a file's text contains it.",
                p.machine
            ),
            props(&[
                (
                    "path",
                    string("Folder to search, absolute or starting with ~"),
                ),
                ("query", string("Exact text to find")),
            ]),
            &["path", "query"],
        ),
        declaration(
            "read_field",
            "Read the text field where the user's cursor is, in any app: its whole text, what is selected, and the app. Call it before editing text that is already there.",
            Map::new(),
            &[],
        ),
        declaration(
            "write_text",
            &format!(
                "Write text into the text field where the user's cursor is, in any app: it replaces the selected text, or goes in at the cursor when nothing is selected; replace_all swaps the field's whole text. Write the exact final text, never an instruction: the user's own words when they ask you to type what they said, otherwise your own finished text. The user can undo it with {}.",
                p.undo_shortcut
            ),
            props(&[
                ("text", string("The exact text to put in the field")),
                (
                    "replace_all",
                    typed(
                        "Replace the field's whole text, for rewriting or editing what is there (read it first with read_field)",
                        "BOOLEAN",
                    ),
                ),
            ]),
            &["text"],
        ),
        declaration(
            "pause_capture",
            "Pause passive screen capture for a number of minutes, indefinitely if omitted, or resume with 0.",
            props(&[(
                "minutes",
                typed(
                    "Minutes to pause, 0 to resume, omit for indefinite",
                    "INTEGER",
                ),
            )]),
            &[],
        ),
    ]
}

pub fn keyboard(platform: Platform) -> Vec<Value> {
    let p = platform.profile();
    vec![
        declaration(
            "type_text",
            "Type text with the keyboard into the focused field. A newline presses Return. The result names the app that received it and, in typed_into, the field and how its text now ends: check it is the field you meant.",
            props(&[("text", string("Text to type"))]),
            &["text"],
        ),
        declaration(
            "press_keys",
            &format!(
                "Press one key or shortcut, for example {}, return, escape, down. The result names the app that received it and, in front, the app and element that have focus afterwards.",
                p.example_shortcuts
            ),
            props(&[("keys", string("Key combination"))]),
            &["keys"],
        ),
    ]
}

pub fn mouse() -> Vec<Value> {
    vec![
        declaration(
            "move_mouse",
            "Move the pointer to a point in the latest screenshot. x and y run from 0 to 1000 across its width and height.",
            props(&[
                ("x", coordinate("0-1000, left to right")),
                ("y", coordinate("0-1000, top to bottom")),
            ]),
            &["x", "y"],
        ),
        declaration(
            "click",
            "Click a point in the latest screenshot (x and y 0-1000). The result names what was clicked.",
            props(&[
                ("x", coordinate("0-1000, left to right")),
                ("y", coordinate("0-1000, top to bottom")),
                ("right", typed("Right-click", "BOOLEAN")),
                ("double", typed("Double-click", "BOOLEAN")),
            ]),
            &["x", "y"],
        ),
        declaration(
            "drag",
            "Press at one point of the latest screenshot and drag to another (all 0-1000).",
            props(&[
                ("from_x", coordinate("Start, 0-1000")),
                ("from_y", coordinate("Start, 0-1000")),
                ("to_x", coordinate("End, 0-1000")),
                ("to_y", coordinate("End, 0-1000")),
            ]),
            &["from_x", "from_y", "to_x", "to_y"],
        ),
        declaration(
            "scroll",
            "Scroll what is under a point of the latest screenshot (x and y 0-1000): pages, negative for up or left, or to top or bottom.",
            props(&[
                ("x", coordinate("0-1000, left to right")),
                ("y", coordinate("0-1000, top to bottom")),
                (
                    "pages",
                    typed("Screens to scroll, positive down or right", "NUMBER"),
                ),
                ("to", string("top or bottom, instead of pages")),
                ("horizontal", typed("Scroll sideways", "BOOLEAN")),
            ]),
            &["x", "y"],
        ),
    ]
}

pub fn chat_only(platform: Platform) -> Vec<Value> {
    let p = platform.profile();
    vec![declaration(
        "run_shell",
        &format!(
            "Run a {} command on the {} and return its output. Use for files, system info and scripting.",
            p.shell_name, p.machine
        ),
        props(&[("command", string("Command line"))]),
        &["command"],
    )]
}

pub fn seeing() -> Vec<Value> {
    vec![
        declaration(
            "look_at_screen",
            "Get a fresh screenshot. One arrives on its own after each of your screen actions; call this when you need to look again, for example after waiting for something to load.",
            Map::new(),
            &[],
        ),
        declaration(
            "show_screen",
            "Choose which screen your screenshots show. By default they follow the screen the pointer is on; this switches back when the pointer moves to another screen.",
            props(&[(
                "screen",
                typed(
                    "Screen number from list_open, or 0 to follow the pointer again",
                    "NUMBER",
                ),
            )]),
            &["screen"],
        ),
    ]
}

pub fn live_only() -> Vec<Value> {
    vec![
        declaration(
            "end_conversation",
            "Close the conversation when the user says goodbye or asks you to stop listening.",
            Map::new(),
            &[],
        ),
        declaration(
            "ignore_audio",
            "Call instead of replying when what you heard was not meant for you: background noise, music, a TV, or people talking to each other. Say nothing.",
            Map::new(),
            &[],
        ),
    ]
}

pub fn guide() -> Value {
    json!({
        "name": "friday_guide",
        "description": "Read Friday's own manual before answering how to use or troubleshoot Friday. Omit topic to see the available sections.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "topic": {
                    "type": "STRING",
                    "description": "A manual section: talk, write, setup, drop, chat, desktop, memory, activity, reminders, connections, account, or settings."
                }
            }
        }
    })
}

pub fn report_issue(platform: Platform) -> Value {
    let p = platform.profile();
    json!({
        "name": "report_issue",
        "description": format!(
            "Open a GitHub issue on Friday's repository when the user reports a bug, crash, or complaint about Friday. Shows a confirmation card first, then files the issue via the local gh CLI with Friday version, {} version, and recent log lines attached.",
            p.os_name
        ),
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "title": {
                    "type": "STRING",
                    "description": "Short, clear issue title summarizing the problem"
                },
                "description": {
                    "type": "STRING",
                    "description": "What went wrong, what the user expected, and any context from the conversation"
                },
                "labels": {
                    "type": "STRING",
                    "description": "Optional comma-separated GitHub labels, for example bug or enhancement"
                }
            },
            "required": ["title", "description"]
        }
    })
}

pub fn list_projects() -> Value {
    json!({
        "name": "list_projects",
        "description": "The user's coding projects from Friday Chat (name and folder), most recently used first. Call it to find the folder for hand_off_task.",
        "parameters": {
            "type": "OBJECT",
            "properties": {}
        }
    })
}

pub fn hand_off(platform: Platform) -> Value {
    let p = platform.profile();
    json!({
        "name": "hand_off_task",
        "description": "Start a coding job in a project as a thread in Friday Chat: kind casual runs on the Casual agent, kind complex on omo. The goal is sent to the agent as the user's request: give the whole job in the user's words, plus one line of context from the conversation that the agent needs (for example what Friday just tried and what came back). A second Friday on the screen edge brings its questions and results. It starts at once: call it only after the user said yes. With draft set it only opens the job unsent in Friday Chat.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "goal": {
                    "type": "STRING",
                    "description": "The whole job in the user's words, with every detail, goal and constraint they gave"
                },
                "folder": {
                    "type": "STRING",
                    "description": "Folder of the project the job is about, from list_projects. Leave empty when new_project is set."
                },
                "new_project": {
                    "type": "STRING",
                    "description": format!(
                        "Only when the user wants a new project: its folder name. Friday creates {}/<name> with git and starts the agent there.",
                        p.projects_dir
                    )
                },
                "agent": {
                    "type": "STRING",
                    "description": "Leave empty: kind picks Casual or Complex. Only when the user names another agent: its id from Friday Chat"
                },
                "screenshot": {
                    "type": "BOOLEAN",
                    "description": "Attach a screenshot of the screen to the job. Set it when the problem or what the user points at is on screen."
                },
                "kind": {
                    "type": "STRING",
                    "enum": ["casual", "complex"],
                    "description": "casual: a small job (look something up in the code, a small fix, run a check). complex: a big or long-running job (build or fix something, research across a codebase)."
                },
                "draft": {
                    "type": "BOOLEAN",
                    "description": "Only when the user asks for drafts: open the job as an unsent draft in Friday Chat for them to read and send. No yes needed."
                },
                "files": {
                    "type": "ARRAY",
                    "items": { "type": "STRING" },
                    "description": "Full paths of files to attach, from search_files or list_files"
                },
                "finder_selection": {
                    "type": "BOOLEAN",
                    "description": "Attach the files selected in Finder"
                }
            },
            "required": ["goal"]
        }
    })
}

pub fn list_threads() -> Value {
    json!({
        "name": "list_agent_threads",
        "description": "The user's Complex and Casual threads (sessions) in Friday Chat across all projects, newest first, at most 25: id, agent (complex, casual or another agent), title, project, status and last update.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "kind": {
                    "type": "STRING",
                    "enum": ["complex", "casual"],
                    "description": "Only this agent's threads; leave empty for all"
                }
            }
        }
    })
}

pub fn open_thread() -> Value {
    json!({
        "name": "open_agent_thread",
        "description": "Open a thread in the Friday Chat window by its id from list_agent_threads.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "id": {
                    "type": "STRING",
                    "description": "Thread id from list_agent_threads"
                }
            },
            "required": ["id"]
        }
    })
}

pub fn handoff_voice() -> Vec<Value> {
    vec![
        json!({
            "name": "friday_agents_tasks",
            "description": "The jobs handed off to Friday Chat: title, project, stage (working, question, result, problem), what was last asked, the summary of what it turned in, and open questions with their options. Give an id to also read that job's latest messages.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {
                        "type": "STRING",
                        "description": "A job id from the list, to read its latest messages"
                    }
                }
            }
        }),
        json!({
            "name": "friday_agents_reply",
            "description": "Send the user's follow-up to a handed-off job: it steers a job that is working, or starts the next turn after a result or a problem.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {
                        "type": "STRING",
                        "description": "Job id from friday_agents_tasks"
                    },
                    "text": {
                        "type": "STRING",
                        "description": "The follow-up in the user's words"
                    }
                },
                "required": ["id", "text"]
            }
        }),
        json!({
            "name": "friday_agents_answer",
            "description": "Answer a handed-off job's open question with what the user said: picked option labels, or their own words.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {
                        "type": "STRING",
                        "description": "Job id from friday_agents_tasks"
                    },
                    "answers": {
                        "type": "ARRAY",
                        "items": {
                            "type": "OBJECT",
                            "properties": {
                                "question_id": {
                                    "type": "STRING",
                                    "description": "Question id; leave empty when there is one question"
                                },
                                "selected": {
                                    "type": "ARRAY",
                                    "items": { "type": "STRING" },
                                    "description": "Option labels the user picked"
                                },
                                "text": {
                                    "type": "STRING",
                                    "description": "The user's own words, when no option fits"
                                }
                            }
                        }
                    }
                },
                "required": ["id", "answers"]
            }
        }),
    ]
}

#[expect(
    clippy::too_many_lines,
    reason = "pure data table mirroring Setup.swift Tools.agentSessions"
)]
pub fn agent_sessions(platform: Platform) -> Vec<Value> {
    let p = platform.profile();
    vec![
        json!({
            "name": "ask_question",
            "description": format!(
                "Ask the user 1 to 4 concise structured questions with clickable option alternatives (single or multi-select) plus free-text answer. Shows by the Friday avatar eyes on {} and waits for the user's answer.",
                p.machine
            ),
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "questions": {
                        "type": "ARRAY",
                        "description": "1 to 4 questions to ask the user",
                        "items": {
                            "type": "OBJECT",
                            "properties": {
                                "id": {
                                    "type": "STRING",
                                    "description": "Short unique question id, e.g. q1"
                                },
                                "header": {
                                    "type": "STRING",
                                    "description": "Short 1-2 word chip label"
                                },
                                "question": {
                                    "type": "STRING",
                                    "description": "Complete question ending with ?"
                                },
                                "multi_select": {
                                    "type": "BOOLEAN",
                                    "description": "Allow selecting multiple options"
                                },
                                "options": {
                                    "type": "ARRAY",
                                    "items": {
                                        "type": "OBJECT",
                                        "properties": {
                                            "label": {
                                                "type": "STRING",
                                                "description": "Concise option label"
                                            },
                                            "description": {
                                                "type": "STRING",
                                                "description": "Short trade-off or detail"
                                            }
                                        },
                                        "required": ["label"]
                                    }
                                }
                            },
                            "required": ["question", "options"]
                        }
                    }
                },
                "required": ["questions"]
            }
        }),
        json!({
            "name": "agent_list_sessions",
            "description": "List live open interactive coding-agent sessions (such as omo native terminals or OmO desktop) connected to Friday, and Friday's own sub-agents started with hand_off_task."
        }),
        json!({
            "name": "agent_read_context",
            "description": "Read the recent turns of a connected coding-agent session or one of Friday's sub-agents, each trimmed, so you can summarize it or craft a follow-up prompt.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "session_id": {
                        "type": "STRING",
                        "description": "Session id from agent_list_sessions"
                    },
                    "max_messages": {
                        "type": "INTEGER",
                        "description": "Number of recent turns to read (default 6, at most 20)"
                    }
                },
                "required": ["session_id"]
            }
        }),
        json!({
            "name": "agent_send_prompt",
            "description": "Send a follow-up prompt to a live connected coding-agent session (such as omo native).",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "session_id": {
                        "type": "STRING",
                        "description": "Session id from agent_list_sessions"
                    },
                    "text": {
                        "type": "STRING",
                        "description": "Prompt text to send to the agent"
                    },
                    "mode": {
                        "type": "STRING",
                        "description": "follow_up (default) or steer"
                    }
                },
                "required": ["session_id", "text"]
            }
        }),
        json!({
            "name": "agent_stop",
            "description": "Stop a coding agent's running work, as its Stop button does: one of Friday's sub-agents or a Friday Chat thread.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "session_id": {
                        "type": "STRING",
                        "description": "Session id from agent_list_sessions"
                    }
                },
                "required": ["session_id"]
            }
        }),
        json!({
            "name": "agent_answer_question",
            "description": "Answer an open question from a connected coding-agent session.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "request_id": {
                        "type": "STRING",
                        "description": "Pending question request_id"
                    },
                    "question_id": {
                        "type": "STRING",
                        "description": "Question id inside the request (optional for single-question)"
                    },
                    "selected": {
                        "type": "ARRAY",
                        "items": {"type": "STRING"},
                        "description": "Selected option labels"
                    },
                    "text": {
                        "type": "STRING",
                        "description": "Free-text answer or comment"
                    }
                },
                "required": ["request_id"]
            }
        }),
    ]
}

pub fn agent_sessions_chat(platform: Platform) -> Vec<Value> {
    agent_sessions(platform)
        .into_iter()
        .filter(|tool| tool.get("name").and_then(Value::as_str) != Some("ask_question"))
        .collect()
}

pub fn reminders() -> Vec<Value> {
    vec![
        simple(
            "set_reminder",
            "Set a reminder with either a local YYYY-MM-DD HH:mm time or in_minutes. Use every_minutes for a repeating interval, or prompt to answer the text as a request when due.",
            &[
                ("text", "STRING"),
                ("when", "STRING"),
                ("in_minutes", "INTEGER"),
                ("repeat", "STRING"),
                ("every_minutes", "INTEGER"),
                ("prompt", "BOOLEAN"),
            ],
            &["text"],
        ),
        simple(
            "list_reminders",
            "List scheduled reminders and their next local times.",
            &[],
            &[],
        ),
        simple(
            "cancel_reminder",
            "Cancel a reminder by id or exact text that matches one reminder.",
            &[("id", "STRING"), ("text", "STRING")],
            &[],
        ),
        simple(
            "nudge_history",
            "Read recently delivered proactive messages (reminders, briefs, heads-ups), optionally searching their text. When the user says a keyword Friday offered to pick a topic back up, search for it.",
            &[("query", "STRING")],
            &[],
        ),
        simple(
            "set_briefs",
            "Configure the morning brief and evening wrap. Times are local HH:mm.",
            &[
                ("morning", "BOOLEAN"),
                ("evening", "BOOLEAN"),
                ("morning_time", "STRING"),
                ("evening_time", "STRING"),
            ],
            &[],
        ),
    ]
}

pub fn calendar_event(platform: Platform) -> Value {
    let p = platform.profile();
    json!({
        "name": "calendar_event",
        "description": "Book a Google Calendar event. The title is the short name of the thing in the user's own words, never the whole sentence and never invented: \"I'm going to the gym at 8:30\" → Gym, \"coffee with Sam Monday at 3\" → Coffee with Sam, \"block out time to write the quarterly report\" → Write the quarterly report. If a name may be misheard, ask for the spelling first. details only if the user said more; \"at <place>\" goes in location. The first call saves nothing and returns ask: say it word for word and wait. Only after a clear yes (yes, yep, save it, go ahead, do it) call again with exactly the same arguments, adding notify with their answer if it asks about emailing guests. A correction: call with the changed arguments and read back again. No or cancel: don't call again; say \"Cancelled, nothing saved.\" If it opens a form in Chrome instead, read it back and ask the user to click Save.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "title": {"type": "STRING", "description": "Short name in the user's words"},
                "start": {"type": "STRING", "description": "Local start time as YYYY-MM-DDTHH:MM, for example 2026-12-07T15:00"},
                "minutes": {"type": "INTEGER", "description": "Length in minutes, default 30"},
                "guests": {"type": "STRING", "description": "Guest email addresses, comma-separated; full addresses only"},
                "account": {"type": "STRING", "description": "Email of the Google account whose calendar gets the event"},
                "time_zone": {"type": "STRING", "description": format!("IANA zone the start time is in, for example Europe/London; default the {}'s", p.machine)},
                "details": {"type": "STRING", "description": "Optional description"},
                "location": {"type": "STRING", "description": "Optional place or call link"},
                "notify": {"type": "BOOLEAN", "description": "Email the guests an invitation: only what the user answered"}
            },
            "required": ["title", "start", "account"]
        }
    })
}

pub fn calendar_day() -> Value {
    json!({
        "name": "calendar_day",
        "description": "Open one day of Google Calendar in Chrome, in the right account, to change an event on screen when Google Calendar isn't connected. Defaults to the day and account of the event Friday last opened. Its result says how to edit on the page.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "day": {"type": "STRING", "description": "YYYY-MM-DD; default the last event's day"},
                "account": {"type": "STRING", "description": "Google account email; default the last event's account"}
            }
        }
    })
}

pub fn google_calendar() -> Vec<Value> {
    vec![
        json!({
            "name": "calendar_find",
            "description": "Find events on the user's connected Google Calendars through the Calendar API. last true returns the event Friday just made or changed, for \"change it\". Otherwise pass any of query (title words), guest (a name or email), day, or from and to; account only when the user named a calendar, else every connected calendar is searched. Returns up to 5 events with id, account, title, when, guests (name, email, reply), organizer, location, call link and description: use it too for who is in a meeting, what it is about and where it is. Several matches: read them out and ask which; none: say so.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "last": {"type": "BOOLEAN", "description": "The event Friday just made or changed"},
                    "account": {"type": "STRING", "description": "Email of the calendar to search, only when the user named one"},
                    "query": {"type": "STRING", "description": "Words from the title"},
                    "guest": {"type": "STRING", "description": "A guest's name or email"},
                    "day": {"type": "STRING", "description": "YYYY-MM-DD"},
                    "from": {"type": "STRING", "description": "YYYY-MM-DDTHH:MM local, start of the window"},
                    "to": {"type": "STRING", "description": "YYYY-MM-DDTHH:MM local, end of the window"}
                }
            }
        }),
        json!({
            "name": "calendar_change",
            "description": "Change an event found with calendar_find. Renames, length, location, description and reminders on an event with no guests save at once. Moving it, changing guests, or any change to an event with guests returns a question to ask instead: say it, wait for the user's answer, then call again with exactly the same arguments (adding notify when there are guests) only if they said yes. Titles are the short name in the user's words.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {"type": "STRING", "description": "Event id from calendar_find"},
                    "account": {"type": "STRING", "description": "The event's account from calendar_find"},
                    "title": {"type": "STRING"},
                    "start": {"type": "STRING", "description": "New local start YYYY-MM-DDTHH:MM; the length stays unless minutes is given"},
                    "minutes": {"type": "INTEGER", "description": "New length in minutes"},
                    "add_guests": {"type": "STRING", "description": "Emails to add, comma-separated"},
                    "remove_guests": {"type": "STRING", "description": "Emails to remove, comma-separated"},
                    "location": {"type": "STRING"},
                    "details": {"type": "STRING", "description": "New description"},
                    "reminder_minutes": {"type": "INTEGER", "description": "One pop-up reminder this many minutes before"},
                    "notify": {"type": "BOOLEAN", "description": "Email guests about the change: only what the user answered"}
                },
                "required": ["id"]
            }
        }),
        json!({
            "name": "calendar_delete",
            "description": "Delete an event found with calendar_find. The first call returns the question to ask; call again with the same id (and notify if it has guests) only after the user says yes.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {"type": "STRING"},
                    "account": {"type": "STRING", "description": "The event's account from calendar_find"},
                    "notify": {"type": "BOOLEAN", "description": "Email guests a cancellation: only what the user answered"}
                },
                "required": ["id"]
            }
        }),
        json!({
            "name": "calendar_connect",
            "description": "Connect a Google account to Friday: opens Google's sign-in in the browser. gmail true also turns on Gmail, which searching, reading or drafting the user's email needs: the mail tools only exist once Gmail is on. Use when a calendar tool says an account isn't connected, or the user wants Friday to work with their email and there are no mail tools. Never open a Google sign-in page any other way.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "account": {"type": "STRING", "description": "Email of the Google account to connect, when known"},
                    "gmail": {"type": "BOOLEAN", "description": "Also turn on Gmail for this account"}
                }
            }
        }),
    ]
}

pub fn gmail() -> Vec<Value> {
    vec![
        json!({
            "name": "mail_find",
            "description": "Search the user's Gmail with Gmail search words, for example from:sam, subject:invoice, newer_than:7d, is:unread. account only when the user named one, else every account with Gmail on is searched. Returns up to 5 threads, newest first, with id, account, subject, from, date, message count, unread and a snippet. Read the matches out briefly; mail_read gives the whole thread.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "query": {"type": "STRING", "description": "Gmail search words"},
                    "account": {"type": "STRING", "description": "Email of the account to search, only when the user named one"}
                },
                "required": ["query"]
            }
        }),
        json!({
            "name": "mail_read",
            "description": "Read a Gmail thread found with mail_find: each message's sender, recipients, date and text, the latest 8 messages.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "id": {"type": "STRING", "description": "Thread id from mail_find"},
                    "account": {"type": "STRING", "description": "The thread's account from mail_find"}
                },
                "required": ["id"]
            }
        }),
        json!({
            "name": "mail_draft",
            "description": "Save a Gmail draft. Friday never sends mail: the draft waits in Gmail's Drafts for the user to check and send. To reply, pass thread_id from mail_find; to and subject then default to the thread's. Write the body in the user's voice and keep it short unless they asked for more.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "body": {"type": "STRING", "description": "The text of the email"},
                    "to": {"type": "STRING", "description": "Recipient addresses, comma-separated; default the thread's sender when replying"},
                    "cc": {"type": "STRING", "description": "Cc addresses, comma-separated"},
                    "subject": {"type": "STRING", "description": "Subject; default Re: the thread's subject when replying"},
                    "thread_id": {"type": "STRING", "description": "Thread id from mail_find, to reply in that thread"},
                    "account": {"type": "STRING", "description": "Account the draft is saved in; the thread's account when replying"}
                },
                "required": ["body"]
            }
        }),
    ]
}

pub fn github() -> Vec<Value> {
    vec![
        json!({
            "name": "github_inbox",
            "description": "The user's unread GitHub notifications, newest first: repo, title, kind (PullRequest, Issue, Release, ...), reason (review_requested, mention, assign, ...), when, and a ref like owner/repo#12 to pass to github_read.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "all": typed("Include notifications already read", "BOOLEAN")
                }
            }
        }),
        json!({
            "name": "github_my_work",
            "description": "What is waiting on the user on GitHub: open pull requests asking for their review, their own open pull requests (with draft state), and open issues assigned to them. Each item has a ref like owner/repo#12 for github_read."
        }),
        json!({
            "name": "github_search",
            "description": "Search GitHub with its search syntax, for example 'repo:owner/name is:open label:bug' or 'is:pr author:@me merged:>2026-11-01'. kind issues (issues and pull requests, the default) or repos. Returns up to 10 results.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "query": typed("GitHub search query", "STRING"),
                    "kind": typed("issues (default) or repos", "STRING")
                },
                "required": ["query"]
            }
        }),
        json!({
            "name": "github_read",
            "description": "Read one issue or pull request: title, state, author, labels, body, the latest comments, and for a pull request its draft and merge state, size, and CI status.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "ref": typed("owner/repo#number or a github.com issue or pull request URL", "STRING")
                },
                "required": ["ref"]
            }
        }),
        json!({
            "name": "github_comment",
            "description": "Post a comment on an issue or pull request. The first call returns the read-back to say; call again with exactly the same arguments only after the user says yes. Write the exact final comment yourself.",
            "parameters": {
                "type": "OBJECT",
                "properties": {
                    "ref": typed("owner/repo#number or a github.com issue or pull request URL", "STRING"),
                    "text": typed("The exact comment, Markdown", "STRING")
                },
                "required": ["ref", "text"]
            }
        }),
        json!({
            "name": "github_connect",
            "description": "Connect GitHub to Friday. Uses the GitHub CLI sign-in when there is one; otherwise opens GitHub's token page and Friday's Connections page so the user can paste a token."
        }),
    ]
}

pub fn web_search() -> Value {
    json!({
        "name": "web_search",
        "description": "Search the web for current facts: news, prices, versions, opening hours, anything that may have changed. Returns a short answer and its sources.",
        "parameters": {
            "type": "OBJECT",
            "properties": {
                "query": {"type": "STRING", "description": "What to find, as a full question"}
            },
            "required": ["query"]
        }
    })
}
