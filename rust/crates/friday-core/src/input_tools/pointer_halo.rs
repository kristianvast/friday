use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use friday_platform::{Action, Display, GridPoint, Input, PlatformError, Rect, Screen};

use super::ScreenTarget;

#[derive(Debug)]
pub struct PointerSample {
    pub point: (f64, f64),
    pub bounds: Rect,
    pub click: bool,
}

pub(super) struct PointerHalo {
    screen: Arc<dyn Screen>,
    sample: Box<dyn Fn(PointerSample) + Send + Sync>,
    last: Mutex<Option<(f64, f64)>>,
}

impl PointerHalo {
    pub(super) fn new(
        screen: Arc<dyn Screen>,
        sample: impl Fn(PointerSample) + Send + Sync + 'static,
    ) -> Self {
        Self {
            screen,
            sample: Box::new(sample),
            last: Mutex::new(None),
        }
    }

    pub(super) fn act(
        &self,
        input: &dyn Input,
        action: &Action,
        target: ScreenTarget,
    ) -> Result<(), PlatformError> {
        let aim = match *action {
            Action::Move { to } => to,
            Action::Click { at, .. } | Action::Scroll { at, .. } => at,
            Action::Drag { from, .. } => from,
            Action::Type { .. } | Action::Hotkey { .. } => {
                return input.act(action, target.display);
            }
        };
        let mut last = self.last.lock().unwrap_or_else(PoisonError::into_inner);
        let to = aim.desktop_pixel(target.bounds);
        let from = self
            .screen
            .pointer_position()
            .ok()
            .flatten()
            .or(*last)
            .unwrap_or(to);
        let displays = self.screen.displays().unwrap_or_default();
        let scale = if cfg!(windows) {
            displays
                .iter()
                .find(|display| display.id == target.display)
                .map_or(1.0, |display| display.scale)
        } else {
            1.0
        };
        let distance = (to.0 - from.0).hypot(to.1 - from.1) / scale;
        if distance > 2.0 {
            let duration = (0.12 + distance / 5000.0).min(0.3);
            let steps = (2..=36)
                .rev()
                .find(|&n| f64::from(n) <= duration * 120.0)
                .unwrap_or(2);
            if let Some(display) = display_at(&displays, from) {
                self.emit(from, display.bounds, false);
            }
            let start = Instant::now();
            for step in 1..=steps {
                let t = f64::from(step) / f64::from(steps);
                let eased = if t < 0.5 {
                    4.0 * t.powi(3)
                } else {
                    1.0 - (-2.0 * t + 2.0).powi(3) / 2.0
                };
                let point = (
                    from.0 + (to.0 - from.0) * eased,
                    from.1 + (to.1 - from.1) * eased,
                );
                if let Some(display) = display_at(&displays, point)
                    && let Some(grid) = GridPoint::new(
                        (point.0 - display.bounds.x) / display.bounds.width * GridPoint::MAX,
                        (point.1 - display.bounds.y) / display.bounds.height * GridPoint::MAX,
                    )
                {
                    input.act(&Action::Move { to: grid }, display.id)?;
                    *last = Some(point);
                    self.emit(point, display.bounds, false);
                }
                let deadline = start + Duration::from_secs_f64(t * duration);
                std::thread::sleep(deadline.saturating_duration_since(Instant::now()));
            }
        }
        input.act(&Action::Move { to: aim }, target.display)?;
        *last = Some(to);
        self.emit(to, target.bounds, false);
        if matches!(action, Action::Move { .. }) {
            return Ok(());
        }
        if matches!(action, Action::Click { .. }) {
            std::thread::sleep(Duration::from_millis(70));
            self.emit(to, target.bounds, true);
        }
        input.act(action, target.display)?;
        if let Action::Drag { to, .. } = action {
            *last = Some(to.desktop_pixel(target.bounds));
        }
        Ok(())
    }

    fn emit(&self, point: (f64, f64), bounds: Rect, click: bool) {
        (self.sample)(PointerSample {
            point,
            bounds,
            click,
        });
    }
}

fn display_at(displays: &[Display], (x, y): (f64, f64)) -> Option<&Display> {
    displays.iter().find(|display| {
        let b = display.bounds;
        x >= b.x && x < b.x + b.width && y >= b.y && y < b.y + b.height
    })
}
