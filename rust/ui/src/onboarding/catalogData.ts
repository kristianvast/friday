export interface VoiceOption {
  readonly id: string;
  readonly name: string;
  readonly trait: string;
  readonly blurb: string;
}

export interface LanguageOption {
  readonly code: string;
  readonly native: string;
  readonly english: string;
  readonly rtl?: boolean;
}

export interface SkillOption {
  readonly id: string;
  readonly displayName: string;
  readonly subtitle: string;
  readonly category:
    | "Productivity"
    | "Developer"
    | "Creative"
    | "Communication"
    | "Media";
  readonly preselected: boolean;
  readonly macOnly?: boolean;
}

export const DISCOVERY_CHANNELS: readonly {
  readonly id: string;
  readonly title: string;
}[] = [
  { id: "instagramAd", title: "Instagram Ad" },
  { id: "instagram", title: "Instagram" },
  { id: "youtubeAd", title: "YouTube Ad" },
  { id: "youtube", title: "YouTube" },
  { id: "tiktok", title: "TikTok" },
  { id: "xAd", title: "X Ad" },
  { id: "x", title: "X" },
  { id: "linkedin", title: "LinkedIn" },
  { id: "reddit", title: "Reddit" },
  { id: "chatgpt", title: "ChatGPT" },
  { id: "claude", title: "Claude" },
  { id: "google", title: "Google" },
  { id: "friend", title: "A friend" },
  { id: "other", title: "Other" },
];

export const VOICE_OPTIONS: readonly VoiceOption[] = [
  { id: "Aoede", name: "Aoede", trait: "Warm default", blurb: "Warm, clear, and easy to listen to." },
  { id: "Kore", name: "Kore", trait: "Crisp", blurb: "Clean edges, direct pacing, and steady clarity." },
  { id: "Leda", name: "Leda", trait: "Light & bright", blurb: "Light and expressive; keeps things moving." },
  { id: "Puck", name: "Puck", trait: "Lively", blurb: "Upbeat and quick on its feet; great for momentum." },
  { id: "Charon", name: "Charon", trait: "Calm & even", blurb: "Even-keeled and composed; grounded delivery." },
  { id: "Fenrir", name: "Fenrir", trait: "Deep & steady", blurb: "Measured and resonant; clear and unhurried." },
];

export const LANGUAGES: readonly LanguageOption[] = [
  { code: "en", native: "English", english: "English" },
  { code: "no", native: "Norsk", english: "Norwegian" },
  { code: "sv", native: "Svenska", english: "Swedish" },
  { code: "da", native: "Dansk", english: "Danish" },
  { code: "de", native: "Deutsch", english: "German" },
  { code: "fr", native: "Français", english: "French" },
  { code: "es", native: "Español", english: "Spanish" },
  { code: "it", native: "Italiano", english: "Italian" },
  { code: "pt-BR", native: "Português (Brasil)", english: "Portuguese (Brazil)" },
  { code: "pt-PT", native: "Português", english: "Portuguese" },
  { code: "nl", native: "Nederlands", english: "Dutch" },
  { code: "pl", native: "Polski", english: "Polish" },
  { code: "fi", native: "Suomi", english: "Finnish" },
  { code: "ja", native: "日本語", english: "Japanese" },
  { code: "ko", native: "한국어", english: "Korean" },
  { code: "zh-Hans", native: "简体中文", english: "Chinese (Simplified)" },
  { code: "zh-Hant", native: "繁體中文", english: "Chinese (Traditional)" },
  { code: "ar", native: "العربية", english: "Arabic", rtl: true },
  { code: "he", native: "עברית", english: "Hebrew", rtl: true },
  { code: "hi", native: "हिन्दी", english: "Hindi" },
  { code: "tr", native: "Türkçe", english: "Turkish" },
  { code: "uk", native: "Українська", english: "Ukrainian" },
  { code: "ru", native: "Русский", english: "Russian" },
  { code: "vi", native: "Tiếng Việt", english: "Vietnamese" },
];

export const SKILL_CATALOG: readonly SkillOption[] = [
  { id: "google-workspace", displayName: "Google Workspace", subtitle: "Gmail, Calendar, Drive, Docs & Sheets", category: "Productivity", preselected: true },
  { id: "apple-notes", displayName: "Apple Notes", subtitle: "Create, search, and edit notes", category: "Productivity", preselected: true, macOnly: true },
  { id: "apple-reminders", displayName: "Apple Reminders", subtitle: "Add, list, and complete reminders", category: "Productivity", preselected: true, macOnly: true },
  { id: "notion", displayName: "Notion", subtitle: "Pages, databases, blocks, and search", category: "Productivity", preselected: true },
  { id: "obsidian", displayName: "Obsidian", subtitle: "Read, search, and edit vault notes", category: "Productivity", preselected: false },
  { id: "airtable", displayName: "Airtable", subtitle: "Records CRUD, filters, and upserts", category: "Productivity", preselected: false },
  { id: "ocr-and-documents", displayName: "OCR & Documents", subtitle: "Extract text from PDFs and scans", category: "Productivity", preselected: true },
  { id: "powerpoint", displayName: "PowerPoint", subtitle: "Create, read, and edit .pptx decks", category: "Productivity", preselected: false },
  { id: "claude-code", displayName: "Claude Code", subtitle: "Its sessions show up in Friday", category: "Developer", preselected: true },
  { id: "codex", displayName: "Codex", subtitle: "Delegate coding to Codex CLI", category: "Developer", preselected: false },
  { id: "linear", displayName: "Linear", subtitle: "Manage issues, projects, and teams", category: "Developer", preselected: true },
  { id: "github-pr-workflow", displayName: "GitHub PR Workflow", subtitle: "Branches, commits, PRs, CI, merges", category: "Developer", preselected: true },
  { id: "github-code-review", displayName: "GitHub Code Review", subtitle: "Review diffs and inline PR comments", category: "Developer", preselected: false },
  { id: "github-issues", displayName: "GitHub Issues", subtitle: "Create, triage, label, assign issues", category: "Developer", preselected: false },
  { id: "github-repo-management", displayName: "GitHub Repos", subtitle: "Clone, fork, remotes, and releases", category: "Developer", preselected: false },
  { id: "github-auth", displayName: "GitHub Auth", subtitle: "HTTPS tokens, SSH keys, gh login", category: "Developer", preselected: false },
  { id: "claude-design", displayName: "Claude Design", subtitle: "HTML prototypes, decks, and landings", category: "Creative", preselected: false },
  { id: "excalidraw", displayName: "Excalidraw", subtitle: "Hand-drawn architecture diagrams", category: "Creative", preselected: true },
  { id: "blender", displayName: "Blender", subtitle: "3D geometry, materials, and rigging", category: "Creative", preselected: false },
  { id: "imessage", displayName: "iMessage", subtitle: "Send and receive Messages", category: "Communication", preselected: true, macOnly: true },
  { id: "findmy", displayName: "Find My", subtitle: "Track devices and tags", category: "Communication", preselected: false },
  { id: "maps", displayName: "Maps", subtitle: "Geocode, POIs, routes, and timezones", category: "Communication", preselected: false },
  { id: "spotify", displayName: "Spotify", subtitle: "Play, search, queue, and playlists", category: "Media", preselected: true },
  { id: "youtube-content", displayName: "YouTube", subtitle: "Transcripts to summaries and blogs", category: "Media", preselected: false },
  { id: "polymarket", displayName: "Polymarket", subtitle: "Markets, prices, and orderbooks", category: "Media", preselected: false },
];

export const SKIP_PILLS: readonly string[] = [
  "Explain what's on my screen",
  "Show me a heart in 3D",
  "Please write a reply to this email",
  "Build me a simple landing page for my idea",
];
