use super::*;
use crate::ai::chat::toolbar;
use serde::{Deserialize, Serialize};
use std::{cell::Cell, rc::Rc};

#[derive(Default)]
pub(in crate::ui) struct PanelState {
    placement: Placement,
    pub(in crate::ui) anchor: Rc<Cell<Option<Point<Pixels>>>>,
    stage: Rc<Cell<Option<Bounds<Pixels>>>>,
    transition: Option<(Transition, f32)>,
    loaded: bool,
    changed: bool,
    drag: Option<(Drag, Point<Pixels>, Placement)>,
}

#[derive(Clone, Copy)]
enum Drag {
    Move,
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}
impl Drag {
    const CORNERS: [Self; 4] = [
        Self::TopLeft,
        Self::TopRight,
        Self::BottomLeft,
        Self::BottomRight,
    ];

    fn left(self) -> bool {
        matches!(self, Self::TopLeft | Self::BottomLeft)
    }
    fn top(self) -> bool {
        matches!(self, Self::TopLeft | Self::TopRight)
    }
    fn cursor(self) -> CursorStyle {
        match self {
            Self::Move => CursorStyle::OpenHand,
            Self::TopLeft | Self::BottomRight => CursorStyle::ResizeUpLeftDownRight,
            Self::TopRight | Self::BottomLeft => CursorStyle::ResizeUpRightDownLeft,
        }
    }
}

#[derive(Clone, Copy, Serialize, Deserialize, Debug, PartialEq)]
#[serde(default)]
struct Placement {
    floating: bool,
    right: f32,
    top: f32,
    width: f32,
    height: f32,
}
impl Default for Placement {
    fn default() -> Self {
        Self {
            floating: false,
            right: 16.,
            top: 16.,
            width: 380.,
            height: 540.,
        }
    }
}
impl PanelState {
    pub(in crate::ui) fn fraction(&self) -> f32 {
        self.transition
            .map_or(f32::from(self.floating()), |(_, value)| value)
    }

    pub(in crate::ui) fn switching(&self) -> bool {
        self.transition.is_some()
    }

    fn toggle(&mut self, now: Instant, reduced: bool) {
        let from = self.fraction();
        self.drag = None;
        self.placement.floating = !self.floating();
        self.transition = Some((Transition::ease_in_out(from), from));
        self.advance(now, reduced);
    }

    pub(super) fn advance(&mut self, now: Instant, reduced: bool) {
        if let Some((mut motion, _)) = self.transition {
            let (value, moving) = motion.set(
                f32::from(self.floating()),
                now,
                Duration::from_millis(180),
                reduced,
            );
            self.transition = moving.then_some((motion, value));
        }
    }

    pub(in crate::ui) fn floating(&self) -> bool {
        self.placement.floating
    }
}

impl Placement {
    fn dock(workspace: bool, viewport: f32, h: f32, requested: f32) -> Self {
        if workspace {
            Placement {
                top: 0.,
                right: 0.,
                height: h,
                width: geometry(viewport, requested).width,
                ..Self::default()
            }
        } else {
            let inset = crate::ui::terminal_files::TOOLS_INSET;
            Placement {
                top: inset,
                right: inset,
                height: h - 2. * inset,
                width: crate::ui::terminal_files::panel_width(requested, viewport) - inset,
                ..Self::default()
            }
        }
    }

    // These interpolated frames never replace the saved, draggable placement.
    fn interpolate_dock(self, dock: Self, fraction: f32) -> Self {
        let mix = |a, b| a + (b - a) * fraction;
        Self {
            right: mix(dock.right, self.right),
            top: mix(dock.top, self.top),
            width: mix(dock.width, self.width),
            height: mix(dock.height, self.height),
            ..self
        }
    }

    fn flight(self, reveal: f32, icon_right: f32, icon_top: f32) -> Self {
        let scale = 0.04 + 0.96 * reveal;
        let width = self.width * scale;
        let height = self.height * scale;
        let arc = self.height * 0.18 * reveal * (1. - reveal);
        Self {
            right: icon_right + (self.right + self.width * 0.5 - icon_right) * reveal - width * 0.5,
            top: icon_top + (self.top + self.height * 0.5 - icon_top) * reveal + arc - height * 0.5,
            width,
            height,
            ..self
        }
    }

    fn fit(mut self, w: f32, h: f32) -> Self {
        let max_w = (w - 16.).max(0.);
        let max_h = (h - 16.).max(0.);
        self.width = self.width.clamp(320_f32.min(max_w), max_w);
        self.height = self.height.clamp(350_f32.min(max_h), max_h);
        self.right = self.right.clamp(8., (w - 8. - self.width).max(8.));
        self.top = self.top.clamp(8., (h - 8. - self.height).max(8.));
        self
    }
    fn drag(mut self, handle: Drag, dx: f32, dy: f32, w: f32, h: f32) -> Self {
        if matches!(handle, Drag::Move) {
            self.right -= dx;
            self.top += dy;
        } else {
            // Clamp the moving edges before updating the offsets, so the
            // opposite corner stays put even at the minimum size.
            let left = handle.left();
            let top = handle.top();
            let max_width = if left {
                w - self.right
            } else {
                self.width + self.right
            } - 8.;
            let max_height = if top {
                self.height + self.top
            } else {
                h - self.top
            } - 8.;
            let width = (self.width + if left { -dx } else { dx })
                .clamp(320_f32.min(self.width), max_width.max(self.width));
            let height = (self.height + if top { -dy } else { dy })
                .clamp(350_f32.min(self.height), max_height.max(self.height));
            if !left {
                self.right += self.width - width;
            }
            if top {
                self.top += self.height - height;
            }
            self.width = width;
            self.height = height;
        }
        self.fit(w, h)
    }
}

impl Nauterm {
    pub(super) fn load_assistant_layout(&mut self, cx: &mut Context<Self>) {
        if self.assistant_layout.loaded || !self.resources_ready() || self.startup_blocked() {
            return;
        }
        self.assistant_layout.loaded = true;
        let store = self.store.clone();
        cx.spawn(async move |this, cx| {
            if let Ok(Some(data)) = store.ai_placement().await
                && let Ok(layout) = serde_json::from_str(&data)
            {
                let _ = this.update(cx, |this, cx| {
                    if !this.assistant_layout.changed {
                        this.assistant_layout.placement = layout;
                        cx.notify();
                    }
                });
            }
        })
        .detach();
    }
    fn save_placement(&mut self, cx: &mut Context<Self>) {
        self.assistant_layout.changed = true;
        if self.startup_blocked() {
            return;
        }
        let Ok(data) = serde_json::to_string(&self.assistant_layout.placement) else {
            return;
        };
        let store = self.store.clone();
        cx.spawn(async move |_, _| {
            let _ = store.save_ai_placement(data).await;
        })
        .detach();
    }
    pub(in crate::ui) fn visible_chat(&self) -> Option<&Entity<Chat>> {
        self.workspace_assistants
            .get(&self.data.selected_workspace)?
            .chat
            .as_ref()
    }
    pub(in crate::ui) fn assistant_badge(&self, cx: &App) -> Option<AnyElement> {
        if self.assistant_open() {
            return None;
        }
        let running = self.visible_chat()?.read(cx).activity()?;
        Some(
            div()
                .absolute()
                .top(px(2.))
                .right(px(2.))
                .size(px(8.))
                .rounded_full()
                .bg(if running {
                    self.assistant_accent()
                } else {
                    rgb(0x28ac70)
                })
                .into_any_element(),
        )
    }
    pub(in crate::ui) fn assistant_panel_actions(
        &self,
        p: Palette,
        cx: &Context<Self>,
    ) -> AnyElement {
        let floating = self.assistant_layout.floating();
        let placement = toolbar::button("ai-toggle-floating", p)
            .icon(if floating {
                IconName::PanelRight
            } else {
                IconName::ExternalLink
            })
            .tooltip(if floating {
                "ai.action.dockPanel"
            } else {
                "ai.action.floatPanel"
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.assistant_layout
                    .toggle(Instant::now(), cx.reduce_motion());
                this.refresh_terminal_files(window, cx);
                this.workspace_assistant_drag = None;
                this.save_placement(cx);
                cx.notify();
            }));
        div()
            .flex()
            .items_center()
            .flex_shrink_0()
            .child(
                div()
                    .mx(px(toolbar::DIVIDER_MARGIN))
                    .w(px(1.))
                    .h(px(16.))
                    .bg(p.border),
            )
            .child(placement)
            .child(
                toolbar::button("ai-minimize", p)
                    .ml(px(toolbar::GAP))
                    .icon(IconName::Minus)
                    .tooltip("ai.action.minimizePanel")
                    .on_click(cx.listener(|this, _, window, cx| this.toggle_assistant(window, cx))),
            )
            .into_any_element()
    }
    pub(super) fn assistant_header(&self, chat: &Entity<Chat>, cx: &Context<Self>) -> AnyElement {
        let p = chat.read(cx).palette();
        div()
            .flex()
            .items_center()
            .flex_shrink_0()
            .w_full()
            .pr(px(8.))
            .text_color(p.text)
            .child(Chat::workspace_toolbar(chat, cx))
            .child(self.assistant_panel_actions(p, cx))
            .into_any_element()
    }
    pub(super) fn floating_assistant(
        &self,
        body: AnyElement,
        w: f32,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let Some(state) = self
            .workspace_assistants
            .get(&self.data.selected_workspace)
            .filter(|state| state.open || state.amount > 0.)
        else {
            return body;
        };
        let Some(chat) = state.chat.as_ref() else {
            return body;
        };
        let p = chat.read(cx).palette();
        let dark =
            p.background.r * 0.2126 + p.background.g * 0.7152 + p.background.b * 0.0722 < 0.5;
        let viewport = f32::from(window.viewport_size().width);
        let h = f32::from(window.viewport_size().height) - 44.;
        let layout = &self.assistant_layout;
        let bounds = layout.placement.fit(w, h);
        let workspace = self.workspace_assistant_scope();
        let dock = Placement::dock(workspace, viewport, h, state.width);
        let full = bounds.interpolate_dock(dock, layout.fraction());
        let reveal = state.amount;
        let frame = if reveal < 1. {
            let icon = layout
                .anchor
                .get()
                .unwrap_or(point(px(viewport - 24.), px(22.)));
            let (right, top) = layout.stage.get().map_or((px(viewport), px(44.)), |stage| {
                (stage.right(), stage.top())
            });
            full.flight(reveal, f32::from(right - icon.x), f32::from(icon.y - top))
        } else {
            full
        };
        let stage = layout.stage.clone();
        let interactive = state.open && !layout.switching() && reveal >= 1.;
        // Keep the chat at its natural width. Blend into the toolbar glyph
        // before the animated surface gets too small for the composer.
        let content = ((reveal - 0.50) * 2.).clamp(0., 1.);
        let radius = if workspace {
            12. * layout.fraction()
        } else {
            12.
        };
        let owner = cx.weak_entity();
        div()
            .relative()
            .flex()
            .flex_1()
            .h_full()
            .min_w_0()
            .min_h_0()
            .on_prepaint(move |bounds, _, _| stage.set(Some(bounds)))
            .child(
                div()
                    .absolute()
                    .top_0()
                    .bottom_0()
                    .left_0()
                    .right(px(self.workspace_assistant_inset(window)))
                    .flex()
                    .overflow_hidden()
                    .child(body),
            )
            .child(
                div()
                    .id("floating-assistant")
                    .absolute()
                    .right(px(frame.right))
                    .top(px(frame.top))
                    .w(px(frame.width))
                    .h(px(frame.height))
                    .opacity((reveal * 5.).min(1.))
                    .flex()
                    .flex_col()
                    .min_h_0()
                    .when(interactive, |panel| panel.occlude())
                    .rounded(px(radius))
                    .bg(p.background)
                    .border_1()
                    .border_color(p.border)
                    .shadow(vec![
                        gpui_kit::base::box_shadow(
                            px(0.),
                            px(4.),
                            px(8.),
                            px(-3.),
                            rgb(0).opacity(if dark { 0.30 } else { 0.12 }).into(),
                        ),
                        gpui_kit::base::box_shadow(
                            px(0.),
                            px(1.),
                            px(2.5),
                            px(-1.),
                            rgb(0).opacity(if dark { 0.16 } else { 0.06 }).into(),
                        ),
                    ])
                    .child(
                        div()
                            .relative()
                            .flex_1()
                            .min_h_0()
                            .overflow_hidden()
                            .when(content > 0., |surface| {
                                surface.child(
                                    div()
                                        .absolute()
                                        .left(px((frame.width - full.width) * 0.5))
                                        .top(px((frame.height - full.height) * 0.5))
                                        .w(px((full.width - 2.).max(0.)))
                                        .h(px((full.height - 2.).max(0.)))
                                        .opacity(content)
                                        .flex()
                                        .flex_col()
                                        .child(
                                            div()
                                                .flex_shrink_0()
                                                .cursor(Drag::Move.cursor())
                                                .child(self.assistant_header(chat, cx))
                                                .on_mouse_down(
                                                    MouseButton::Left,
                                                    cx.listener(
                                                        move |this, e: &MouseDownEvent, _, cx| {
                                                            this.assistant_layout.drag = Some((
                                                                Drag::Move,
                                                                e.position,
                                                                bounds,
                                                            ));
                                                            cx.stop_propagation();
                                                        },
                                                    ),
                                                ),
                                        )
                                        .when(self.workspace_assistant_scope(), |element| {
                                            element.children(
                                                self.ai_draft_banner(
                                                    self.data.selected_workspace,
                                                    cx,
                                                ),
                                            )
                                        })
                                        .child(div().flex_1().min_h_0().child(chat.clone())),
                                )
                            })
                            .when(content < 1., |surface| {
                                surface.child(
                                    div()
                                        .absolute()
                                        .inset_0()
                                        .flex()
                                        .items_center()
                                        .justify_center()
                                        .opacity(1. - content)
                                        .child(
                                            crate::assets::icon(IconName::Sparkles)
                                                .size(px(14. + 24. * reveal))
                                                .text_color(p.accent),
                                        ),
                                )
                            })
                            .when(!interactive && content > 0., |surface| {
                                surface.child(div().absolute().inset_0().occlude())
                            }),
                    )
                    .children(Drag::CORNERS.into_iter().filter(move |_| interactive).map(
                        |corner| {
                            div()
                                .absolute()
                                .size(px(20.))
                                .map(|grip| {
                                    if corner.left() {
                                        grip.left(px(-6.))
                                    } else {
                                        grip.right(px(-6.))
                                    }
                                })
                                .map(|grip| {
                                    if corner.top() {
                                        grip.top(px(-6.))
                                    } else {
                                        grip.bottom(px(-6.))
                                    }
                                })
                                .occlude()
                                .cursor(corner.cursor())
                                .on_mouse_down(
                                    MouseButton::Left,
                                    cx.listener(move |this, e: &MouseDownEvent, _, cx| {
                                        this.assistant_layout.drag =
                                            Some((corner, e.position, bounds));
                                        cx.stop_propagation();
                                    }),
                                )
                        },
                    ))
                    // Fly above the editor drawer on the way to the title bar.
                    .map(|panel| {
                        if reveal < 1. {
                            deferred(panel).into_any_element()
                        } else {
                            panel.into_any_element()
                        }
                    }),
            )
            .child(
                canvas(
                    |_, _, _| (),
                    move |_, (), window, _| {
                        let moved = owner.clone();
                        window.on_mouse_event(move |event: &MouseMoveEvent, phase, _, cx| {
                            if phase == DispatchPhase::Capture
                                && let Some(view) = moved.upgrade()
                                && let Some((handle, start, base)) =
                                    view.read(cx).assistant_layout.drag
                            {
                                view.update(cx, |this, cx| {
                                    if event.pressed_button != Some(MouseButton::Left) {
                                        this.assistant_layout.drag = None;
                                        return;
                                    }
                                    this.assistant_layout.placement = base.drag(
                                        handle,
                                        f32::from(event.position.x - start.x),
                                        f32::from(event.position.y - start.y),
                                        w,
                                        h,
                                    );
                                    cx.stop_propagation();
                                    cx.notify();
                                });
                            }
                        });
                        window.on_mouse_event(move |event: &MouseUpEvent, phase, _, cx| {
                            if phase == DispatchPhase::Capture
                                && event.button == MouseButton::Left
                                && let Some(view) = owner.upgrade()
                                && view.read(cx).assistant_layout.drag.is_some()
                            {
                                view.update(cx, |this, cx| {
                                    this.assistant_layout.drag = None;
                                    this.save_placement(cx);
                                    cx.notify();
                                });
                            }
                        });
                    },
                )
                .absolute()
                .inset_0(),
            )
            .into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::{Drag, Duration, Instant, PanelState, Placement, Transition};

    #[test]
    fn flight_reverses_at_the_same_frame_and_targets_the_title_bar() {
        let base = Placement::default()
            .drag(Drag::Move, -240., 36., 1250., 840.)
            .drag(Drag::BottomLeft, -55., 42., 1250., 840.);
        let start = Instant::now();
        let duration = Duration::from_millis(260);
        for icon_right in [50., 92.] {
            let frame = |amount| base.flight(amount, icon_right, -22.);
            let mut motion = Transition::ease_in_out(1.);
            motion.set(0., start, duration, false);
            let (half, active) = motion.set(0., start + duration / 2, duration, false);
            assert!(active);
            let middle = frame(half);
            assert!(middle.width < base.width && middle.height < base.height);
            assert!(middle.right > icon_right && middle.right < base.right);
            let (reversed, _) = motion.set(1., start + duration / 2, duration, false);
            assert_eq!(frame(reversed), middle);
            assert_eq!(frame(motion.value(start + duration * 2)), base);
            let end = frame(0.);
            assert!((end.right + end.width * 0.5 - icon_right).abs() < 0.001);
            assert!((end.top + end.height * 0.5 + 22.).abs() < 0.001);
        }
    }

    #[test]
    fn dock_handoff_interpolates_both_layouts_and_preserves_floating_bounds() {
        let start = Instant::now();
        let mut state = PanelState::default();
        state.placement.right = 182.;
        state.placement.top = 90.;
        let saved = state.placement;
        state.toggle(start, false);
        assert!(state.floating() && state.switching());
        let floating = state.placement;
        state.advance(start + Duration::from_millis(90), false);
        for (workspace, right, height, width) in [(true, 0., 800., 360.), (false, 8., 784., 352.)] {
            let dock = Placement::dock(workspace, 1280., 800., 360.);
            assert_eq!(
                (dock.right, dock.height, dock.width),
                (right, height, width)
            );
            let middle = floating.interpolate_dock(dock, state.fraction());
            assert_eq!(middle.height, (floating.height + height) * 0.5);
            assert_eq!(middle.right, (floating.right + right) * 0.5);
        }
        state.toggle(start + Duration::from_millis(90), false);
        assert_eq!(state.fraction(), 0.5);
        state.advance(start + Duration::from_millis(300), false);
        assert!(!state.switching());
        assert_eq!(state.placement, saved);
        state.toggle(start + Duration::from_millis(310), true);
        assert!(!state.switching());
        assert_eq!(state.fraction(), 1.);
        assert_eq!(state.placement, floating);
    }

    #[test]
    fn floating_panel_stays_reachable_and_resizes_from_its_corner() {
        let initial = Placement::default().fit(1200., 800.);
        let moved = initial.drag(Drag::Move, -100., 30., 1200., 800.);
        assert_eq!((moved.top, moved.right), (46., 116.));
        let larger = moved.drag(Drag::BottomRight, 90., 60., 1200., 800.);
        assert_eq!(larger.width + larger.right, moved.width + moved.right);
        let small = larger.fit(305., 325.);
        assert_eq!(
            (small.width, small.height, small.top, small.right),
            (289., 309., 8., 8.)
        );
    }

    #[test]
    fn each_corner_keeps_its_opposite_fixed_and_respects_the_edges() {
        let base = Placement {
            top: 100.,
            right: 160.,
            ..Default::default()
        };
        for handle in Drag::CORNERS {
            let x: f32 = if handle.left() { -1. } else { 1. };
            let y: f32 = if handle.top() { -1. } else { 1. };
            let resize = |delta: f32| base.drag(handle, x * delta, y * delta, 1200., 800.);
            let bigger = resize(40.);
            assert_eq!((bigger.width, bigger.height), (420., 580.));
            let smallest = resize(-2000.);
            assert_eq!((smallest.width, smallest.height), (320., 350.));
            let largest = resize(2000.);
            let edges = |p: Placement| (1200. - p.right - p.width, 800. - p.top - p.height);
            assert_eq!(
                if handle.left() {
                    edges(largest).0
                } else {
                    largest.right
                },
                8.
            );
            assert_eq!(
                if handle.top() {
                    largest.top
                } else {
                    edges(largest).1
                },
                8.
            );
            for p in [bigger, smallest, largest] {
                if handle.left() {
                    assert_eq!(p.right, base.right);
                } else {
                    assert_eq!(edges(p).0, edges(base).0);
                }
                if handle.top() {
                    assert_eq!(edges(p).1, edges(base).1);
                } else {
                    assert_eq!(p.top, base.top);
                }
            }
        }
    }
}
