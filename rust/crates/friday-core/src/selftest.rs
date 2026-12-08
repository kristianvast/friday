use std::collections::BTreeMap;
use std::future::Future;
use std::io::Write;
use std::pin::Pin;
use std::sync::Arc;

use crate::account;
use crate::agent;
use crate::agent_bridge;
use crate::audio_selftest;
use crate::calendar;
use crate::capture;
use crate::chat;
use crate::cloud_coding;
use crate::cloud_context;
use crate::files;
use crate::github;
use crate::guide;
use crate::home::FridayHome;
use crate::issue;
use crate::keyboard;
use crate::log::Log;
use crate::mcp;
use crate::meeting;
use crate::memory;
use crate::onboarding;
use crate::permissions;
use crate::plugins;
use crate::proactive;
use crate::provider;
use crate::secrets;
use crate::settings::{Settings, parse_cli_overrides};
use crate::skills;
use crate::subagents;
use crate::voice_preview;
use crate::writer;

pub type SelftestFuture = Pin<Box<dyn Future<Output = bool> + Send>>;
pub type SelftestFn = fn(SelftestContext) -> SelftestFuture;

#[derive(Debug, Clone)]
pub struct SelftestContext {
    pub home: FridayHome,
    pub settings: Arc<Settings>,
    pub args: Vec<String>,
}

pub struct Registry {
    entries: BTreeMap<&'static str, SelftestFn>,
}

impl std::fmt::Debug for Registry {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Registry")
            .field("names", &self.names())
            .finish()
    }
}

impl Default for Registry {
    fn default() -> Self {
        Self::with_builtins()
    }
}

impl Registry {
    pub fn new() -> Self {
        Self {
            entries: BTreeMap::new(),
        }
    }

    pub fn with_builtins() -> Self {
        let mut registry = Self::new();
        register_connected_services(&mut registry);
        register_voice_and_settings(&mut registry);
        registry.register("capture", |ctx| {
            Box::pin(async move { capture::selftest(&ctx.home, &ctx.settings, &ctx.args).await })
        });
        registry.register("capture-live", |ctx| {
            Box::pin(async move { capture::live_selftest(&ctx.home).await })
        });
        registry.register("chat", |ctx| {
            Box::pin(async move { chat::selftest(&ctx.home, &ctx.settings, &ctx.args).await })
        });
        registry.register("dictation", |ctx| {
            Box::pin(async move { writer::dictation_selftest(&ctx.args).await })
        });
        registry.register("end-mid-turn", |ctx| {
            Box::pin(agent::selftest::end_mid_turn(ctx.home))
        });
        registry.register("files", |_| Box::pin(async { files::selftest() }));
        registry.register("guide", |_| Box::pin(async { guide::selftest() }));
        registry.register("idle", |ctx| Box::pin(agent::selftest::idle(ctx.home)));
        registry.register("live", |ctx| Box::pin(crate::voice::selftest(ctx.home)));
        registry.register("mcp", |ctx| {
            Box::pin(async move { mcp::selftest(&ctx.home, &ctx.args).await })
        });
        registry.register("meeting", |ctx| {
            Box::pin(async move { meeting::selftest(&ctx.home).await })
        });
        registry.register("memory", |_| Box::pin(memory::selftest()));
        registry.register("memory-dream", |ctx| {
            Box::pin(async move { memory::dream_selftest(ctx.home.path()).await })
        });
        registry.register("noise", |ctx| Box::pin(agent::selftest::noise(ctx.home)));
        registry.register("open-talk", |ctx| {
            Box::pin(agent::selftest::open_talk(ctx.home))
        });
        registry.register("push-to-talk", |ctx| {
            Box::pin(agent::selftest::push_to_talk(ctx.home))
        });
        registry.register("refusal", |_| {
            Box::pin(async { agent::selftest::refusal() })
        });
        registry.register("reminders", |ctx| {
            Box::pin(async move { proactive::selftest(&ctx.home).await })
        });
        registry.register("sealed", |_| Box::pin(account::sealed_selftest()));
        registry.register("secrets", |ctx| {
            Box::pin(async move { secrets::selftest(&ctx.home) })
        });
        registry.register("provider", |ctx| {
            Box::pin(async move { provider::provider_selftest(&ctx.home, &ctx.settings).await })
        });
        registry.register("local-routing", |ctx| {
            Box::pin(async move { provider::local_routing_selftest(&ctx.home).await })
        });
        plugins::register_selftests(&mut registry);
        subagents::register_selftests(&mut registry);
        registry.register("talk-gestures", |_| {
            Box::pin(crate::talk::selftest::gestures())
        });
        registry.register("talk-over", |ctx| {
            Box::pin(agent::selftest::talk_over(ctx.home))
        });
        registry.register("updater", |_| {
            Box::pin(friday_updater::selftest::run_selftest())
        });
        registry.register("voice", |ctx| Box::pin(agent::selftest::voice(ctx.home)));
        registry.register("wake", |ctx| {
            Box::pin(async move { crate::talk::selftest::wake(&ctx.settings, &ctx.args).await })
        });
        registry.register("writer", |ctx| {
            Box::pin(async move {
                writer::selftest::selftest(&ctx.home, &ctx.settings, &ctx.args).await
            })
        });
        registry
    }

    pub fn register(&mut self, name: &'static str, func: SelftestFn) {
        self.entries.insert(name, func);
    }

    pub fn names(&self) -> Vec<&'static str> {
        self.entries.keys().copied().collect()
    }

    pub async fn run_to_writer<W: Write>(
        &self,
        name: &str,
        args: &[String],
        home_override: Option<&str>,
        out: &mut W,
    ) -> i32 {
        let Some(&test_fn) = self.entries.get(name) else {
            let known = self.names().join(", ");
            write_line(out, &format!("Unknown selftest '{name}'. Known: {known}"));
            return 2;
        };
        let Some(scratch) = home_override.filter(|s| !s.is_empty()) else {
            eprintln!(
                "Refusing to run selftest '{name}': FRIDAY_HOME must be set to a scratch folder."
            );
            write_line(out, &format!("SELFTEST FAIL {name}"));
            return 1;
        };
        let home = match FridayHome::resolve_with(Some(scratch), None) {
            Ok(home) => home,
            Err(err) => {
                eprintln!("selftest '{name}' failed to prepare FRIDAY_HOME: {err}");
                write_line(out, &format!("SELFTEST FAIL {name}"));
                return 1;
            }
        };
        Log::init(&home);
        let overrides = parse_cli_overrides(args);
        let settings = match Settings::load(&home, overrides) {
            Ok(settings) => Arc::new(settings),
            Err(err) => {
                eprintln!("selftest '{name}' failed to load settings: {err}");
                write_line(out, &format!("SELFTEST FAIL {name}"));
                return 1;
            }
        };
        let ctx = SelftestContext {
            home,
            settings,
            args: args.to_vec(),
        };
        let passed = test_fn(ctx).await;
        write_line(
            out,
            &format!("SELFTEST {} {name}", if passed { "PASS" } else { "FAIL" }),
        );
        i32::from(!passed)
    }

    pub async fn run(&self, name: &str, args: &[String]) -> i32 {
        let env_home = crate::env::Env::home();
        let mut stdout = std::io::stdout();
        self.run_to_writer(name, args, env_home.as_deref(), &mut stdout)
            .await
    }
}

fn register_connected_services(registry: &mut Registry) {
    registry.register("agent-bridge", |ctx| {
        Box::pin(async move { agent_bridge::agent_bridge_selftest(&ctx.home, &ctx.settings).await })
    });
    registry.register("calendar", |_| {
        Box::pin(async { calendar::calendar_selftest() })
    });
    registry.register("calendar-accounts", |ctx| {
        Box::pin(async move { calendar::calendar_accounts_selftest(&ctx.home).await })
    });
    registry.register("calendar-book", |ctx| {
        Box::pin(async move { calendar::calendar_book_selftest(&ctx.home).await })
    });
    registry.register("github", |ctx| {
        Box::pin(async move { github::github_selftest(&ctx.home).await })
    });
    registry.register("google-calendar", |ctx| {
        Box::pin(async move { calendar::google_calendar_selftest(&ctx.home).await })
    });
    registry.register("google-calendar-live", |ctx| {
        Box::pin(async move { calendar::google_calendar_live_selftest(&ctx.home).await })
    });
}

fn register_voice_and_settings(registry: &mut Registry) {
    registry.register("audio", |ctx| {
        Box::pin(async move { audio_selftest::selftest(&ctx.args) })
    });
    registry.register("cloud-coding", |ctx| {
        Box::pin(async move { cloud_coding::selftest::selftest(&ctx.home).await })
    });
    registry.register("cloud-context", |ctx| {
        Box::pin(async move { cloud_context::selftest(&ctx.home).await })
    });
    registry.register("draw-aloud", |ctx| {
        Box::pin(agent::selftest::draw_aloud(ctx.home))
    });
    registry.register("issue", |ctx| {
        Box::pin(async move { issue::selftest(&ctx.home).await })
    });
    registry.register("keyboard", |_| Box::pin(async { keyboard::selftest() }));
    registry.register("lasso-live", |ctx| {
        Box::pin(agent::selftest::lasso_live(ctx.home))
    });
    registry.register("meeting-tap", |ctx| {
        Box::pin(async move { meeting::tap_selftest(&ctx.home, &ctx.args).await })
    });
    registry.register("memory-read", |ctx| {
        Box::pin(agent::selftest::memory_read(ctx.home))
    });
    registry.register("memory-write", |ctx| {
        Box::pin(agent::selftest::memory_write(ctx.home))
    });
    registry.register("omo-subscriptions", |ctx| {
        Box::pin(async move {
            provider::omo_subscriptions_selftest(&ctx.home, &ctx.settings, &ctx.args).await
        })
    });
    registry.register("friday-onboarding", |ctx| {
        Box::pin(async move {
            onboarding::selftest::friday_onboarding_selftest(&ctx.home, &ctx.settings)
        })
    });
    registry.register("onboarding", |ctx| {
        Box::pin(async move { onboarding::selftest::onboarding_selftest(&ctx.home, &ctx.settings) })
    });
    registry.register("permissions", |ctx| {
        Box::pin(async move { permissions::selftest(&ctx.home) })
    });
    registry.register("skills", |ctx| {
        Box::pin(async move { skills::selftest(&ctx.home) })
    });
    registry.register("soak", |ctx| {
        Box::pin(agent::selftest::soak(ctx.home, ctx.args))
    });
    registry.register("voice-preview", |_| {
        Box::pin(async { voice_preview::selftest() })
    });
    registry.register("web-search", |ctx| {
        Box::pin(agent::selftest::web_search(ctx.home))
    });
}

fn write_line<W: Write>(out: &mut W, line: &str) {
    let _written = writeln!(out, "{line}").ok();
}
