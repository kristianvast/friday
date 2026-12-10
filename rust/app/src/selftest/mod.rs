mod chat_shot;
mod color_box;
mod dashboard;
mod dashboard_seed;
mod dashboard_shot;
mod doctor;
mod fixture;
mod geometry;
mod lasso;
mod lessons;
mod lessons_verify;
mod onboarding_seed;
mod onboarding_shots;
mod overlay;
mod png;
mod screen;
mod startup;
mod window;
mod writer;
#[cfg(any(target_os = "linux", windows))]
mod writer_shots;

use friday_core::selftest::Registry;

pub(crate) fn register(registry: &mut Registry) {
    registry.register("chat-shot", |ctx| {
        Box::pin(async move { chat_shot::run(&ctx) })
    });
    registry.register("dashboard", |ctx| {
        Box::pin(async move { dashboard::run(&ctx).await })
    });
    registry.register("dashboard-shot", |ctx| {
        Box::pin(async move { dashboard_shot::run(&ctx) })
    });
    registry.register("doctor", |ctx| Box::pin(async move { doctor::run(&ctx) }));
    registry.register("lasso", |ctx| Box::pin(async move { lasso::run(&ctx) }));
    registry.register("lessons", |ctx| Box::pin(async move { lessons::run(&ctx) }));
    registry.register("onboarding-shots", |ctx| {
        Box::pin(async move { onboarding_shots::run(&ctx) })
    });
    registry.register("overlay", |_| Box::pin(async { overlay::run() }));
    registry.register("screen", |ctx| Box::pin(async move { screen::run(&ctx) }));
    registry.register("startup", |ctx| Box::pin(async move { startup::run(&ctx) }));
    registry.register("writer", |ctx| Box::pin(async move { writer::run(&ctx) }));
}
