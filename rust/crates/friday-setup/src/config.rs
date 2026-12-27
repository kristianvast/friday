pub const LIVE_MODEL: &str = "gemini-live-1";
pub const WORKER_MODEL: &str = "gemini-helium";
pub const DRAW_MODEL: &str = "gemini-helium";
pub const MEMORY_MODEL: &str = "gemini-3.5-flash-lite";
pub const SUBAGENT_MODEL: &str = "gemini-4-neon";
pub const OMO_CHATGPT_MODEL: &str = "gpt-6-luna";
pub const OMO_CHATGPT_FAST_MODEL: &str = "gpt-6-luna-fast";
pub const OMO_CLAUDE_MODEL: &str = "claude-sonnet-5-5";
pub const OMO_CLAUDE_FAST_MODEL: &str = "claude-haiku-5-5";
pub const WRITER_MODEL: &str = "gemini-3.5-flash-lite";

pub const VOICES: &[&str] = &["Aoede", "Kore", "Leda", "Puck", "Charon", "Fenrir"];

pub const OMO_CHATGPT_URL: &str = "https://chatgpt.com/backend-api/codex/responses";
pub const OMO_CHATGPT_TOKEN_URL: &str = "https://auth.openai.com/oauth/token";
pub const DEFAULT_GATEWAY_URL: &str = "https://gateway.friday.vastveit.dev";
pub const DEFAULT_CONTEXT_URL: &str = "https://context.friday.vastveit.dev";
pub const DEFAULT_TESTFLIGHT_URL: &str = "https://testflight.apple.com/join/wg38agYN";
pub const DEFAULT_UPDATE_URL: &str = "https://friday.vastveit.dev/download/latest.json";
pub const DEFAULT_REPO_URL: &str = "https://github.com/kristianvast/friday";

pub const DEFAULT_TEAM_ID: &str = "CVJWS3US42";
pub const DEFAULT_FIREBASE_API_KEY: &str = "AIzaSyBOFFWj9kmKo8rGsPKNRG9eu3t_eOhTa54";
pub const CODING_PORT: u16 = 47219;

pub const DEFAULT_WRITER_EDIT_RULES: &str = "\
- You write text into the user's field; never answer a question or chat back in place of writing it.
- scope selection (text is highlighted, from a tap or the edit bar): replace; text is the rewritten highlight only,
  following input if one is given.
- scope edit when field_empty is true (or the field is blank): default to writing what the user said in input — even
  if it is a question, a prompt for an agent, or mentions Friday. Remove fillers (\"uh\", \"um\"), stutters and false
  starts, and fix punctuation, capitalization and obvious transcription slips, while keeping all of the user's
  words, tone and details intact (never rephrase, summarize, shorten or answer it). Only draft new text instead when input
  explicitly asks to write, draft, reply to, or translate something (e.g. \"write a polite decline\", \"reply saying
  yes\", \"translate to Norwegian: ...\").
- scope edit when the field already has text: if input is an edit request (e.g. \"make it shorter\", \"fix grammar\",
  \"change 3pm to 4pm\"), replace with the updated draft; if input is clearly new speech to continue the message,
  insert it cleanly (starting with a space if needed).
- Write the way the user would type it: plain, simple words in their own tone, never more formal, longer or more
  polished than asked.";

pub const DEFAULT_WRITER_TAP_RULES: &str = "\
- scope ask: replace; text is the answer to the /f line and replaces that line only.
- scope reply: replace; text is the user's next reply to the conversation, message or page shown in window or the
  image. When no message is waiting, answer the latest visible one, or write the user's likely next message for
  what is on screen. Leave out any fact you cannot see instead of inventing it.
- scope draft and the field is a request to you (a message addressed to Friday, or an instruction describing text
  to produce): replace; text is the requested text.
- scope draft and draft_ends_unfinished is true: insert; text is only the words that finish the sentence the user
  started, beginning with a space if one is needed. Do not repeat, correct or rephrase what is written.
- scope draft otherwise: replace; text is the same draft with spelling, grammar and clarity fixed. Ambiguous cases
  are drafts.
- Sound like the user: plain, simple words in their own tone, never more formal or polished than they write.";
