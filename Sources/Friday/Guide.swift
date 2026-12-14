import Foundation

enum Guide {
    static let name = "friday_guide"
    private static let sections: [String: String] = [
        "talk": """
            Tap the right ⌥ Option key once to talk openly: Friday listens and answers until you tap it again. This works everywhere, text fields included. \
            Or hold the key to talk: she hears you only while it is down and answers when you let go; hold again for the next question. \
            She keeps the half second before the press, so start speaking as you press. \
            Option shortcuts like ⌥2 for @ still type normally and never wake her. Without Accessibility the key is off, \
            and the drop shows a message with a link to the setting. \
            Hold right ⌥ and press Esc to stop the conversation and whatever she is doing. \
            Or just say "Hey Friday": she listens for her wake phrase on the Mac itself and opens a conversation when she hears it. \
            Change the phrase or turn it off in Dashboard > Voice & Keys > Wake Word, or from the menu. A conversation closes by itself after 30 seconds of quiet, \
            or after a few turns of only background noise. You can also use Talk on the drop.
            """,
        "write": """
            Put the cursor in any text field, double tap the right ⌥ Option key and tap it once more without saying anything: Friday writes there. In an empty field she \
            drafts a reply to the conversation or page around it, in your tone. With a draft she fixes it; if the draft \
            stops mid-sentence she continues it. With text selected she rewrites only the selection. If the field holds \
            an instruction ("invite the team to lunch on Friday, casual") she replaces it with the result, and a line \
            starting with /f is a question to her whose answer replaces that line. Small eyes sit by the cursor while she \
            works; click them or press Esc to cancel. Nothing in the field changes until the result is ready. \
            The double tap opens the edit bar over the field. It starts listening right away: say what to change \
            and tap right ⌥ to send, transcribed on this Mac; tap without saying anything and she writes from context as above. Start typing instead and the listening stops; press Return \
            to send. The bar stays open for more rounds; Esc or a click outside closes it. \
            Friday never reads or writes password fields. The result goes into whatever field has focus when it is \
            ready, typed in when the field can't be written directly; the clipboard is never touched. Writing uses the text of the front window and your recent activity as context. \
            In a conversation or chat you can also ask Friday to write or edit the focused field ("reply to this", \
            "make that shorter"): she writes the text herself, it goes in straight away, and Cmd+Z undoes it. She can \
            also read your projects and their docs anywhere in your home folder, read-only, except private keys, \
            ~/Library and .env files.
            """,
        "setup": """
            Follow the island checklist. Allow Microphone, Screen Recording, and Accessibility, then sign in for free \
            or use an existing Google Cloud project. You can say Yes or Skip when asked to seed memory from your \
            Mac account, git config, and local GitHub CLI account. Then a lesson window walks through the right ⌥ key one step at a time: tap or hold to talk, \
            double tap then tap again to reply, double tap and talk, double tap and type. \
            Only the current step's gesture works until it is done. \
            If a permission was denied, reopen it from the checklist or System Settings → Privacy & Security.
            """,
        "desktop": """
            Ask Friday what is on your screen, to open or switch apps and tabs, or to click and type for you. She works from what she sees on the screen. \
            Friday sees the screen with the pointer by default; ask to see another display by number. \
            When she clicks, the pointer glides there with a ring and her face riding along, in her eye colour, and pulses on the click; she sends several steps at once \
            and, while she works, keeps watching the screen. Move the mouse or type to pause her; she waits until you have been still for a second. \
            Press Esc twice to stop her. Before she sends, deletes or buys, a short countdown sits at the spot; press any key or click to cancel. \
            Pointer speed (Slow, Normal, Fast) is on the Voice page. \
            Friday asks before sending messages, spending money, deleting things, changing account/security settings, \
            or doing something irreversible. \
            Ask her to show you where something is or how something works and she draws on the screen: rings, arrows, labels, notes \
            and clean 3D holograms and diagrams, each tied to a spoken line. Every drawing is saved as a lesson; ask her to replay one.
            """,
        "drop": """
            Friday lives in a small black drop. Drag it to any screen edge or corner and it latches there; drag it into \
            the notch to dock it. It stays visible when Friday is idle, except during a full-screen video, where the heads tuck smoothly into their edge or notch until you point at them \
            (Appearance, Hide during full-screen video). It moves to whichever screen your pointer is on. \
            Rest the pointer on it for Talk, Chat, and Dashboard, or click her eyes to open Agent Home. Chat \
            opens the drop into a line to type on; your messages and her replies appear as glass bubbles beside it, \
            and Esc or a click elsewhere closes it. While Friday works, the drop only shows a small animation. \
            A dot means Friday has something for you; click her message to read it.
            """,
        "chat": """
            Double-tap Control (⌃) anywhere or click Friday's eyes to type right in the drop. Type and press Enter; \
            Friday can use the same tools and memory as by voice. Messages sent while she replies wait their turn. \
            The plus button starts a new chat, and a new chat starts on its own after 30 idle minutes. Pick Casual \
            or Complex in the drop's line to send your message straight to that coding agent in Friday Chat \
            instead: a second Friday on the screen edge brings its questions and answer. Tap the picked one again \
            to talk to Friday herself. The folder button picks the project they work in, from the same list as \
            Friday Chat, or starts a new one. The arrows button opens Friday Chat. With cloud context on, chats also \
            appear in Friday on your iPhone, and a task sent from the iPhone asks on the island before it starts as \
            a Casual thread; Account, Cloud context has a switch to run those without asking.
            """,
        "memory": """
            Friday keeps a local Git-backed Markdown memory under memory/ (core.md for standing notes and your profile, \
            plus notes/, people/, sessions/, and ARCHIVE.md). Ask Friday to remember a fact, preference, procedure, or \
            person, or to recall what she knows. To keep something for later, drag a link, image, PDF or file onto the \
            island, paste a link and say save it, or send it in chat or by text message: Friday reads it, files it in a \
            collection with a short summary and its source, and keeps the original in memory/files/ (synced encrypted \
            with Cloud Context). Relevant memories surface automatically on each turn with where they came from, the \
            morning brief brings back one saved thing, and a periodic shrink pass lets old, unused notes fade. Edit core.md, browse notes, or view git history in \
            Dashboard > Memory. Meeting notes: when a call app or browser starts using the microphone, Friday asks \
            "Take notes on this call?" (or use Take Meeting Notes in the menu). She records you and the call, \
            transcribes both on this Mac, tells voices apart, and when the call ends saves a summary with decisions and \
            action items as a meeting note, so you can ask "what did we agree with Anna?". Audio and transcript stay in \
            meetings/. Turn the offer off in Dashboard > Voice.
            """,
        "activity": """
            Friday quietly keeps a local log of what you have on screen (app, window title, and visible window text) \
            plus concise daily summaries in activity.sqlite. Window text is kept 7 days and summaries until you delete them; \
            screenshots Friday takes while you talk or chat are kept 24 hours and shown in Dashboard > Timeline. Ask "what was I just doing", "what was I doing yesterday", \
            or "where did I see X", or browse Dashboard > Timeline. Password managers, private windows, sign-in pages, \
            and banking or payment sites are never captured, and secrets are masked. Pause capture or manage ignored \
            apps and websites, or delete everything captured, in Dashboard > Privacy, or say "pause memory for an hour".
            """,
        "reminders": """
            Ask Friday to set one-off or repeating reminders, or scheduled prompts that check your day when due. You \
            can also turn on a morning brief and evening wrap with custom times, and allow short nudges (up to four a \
            day). Manage reminders, briefs, nudges, and recent delivered messages in Dashboard > Reminders.
            """,
        "connections": """
            Friday registers herself as an MCP server in Claude Code, Codex, VS Code, Claude Desktop, and Cursor, so \
            those apps can read core.md, search Markdown notes and screen activity, open verbatim snapshots, read daily \
            summaries. She also uses external MCP servers: the Connections page in the Dashboard lists \
            the ones found in your Claude configs plus any you add, and their tools work by voice and in chat. \
            Built-in and MCP skills can also be toggled on the Connections page (saved in skills.json): ready Mac and CLI \
            skills guide text chat through tools Friday already has, and hosted MCP skills register their server connection \
            automatically. \
            Extensions add new tools, a line of instructions and background notes to Friday. The Extensions page in the \
            Dashboard lists reviewed community extensions from github.com/kristianvast/friday-extensions; Install shows what \
            one adds and asks first, and each can be switched off or removed there. Friday Desktop, the app that runs handed-off coding jobs, installs from the same page in one click. Anyone can share their own by pull request. \
            Open interactive coding agents (such as omo native in any terminal or OmO desktop) can also connect over \
            Friday's local Agent Bridge socket: finished turns and questions appear as a dot and preview bubble by \
            Friday's eyes (hover or click to answer directly or ask Friday), and route to your iPhone only once you are away from \
            your Mac (locked, asleep, or idle) and have not opened them there. Set the idle time in Dashboard > Agent Sessions. \
            Big, long-running jobs can be handed off: Friday asks first, then starts the job as a thread in Friday \
            Chat on omo or another agent set up there (she opens Friday Chat when it is closed; its folder is set \
            in Dashboard > Connections). Each job gets a second Friday on another screen edge that watches the thread \
            and shows every question and every result in simple words in the same mini chat: hover it to answer or \
            to say what to do next. Closing a card closes that task; the thread stays in Friday Chat. \
            Google Calendar: Friday books, finds, changes and deletes events on your Google Workspace and Gmail calendars through \
            the Calendar API, reading each one back and waiting for your yes before saving, moving, changing guests or \
            deleting. Ask who is in a meeting, what it is about or where it is and she reads its guests and their replies, \
            the description, the place and the call link. Signing in to Friday with Google connects that account's calendar \
            (Gmail too if you tick it); add more Google accounts and switch Calendar and Gmail per account under Friday in \
            other apps in Dashboard > Connections. Gmail: she searches your mail, reads threads and writes drafts that wait \
            in Drafts for you to send; she never sends mail herself. \
            Without a connected calendar she opens the filled-in Google Calendar form in Chrome and you click Save.
            """,
        "account": """
            Sign in for free with Google or an email link from the checklist, the menu or the Account page. Free use \
            has a daily limit. \
            Or use your own key on the Account page: a Gemini key runs everything; an OpenAI key runs voice through \
            OpenAI Realtime, plus chat, writing, memory, web search and screen control (driven by gpt-5.4-mini); OpenRouter, Anthropic and custom keys need a Gemini key for voice. \
            Cloud context on the Account page, off by default, keeps an encrypted copy of memory and the last \
            week of activity for agents off this Mac. Create an agent token there (read, or read and write), and turning \
            it off deletes the copy.
            """,
        "settings": """
            Open the Dashboard from the drop, the menu or ⌘, in chat. Pages: Home (status and permissions), Memory, \
            Timeline, Reminders, Voice & keys, Appearance, Connections, Extensions, Privacy & permissions \
            (memory capture pause, ignore list, Launch at Login), Account, and Help \
            (this manual, what's new, Replay onboarding, Quit). Replay shows the welcome splash again and \
            repeats the lesson window; granted permissions stay hidden. Friday always starts quietly, at login or when opened, without opening the microphone. \
            If something in Friday breaks or misbehaves, tell her and she can open a GitHub issue for you after you confirm (uses the local gh CLI).
            """,
    ]

    static func run(_ arguments: JSON) -> JSON {
        let topic = (arguments["topic"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let section = sections[topic] { return ["topic": topic, "guide": section] }
        return ["guide": "Friday’s manual. Choose a topic to read a section.", "topics": sections.keys.sorted()]
    }

    static func selftest() -> Bool {
        let parameters = Tools.guide["parameters"] as? JSON
        let properties = parameters?["properties"] as? JSON
        let index = run([:])["topics"] as? [String] ?? []
        let talk = run(["topic": " TALK "])
        return Tools.guide["name"] as? String == name && properties?["topic"] != nil
            && index.contains("drop") && index.contains("setup") && index == run(["topic": "unknown"])["topics"] as? [String]
            && talk["topic"] as? String == "talk" && (talk["guide"] as? String)?.contains("right ⌥") == true
            && index.allSatisfy { run(["topic": $0])["guide"] as? String != nil }
    }
}
