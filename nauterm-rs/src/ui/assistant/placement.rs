use super::*;
use serde::{Deserialize, Serialize};

#[derive(Default)]
pub(in crate::ui) struct PanelState {
    placement: Placement,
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

#[derive(Clone, Copy, Serialize, Deserialize, Debug)]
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
    pub(in crate::ui) fn floating(&self) -> bool {
        self.placement.floating
    }
}

impl Placement {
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
    pub(in crate::ui) fn placement_button(&self, p: Palette, cx: &Context<Self>) -> AnyElement {
        let floating = self.assistant_layout.floating();
        Button::new("ai-toggle-floating")
            .xsmall()
            .ghost()
            .custom(ButtonCustomVariant::for_surface(p))
            .text_color(p.muted)
            .size(px(25.))
            .p_0()
            .icon_size(px(15.))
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
                this.assistant_layout.placement.floating = !floating;
                this.refresh_terminal_files(window, cx);
                this.assistant_layout.drag = None;
                this.workspace_assistant_drag = None;
                this.save_placement(cx);
                cx.notify();
            }))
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
            .child(self.placement_button(p, cx))
            .child(
                Button::new("ai-minimize")
                    .xsmall()
                    .ghost()
                    .custom(ButtonCustomVariant::for_surface(p))
                    .text_color(p.muted)
                    .size(px(25.))
                    .p_0()
                    .icon_size(px(15.))
                    .icon(IconName::Minus)
                    .tooltip("ai.action.minimizePanel")
                    .on_click(cx.listener(|this, _, window, cx| this.toggle_assistant(window, cx))),
            )
            .into_any_element()
    }
    pub(super) fn floating_assistant(
        &self,
        body: AnyElement,
        w: f32,
        window: &Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let Some(chat) = self.visible_chat().filter(|_| self.assistant_open()) else {
            return body;
        };
        let p = chat.read(cx).palette();
        let dark =
            p.background.r * 0.2126 + p.background.g * 0.7152 + p.background.b * 0.0722 < 0.5;
        let h = f32::from(window.viewport_size().height) - 44.;
        let bounds = self.assistant_layout.placement.fit(w, h);
        let owner = cx.weak_entity();
        div()
            .relative()
            .flex()
            .flex_1()
            .h_full()
            .min_w_0()
            .min_h_0()
            .overflow_hidden()
            .child(body)
            .child(
                div()
                    .id("floating-assistant")
                    .absolute()
                    .right(px(bounds.right))
                    .top(px(bounds.top))
                    .w(px(bounds.width))
                    .h(px(bounds.height))
                    .flex()
                    .flex_col()
                    .min_h_0()
                    .occlude()
                    .rounded(px(12.))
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
                            .flex_1()
                            .min_h_0()
                            .flex()
                            .flex_col()
                            .overflow_hidden()
                            .child(
                                div()
                                    .flex_shrink_0()
                                    .cursor(Drag::Move.cursor())
                                    .child(self.assistant_header(chat, cx))
                                    .on_mouse_down(
                                        MouseButton::Left,
                                        cx.listener(move |this, e: &MouseDownEvent, _, cx| {
                                            this.assistant_layout.drag =
                                                Some((Drag::Move, e.position, bounds));
                                            cx.stop_propagation();
                                        }),
                                    ),
                            )
                            .when(self.workspace_assistant_scope(), |element| {
                                element.children(
                                    self.ai_draft_banner(self.data.selected_workspace, cx),
                                )
                            })
                            .child(div().flex_1().min_h_0().child(chat.clone())),
                    )
                    .children(Drag::CORNERS.map(|corner| {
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
                                    this.assistant_layout.drag = Some((corner, e.position, bounds));
                                    cx.stop_propagation();
                                }),
                            )
                    })),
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
    use super::{Drag, Placement};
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
