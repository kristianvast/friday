use std::io::{self, Write};

use friday_setup::config;
use friday_setup::env;
use friday_setup::platform::Platform;
use friday_setup::prompts::{self, CanvasSize, FridayContext, LanguageConfig, TutorialStep};
use friday_setup::tools::{self, DeclarationOptions};
use serde_json::{Value, json};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mac = Platform::Mac;
    let voice_tools = tools::declarations(&DeclarationOptions::voice(mac));
    let chat_tools = tools::declarations(&DeclarationOptions::chat(mac));
    let writer_tools = tools::writer(mac);

    let payload = json!({
        "models": {
            "liveModel": config::LIVE_MODEL,
            "workerModel": config::WORKER_MODEL,
            "drawModel": config::DRAW_MODEL,
            "memoryModel": config::MEMORY_MODEL,
            "subagentModel": config::SUBAGENT_MODEL,
            "omoChatGPTModel": config::OMO_CHATGPT_MODEL,
            "omoChatGPTFastModel": config::OMO_CHATGPT_FAST_MODEL,
            "omoClaudeModel": config::OMO_CLAUDE_MODEL,
            "omoClaudeFastModel": config::OMO_CLAUDE_FAST_MODEL,
            "writerModel": config::WRITER_MODEL,
        },
        "urls": {
            "omoChatGPTURL": config::OMO_CHATGPT_URL,
            "omoChatGPTTokenURL": config::OMO_CHATGPT_TOKEN_URL,
            "defaultGatewayURL": config::DEFAULT_GATEWAY_URL,
            "defaultContextURL": config::DEFAULT_CONTEXT_URL,
            "defaultTestFlightURL": config::DEFAULT_TESTFLIGHT_URL,
            "defaultUpdateURL": config::DEFAULT_UPDATE_URL,
            "defaultRepoURL": config::DEFAULT_REPO_URL,
        },
        "config": {
            "voices": config::VOICES,
            "defaultTeamID": config::DEFAULT_TEAM_ID,
            "defaultFirebaseAPIKey": config::DEFAULT_FIREBASE_API_KEY,
            "codingPort": config::CODING_PORT,
            "defaultWriterEditRules": config::DEFAULT_WRITER_EDIT_RULES,
            "defaultWriterTapRules": config::DEFAULT_WRITER_TAP_RULES,
        },
        "env": env::ALL,
        "tools": tools::all_builtin(mac),
        "toolSets": {
            "voice": tool_set_entries(&voice_tools),
            "chat": tool_set_entries(&chat_tools),
            "writer": tool_names(&writer_tools),
            "showsScreen": tools::SHOWS_SCREEN,
        },
        "prompts": prompts_json(mac),
    });

    let mut stdout = io::stdout().lock();
    serde_json::to_writer_pretty(&mut stdout, &payload)?;
    writeln!(stdout)?;
    Ok(())
}

fn friday_prompt(mac: Platform, chat: bool) -> String {
    prompts::friday(&FridayContext {
        platform: mac,
        chat,
        language: LanguageConfig {
            app_language_code: "en",
            app_language_name: Some("English"),
            spoken_language_name: None,
        },
        core: "__CORE__",
        recent_sessions: &["__SESSION__"],
        procedures: &["__PROCEDURE__"],
        date: "__DATE__",
        screens: "__SCREENS__",
        skill_blocks: &["__SKILLS__"],
    })
}

fn prompts_json(mac: Platform) -> Value {
    let friday_voice = friday_prompt(mac, false);
    let friday_chat = friday_prompt(mac, true);

    json!({
        "subscriptionCheck": prompts::SUBSCRIPTION_CHECK,
        "subscriptionInstructions": prompts::SUBSCRIPTION_INSTRUCTIONS,
        "structuredText": prompts::STRUCTURED_TEXT,
        "languageInstruction.default": prompts::language_instruction(
            LanguageConfig {
                app_language_code: "en",
                app_language_name: Some("English"),
                spoken_language_name: None,
            },
            false,
        ),
        "languageInstruction.chatDefault": prompts::language_instruction(
            LanguageConfig {
                app_language_code: "en",
                app_language_name: Some("English"),
                spoken_language_name: None,
            },
            true,
        ),
        "languageInstruction.voiceOnly": prompts::language_instruction(
            LanguageConfig {
                app_language_code: "en",
                app_language_name: Some("English"),
                spoken_language_name: Some("Norwegian"),
            },
            false,
        ),
        "languageInstruction.voiceAndApp": prompts::language_instruction(
            LanguageConfig {
                app_language_code: "fr",
                app_language_name: Some("French"),
                spoken_language_name: Some("Norwegian"),
            },
            false,
        ),
        "languageInstruction.chatApp": prompts::language_instruction(
            LanguageConfig {
                app_language_code: "fr",
                app_language_name: Some("French"),
                spoken_language_name: Some("Norwegian"),
            },
            true,
        ),
        "friday.voice": friday_voice,
        "friday.chat": friday_chat,
        "onboarding.voiceHello": prompts::onboarding(mac, Some(TutorialStep::VoiceHello), false),
        "onboarding.fridayInterview": prompts::onboarding(mac, Some(TutorialStep::FridayInterview), false),
        "onboarding.drawDemo": prompts::onboarding(mac, Some(TutorialStep::DrawDemo), false),
        "onboarding.drawHologram": prompts::onboarding(mac, Some(TutorialStep::DrawHologram), false),
        "onboarding.drawToAsk": prompts::onboarding(mac, Some(TutorialStep::DrawToAsk), false),
        "onboarding.fridayDrive": prompts::onboarding(mac, Some(TutorialStep::FridayDrive), false),
        "onboarding.dictation": prompts::onboarding(mac, Some(TutorialStep::Dictation), false),
        "onboarding.greeting": prompts::onboarding(mac, None, true),
        "onboarding.none": prompts::onboarding(mac, None, false),
        "onboardingTour": prompts::onboarding_tour("__NOTE__"),
        "recalled": prompts::recalled("__LINES__"),
        "memoryLearn": prompts::memory_learn(mac),
        "memoryWriting": prompts::memory_writing(mac),
        "memoryConsolidate": prompts::memory_consolidate(mac),
        "memoryDream": prompts::memory_dream(),
        "memoryLift": prompts::memory_lift(),
        "memoryProject": prompts::memory_project(),
        "saveItem": prompts::SAVE_ITEM,
        "writer": prompts::writer("__EDIT_RULES__", "__TAP_RULES__"),
        "daySummary": prompts::DAY_SUMMARY,
        "scheduledRequest": prompts::SCHEDULED_REQUEST,
        "headsUp": prompts::HEADS_UP,
        "brief.morning": prompts::brief(true),
        "brief.evening": prompts::brief(false),
        "meetingNotes": prompts::MEETING_NOTES,
        "agentFinished": prompts::AGENT_FINISHED,
        "subagentSummary": prompts::SUBAGENT_SUMMARY,
        "draw": prompts::draw(CanvasSize {
            width: 1000,
            height: 625,
        }),
        "webSearch": prompts::WEB_SEARCH,
    })
}

fn tool_names(list: &[Value]) -> Vec<&str> {
    list.iter()
        .filter_map(|tool| tool.get("name").and_then(Value::as_str))
        .collect()
}

fn tool_set_entries(list: &[Value]) -> Vec<Value> {
    list.iter()
        .map(|tool| {
            let name = tool.get("name").and_then(Value::as_str).unwrap_or_default();
            match tool.get("behavior").and_then(Value::as_str) {
                Some(behavior) => json!({ "name": name, "behavior": behavior }),
                None => json!({ "name": name }),
            }
        })
        .collect()
}
