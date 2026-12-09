#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SkillDef {
    pub id: &'static str,
    pub display_name: &'static str,
    pub snippet: Option<&'static str>,
    pub chat_only: bool,
    pub required_bin: Option<&'static str>,
    pub setup_note: Option<&'static str>,
}

const fn unavailable(id: &'static str, display_name: &'static str) -> SkillDef {
    SkillDef {
        id,
        display_name,
        snippet: None,
        chat_only: true,
        required_bin: None,
        setup_note: None,
    }
}

const fn builtin(
    id: &'static str,
    display_name: &'static str,
    snippet: &'static str,
    required_bin: Option<&'static str>,
    setup_note: Option<&'static str>,
) -> SkillDef {
    SkillDef {
        id,
        display_name,
        snippet: Some(snippet),
        chat_only: true,
        required_bin,
        setup_note,
    }
}

const fn mac_only(id: &'static str, display_name: &'static str, snippet: &'static str) -> SkillDef {
    if cfg!(target_os = "macos") {
        builtin(id, display_name, snippet, None, None)
    } else {
        unavailable(id, display_name)
    }
}

const GH_NOTE: Option<&str> = Some("Install GitHub CLI (gh) and run gh auth login.");

pub const CATALOG: &[SkillDef] = &[
    unavailable("google-workspace", "Google Workspace"),
    mac_only(
        "apple-notes",
        "Apple Notes",
        "Use run_shell with osascript targeting \"Notes\" to list, search, read, create, or update Apple Notes.",
    ),
    mac_only(
        "apple-reminders",
        "Apple Reminders",
        "Use run_shell with osascript targeting \"Reminders\" to list reminder lists and reminders, add items, or mark them completed.",
    ),
    unavailable("notion", "Notion"),
    builtin(
        "obsidian",
        "Obsidian",
        "Use run_shell to locate Obsidian vaults and read, search, or edit Markdown files directly, or open_url with obsidian:// links.",
        None,
        Some("Install Obsidian and open a vault."),
    ),
    unavailable("airtable", "Airtable"),
    unavailable("ocr-and-documents", "OCR & Documents"),
    unavailable("powerpoint", "PowerPoint"),
    builtin(
        "claude-code",
        "Claude Code",
        "Use run_shell with the claude CLI (e.g. claude -p) for coding tasks, or agent_* tools when a live session is connected.",
        Some("claude"),
        Some("Install the claude CLI and sign in."),
    ),
    builtin(
        "codex",
        "Codex",
        "Use run_shell with the codex CLI (e.g. codex exec) to delegate coding tasks.",
        Some("codex"),
        Some("Install the codex CLI and sign in."),
    ),
    unavailable("linear", "Linear"),
    builtin(
        "github-pr-workflow",
        "GitHub PR Workflow",
        "Use run_shell with git and gh pr (create, status, checks, merge, view) for branches, commits, pull requests, and CI.",
        Some("gh"),
        GH_NOTE,
    ),
    builtin(
        "github-code-review",
        "GitHub Code Review",
        "Use run_shell with gh pr diff, gh pr view, gh pr review, and git diff to inspect diffs and post PR reviews (confirm before submitting public comments).",
        Some("gh"),
        GH_NOTE,
    ),
    builtin(
        "github-issues",
        "GitHub Issues",
        "Use run_shell with gh issue (list, view, create, edit, comment) to triage and manage GitHub issues.",
        Some("gh"),
        GH_NOTE,
    ),
    builtin(
        "github-repo-management",
        "GitHub Repos",
        "Use run_shell with gh repo, gh release, and git to clone, fork, inspect remotes, and manage repositories.",
        Some("gh"),
        GH_NOTE,
    ),
    builtin(
        "github-auth",
        "GitHub Auth",
        "Use run_shell with gh auth status, gh auth switch, and ssh -T git@github.com to check or troubleshoot GitHub authentication.",
        Some("gh"),
        GH_NOTE,
    ),
    unavailable("claude-design", "Claude Design"),
    unavailable("excalidraw", "Excalidraw"),
    builtin(
        "blender",
        "Blender",
        "Use run_shell with blender --background --python to generate or edit 3D scenes, meshes, and renders.",
        Some("blender"),
        Some("Install Blender and ensure the blender binary is available."),
    ),
    mac_only(
        "imessage",
        "iMessage",
        "Use run_shell with osascript targeting \"Messages\" to inspect recent chats or prepare a message; never send without explicit user confirmation.",
    ),
    unavailable("findmy", "Find My"),
    builtin(
        "maps",
        "Maps",
        "Use open_url with maps://?q=... or maps://?saddr=...&daddr=... to look up places and directions in Apple Maps.",
        None,
        None,
    ),
    builtin(
        "spotify",
        "Spotify",
        "Use run_shell with osascript targeting \"Spotify\" to inspect the current track, play/pause, skip tracks, or play a Spotify URI.",
        None,
        Some("Install Spotify."),
    ),
    unavailable("youtube-content", "YouTube"),
    unavailable("polymarket", "Polymarket"),
];
