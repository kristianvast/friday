use serde::{Deserialize, Serialize};

pub(crate) const HEAD_GAP: f64 = 8.0;
pub(crate) const HEAD_MARGIN: f64 = 8.0;
pub(crate) const DEFAULT_HEAD_WIDTH: f64 = 48.0;
pub(crate) const DEFAULT_HEAD_HEIGHT: f64 = 48.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub(crate) enum DropEdge {
    Left,
    Right,
    Top,
}

impl DropEdge {
    pub(crate) const fn opposite_side(self) -> Self {
        match self {
            Self::Right => Self::Left,
            Self::Left | Self::Top => Self::Right,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct DropPlacement {
    pub(crate) edge: DropEdge,
    pub(crate) fraction: f64,
    #[serde(rename = "screenID")]
    pub(crate) screen_id: String,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub(crate) struct ScreenRect {
    pub(crate) x: f64,
    pub(crate) y: f64,
    pub(crate) width: f64,
    pub(crate) height: f64,
}

impl ScreenRect {
    pub(crate) fn is_empty(self) -> bool {
        self.width <= 0.0 || self.height <= 0.0
    }
    pub(crate) fn max_x(self) -> f64 {
        self.x + self.width
    }
    pub(crate) fn max_y(self) -> f64 {
        self.y + self.height
    }
    pub(crate) fn contains(self, px: f64, py: f64) -> bool {
        !self.is_empty() && px >= self.x && px < self.max_x() && py >= self.y && py < self.max_y()
    }
    pub(crate) fn intersects(self, other: Self) -> bool {
        !self.is_empty()
            && !other.is_empty()
            && self.x < other.max_x()
            && self.max_x() > other.x
            && self.y < other.max_y()
            && self.max_y() > other.y
    }
}

#[derive(Debug, Clone)]
pub(crate) struct HeadEntry {
    pub(crate) id: String,
    pub(crate) placement: DropPlacement,
    pub(crate) surface_width: f64,
    pub(crate) surface_height: f64,
    pub(crate) shows_card: bool,
    pub(crate) frame: ScreenRect,
}

#[derive(Debug, Clone)]
pub(crate) struct StackContext {
    pub(crate) friday_edge: DropEdge,
    pub(crate) screen_id: String,
    pub(crate) visible: ScreenRect,
    pub(crate) zoo_edge: Option<DropEdge>,
    pub(crate) zoo_frame: ScreenRect,
    pub(crate) mouse: Option<(f64, f64)>,
}

#[derive(Debug, Default)]
pub(crate) struct HeadStack {
    heads: Vec<HeadEntry>,
}

impl HeadStack {
    pub(crate) fn heads(&self) -> &[HeadEntry] {
        &self.heads
    }

    pub(crate) fn install_head(&mut self, id: &str, ctx: &StackContext) -> DropPlacement {
        if let Some(existing) = self.heads.iter().find(|h| h.id == id) {
            return existing.placement.clone();
        }
        let edge = self
            .heads
            .first()
            .map_or_else(|| ctx.friday_edge.opposite_side(), |h| h.placement.edge);
        self.heads.push(HeadEntry {
            id: id.to_owned(),
            placement: DropPlacement {
                edge,
                fraction: 0.5,
                screen_id: ctx.screen_id.clone(),
            },
            surface_width: DEFAULT_HEAD_WIDTH,
            surface_height: DEFAULT_HEAD_HEIGHT,
            shows_card: false,
            frame: ScreenRect::default(),
        });
        self.restack(ctx, Some(id))
    }

    pub(crate) fn leave_head(&mut self, id: &str, ctx: &StackContext) -> bool {
        let Some(pos) = self.heads.iter().position(|h| h.id == id) else {
            return false;
        };
        self.heads.remove(pos);
        self.restack(ctx, None);
        true
    }

    pub(crate) fn restack(&mut self, ctx: &StackContext, held_id: Option<&str>) -> DropPlacement {
        let Some(first) = self.heads.first() else {
            return DropPlacement {
                edge: ctx.friday_edge.opposite_side(),
                fraction: 0.5,
                screen_id: ctx.screen_id.clone(),
            };
        };
        let target_edge = if first.placement.edge == ctx.friday_edge
            || first.placement.screen_id != ctx.screen_id
        {
            ctx.friday_edge.opposite_side()
        } else {
            first.placement.edge
        };
        let edge = target_edge;
        let room = ctx.visible.height.max(1.0);
        let anchor = self
            .heads
            .iter()
            .position(|h| {
                held_id != Some(h.id.as_str())
                    && ctx.mouse.is_some_and(|(mx, my)| h.frame.contains(mx, my))
            })
            .or_else(|| self.heads.iter().position(|h| h.shows_card));

        let heights: Vec<f64> = self
            .heads
            .iter()
            .map(|h| h.surface_height.max(1.0))
            .collect();
        let sum: f64 = heights.iter().sum();
        let usable = (room - HEAD_MARGIN * 2.0).max(1.0);
        #[expect(
            clippy::cast_precision_loss,
            reason = "head count is small (< 100) and fits exactly in f64"
        )]
        let gaps_count = heights.len().saturating_sub(1) as f64;
        let gap = if heights.len() > 1 && sum + HEAD_GAP * gaps_count > usable {
            (usable - sum) / gaps_count
        } else {
            HEAD_GAP
        };
        let mut tops = Vec::with_capacity(heights.len());
        let mut top = 0.0;
        for &h in &heights {
            tops.push(top);
            top += h + gap;
        }
        let used = (top - gap).max(0.0);
        let mut shift = (room - used) / 2.0;
        if ctx.zoo_edge == Some(edge) && ctx.visible.intersects(ctx.zoo_frame) {
            let zoo_top = (ctx.zoo_frame.y - ctx.visible.y).max(0.0);
            let zoo_bottom = (ctx.zoo_frame.max_y() - ctx.visible.y).min(room);
            shift = if zoo_top > room - zoo_bottom {
                zoo_top - HEAD_GAP - used
            } else {
                zoo_bottom + HEAD_GAP
            };
        }
        if let Some(a) = anchor
            && let (Some(ah), Some(&atop), Some(&aheight)) =
                (self.heads.get(a), tops.get(a), heights.get(a))
        {
            shift = ah.placement.fraction * room - atop - aheight / 2.0;
        }
        if used <= usable {
            shift = shift.clamp(HEAD_MARGIN, room - HEAD_MARGIN - used);
        }
        let mut held_target = first.placement.clone();
        for (i, head) in self.heads.iter_mut().enumerate() {
            let top_i = tops.get(i).copied().unwrap_or(0.0);
            let height_i = heights.get(i).copied().unwrap_or(DEFAULT_HEAD_HEIGHT);
            let target = DropPlacement {
                edge,
                fraction: (shift + top_i + height_i / 2.0) / room,
                screen_id: ctx.screen_id.clone(),
            };
            let frame_x = if edge == DropEdge::Left {
                ctx.visible.x
            } else {
                ctx.visible.max_x() - head.surface_width
            };
            head.frame = ScreenRect {
                x: frame_x,
                y: ctx.visible.y + shift + top_i,
                width: head.surface_width,
                height: head.surface_height,
            };
            if held_id == Some(head.id.as_str()) {
                head.placement = target.clone();
                held_target = target;
            } else if anchor != Some(i) {
                head.placement = target;
            }
        }
        held_target
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ctx(friday_edge: DropEdge, screen_id: &str) -> StackContext {
        StackContext {
            friday_edge,
            screen_id: screen_id.to_owned(),
            visible: ScreenRect {
                x: 0.0,
                y: 0.0,
                width: 1440.0,
                height: 900.0,
            },
            zoo_edge: None,
            zoo_frame: ScreenRect::default(),
            mouse: None,
        }
    }

    #[test]
    fn heads_stack_opposite_friday_and_flip_when_friday_moves_to_their_edge() {
        let mut stack = HeadStack::default();
        let top_ctx = ctx(DropEdge::Top, "m1");
        let p1 = stack.install_head("a", &top_ctx);
        assert_eq!(p1.edge, DropEdge::Right);

        let right_ctx = ctx(DropEdge::Right, "m1");
        stack.restack(&right_ctx, None);
        assert_eq!(
            stack.heads().first().map(|h| h.placement.edge),
            Some(DropEdge::Left)
        );

        let left_ctx = ctx(DropEdge::Left, "m2");
        stack.restack(&left_ctx, None);
        assert_eq!(
            stack.heads().first().map(|h| h.placement.edge),
            Some(DropEdge::Right)
        );
        assert_eq!(
            stack
                .heads()
                .first()
                .map(|h| h.placement.screen_id.as_str()),
            Some("m2")
        );
    }
}
