pub mod context;
pub mod desk;
pub mod desk_locate;
pub mod desk_parse;
pub mod desk_process;
pub mod draft;
pub mod finish;
pub mod handoff;
pub mod ports;
pub mod reply;
pub mod runner;
pub mod selftest;
pub mod selftest_extra;
pub mod selftest_live;
pub mod selftest_mock;
pub mod selftest_zoo;
pub mod serve;
pub mod threads;
pub mod types;
pub mod watch;
pub mod zoo;

pub use context::{VertexSummarizer, agent_label, project_context, title_from_goal};
pub use desk::FridayAgents;
pub use runner::Subagents;
pub use types::{
    AgentTurn, AgentsLocation, CheckProgress, CommandOutput, CommandRunner, ConsentPrompter,
    DropProject, HandOffInput, HeadObserver, HeadSnapshot, Job, LaunchOutcome, PluginTurnRunner,
    ReplyInput, RunningAgentJob, ScreenshotCapturer, Stage, SubagentFuture, SubagentSummarizer,
};

use crate::selftest::Registry;

pub fn register_selftests(registry: &mut Registry) {
    registry.register("subagents", |ctx| {
        Box::pin(async move { selftest::run(&ctx.home, &ctx.settings).await })
    });
    registry.register("subagents-live", |ctx| {
        Box::pin(async move { selftest_live::run_live(&ctx.home, &ctx.settings, &ctx.args).await })
    });
    registry.register("subagents-zoo", |ctx| {
        Box::pin(async move { selftest_zoo::run(&ctx.home, &ctx.settings).await })
    });
}
