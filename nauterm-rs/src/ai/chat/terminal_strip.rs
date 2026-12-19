use super::*;
use crate::components::menu::ContextMenuExt;
use crate::components::motion::{SELECTION, Transition, mix};
use gpui_kit::base::ElementExt;
use std::time::Instant;

// Match the Flutter strip. Colors belong to terminal instances, not host names.
const COLORS: [u32; 12] = [
    0x639ad6, 0xe39960, 0x5db58c, 0xa885d3, 0xdc7886, 0x58b3c9, 0xd3ae59, 0xd581b0, 0x9bb965,
    0x7e89cf, 0xc58c71, 0x56b3aa,
];

fn terminal_color(number: usize) -> Rgba {
    let index = number.saturating_sub(1);
    if let Some(&color) = COLORS.get(index) {
        return rgb(color);
    }
    // Continue around the hue wheel at the golden angle, matching Flutter.
    let i = index - COLORS.len();
    let hue = (196. + i as f64 * 137.507764) % 360.;
    hsla(
        (hue / 360.) as f32,
        0.42 + 0.04 * (i % 3) as f32,
        0.56 + 0.02 * (i % 5) as f32,
        1.,
    )
    .into()
}

pub fn terminal_orb(id: u64) -> Div {
    orb(terminal_color(id as usize), 10.)
}

fn soft_shadow(color: Rgba, amount: f32) -> BoxShadow {
    BoxShadow {
        color: mix(color, rgb(0), 0.5).alpha(0.18 * amount).into(),
        inset: false,
        offset: point(px(0.), px(1.)),
        blur_radius: px(2.),
        spread_radius: px(0.),
    }
}

fn orb(color: Rgba, size: f32) -> Div {
    div()
        .size(px(size))
        .flex_shrink_0()
        .rounded_full()
        .bg(color)
        .border_1()
        .border_color(mix(color, rgb(0), 0.08))
        .shadow(vec![soft_shadow(color, 1.)])
}

pub(super) const SLOT: f32 = 26.;
const DIVIDER_GAP: f32 = 6.;
const DIVIDER: f32 = 2. * DIVIDER_GAP + 1.;
const ROW: f32 = 30.;

pub(super) fn bar_button(id: &'static str, width: f32, p: Palette) -> Button {
    Button::new(id)
        .ghost()
        .custom(ButtonCustomVariant::for_surface(p))
        .w(px(width))
        .h(px(SLOT))
        .p_0()
        .rounded(px(6.))
        .flex_shrink_0()
}

pub(super) fn terminal_number(id: &str) -> Option<u64> {
    id.strip_prefix('t')?.parse().ok()
}

// Only the first row shares space with the picker and the overflow control.
#[derive(Clone, Copy, PartialEq)]
struct Capacity {
    single: usize,
    overflow: usize,
    rest: usize,
}

impl Capacity {
    fn for_width(width: f32) -> Self {
        let slots = |available: f32| ((available / SLOT) as usize).max(1);
        Self {
            single: slots(width - SLOT - 4.),
            overflow: slots(width - 3. * SLOT - DIVIDER),
            rest: slots(width),
        }
    }
}

#[derive(Default)]
pub(super) struct Strip {
    capacity: Option<Capacity>,
    open: Option<String>,
    anchor: Option<usize>,
    hovered: Option<String>,
    expanded: bool,
}

struct Layout {
    visible: std::ops::Range<usize>,
    first_row: usize,
    rest: usize,
    active: Option<usize>,
    extra: usize,
    pill: usize,
    expanded: bool,
    overflow: bool,
}

impl Layout {
    fn new(
        count: usize,
        capacity: Capacity,
        active: Option<usize>,
        expanded: bool,
        anchor: Option<usize>,
    ) -> Self {
        let span = if active.is_some() {
            capacity.single.min(6)
        } else {
            1
        };
        let overflow = count + span - 1 > capacity.single;
        let columns = if overflow {
            capacity.overflow
        } else {
            capacity.single
        };
        let expanded = overflow && expanded;
        // A previous pill may have moved the clicked dot to a later row.
        let clicked = if expanded {
            anchor.or(active).unwrap_or(0)
        } else {
            0
        };
        let (row_end, row_width) = if clicked < columns {
            (columns, columns)
        } else {
            (
                columns + ((clicked - columns) / capacity.rest + 1) * capacity.rest,
                capacity.rest,
            )
        };
        let extra = span.min(row_width) - 1;
        // Shift the collapsed window just enough to fit the selected pill.
        let first = active
            .filter(|_| !expanded)
            .map_or(0, |i| (i + extra + 1).saturating_sub(columns));
        let pill = if expanded {
            clicked.min(row_end - extra - 1)
        } else {
            active.unwrap_or(first) - first
        };
        let end = if expanded {
            count
        } else {
            count.min(first + columns - extra)
        };
        Self {
            visible: first..end,
            first_row: columns,
            rest: capacity.rest,
            active,
            extra,
            pill,
            expanded,
            overflow,
        }
    }

    fn position(&self, slot: usize) -> (usize, usize) {
        if slot < self.first_row {
            (0, slot)
        } else {
            let slot = slot - self.first_row;
            (1 + slot / self.rest, slot % self.rest)
        }
    }

    fn rows(&self) -> usize {
        let slots = self.visible.len().max(self.pill + 1) + self.extra;
        1 + slots.saturating_sub(self.first_row).div_ceil(self.rest)
    }

    fn slot(&self, i: usize) -> usize {
        let Some(active) = self.active else {
            return i - self.visible.start;
        };
        if i == active {
            return self.pill;
        }
        let dot = i - self.visible.start - usize::from(i > active);
        if dot < self.pill {
            dot
        } else {
            dot + 1 + self.extra
        }
    }

    fn geometry(&self, i: usize, hovered: Option<usize>) -> [f32; 4] {
        let slot = self.slot(i);
        let (row, column) = self.position(slot);
        let active = self.active == Some(i);
        let neighbor = hovered
            .filter(|h| self.visible.contains(h))
            .is_some_and(|h| {
                let start = self.slot(h);
                let end = start
                    + if self.active == Some(h) {
                        self.extra
                    } else {
                        0
                    };
                self.position(start).0 == row && (slot + 1 == start || slot == end + 1)
            });
        let diameter = if active {
            14.
        } else if hovered == Some(i) {
            20.
        } else if neighbor {
            17.
        } else {
            14.
        };
        [
            column as f32 * SLOT,
            row as f32 * ROW,
            if active {
                (self.extra + 1) as f32 * SLOT
            } else {
                SLOT
            },
            diameter,
        ]
    }
}

// Keep the hover hit boxes fixed. Only the dot diameter changes on hover.
fn animate<const N: usize>(
    key: impl Into<ElementId>,
    target: [f32; N],
    window: &mut Window,
    cx: &mut App,
) -> ([f32; N], bool) {
    let state = window.use_keyed_state(key, cx, |_, _| target.map(Transition::new));
    let reduced = cx.reduce_motion();
    let now = Instant::now();
    let mut values = target;
    let mut moving = false;
    let mut changed = false;
    state.update(cx, |transitions, _| {
        for (transition, value) in transitions.iter_mut().zip(&mut values) {
            changed |= transition.value(now) != *value;
            let (next, active) = transition.set(*value, now, SELECTION, reduced);
            *value = next;
            moving |= active;
        }
    });
    if moving {
        window.request_animation_frame();
    }
    (values, moving || changed)
}

impl Chat {
    pub(super) fn targets_locked(&self) -> bool {
        self.busy() || self.session.as_ref().is_some_and(|s| s.has_unresolved())
    }

    pub(super) fn detach_terminal(&mut self, id: &str, cx: &mut Context<Self>) {
        if self.targets_locked() {
            return;
        }
        self.remove_terminal(id, cx);
    }

    pub fn terminal_closed(&mut self, id: &str, cx: &mut Context<Self>) {
        if let Some(index) = self.terminals.iter().position(|choice| choice.id == id) {
            self.terminals.remove(index);
            cx.notify();
        }
        self.remove_terminal(id, cx);
    }

    fn remove_terminal(&mut self, id: &str, cx: &mut Context<Self>) {
        if !self.attached.remove(id) {
            return;
        }
        self.observe_attached(cx);
        self.strip.anchor = None;
        if self.strip.open.as_deref() == Some(id) {
            self.strip.open = None;
        }
        self.strip.hovered = None;
        if self.attached.links.is_empty() {
            self.strip.expanded = false;
        }
        cx.notify();
    }

    pub(super) fn terminal_bar(&self, window: &mut Window, cx: &mut Context<Self>) -> Div {
        let p = self.palette();
        let mut ids: Vec<_> = self.attached.links.keys().collect();
        ids.sort_by_key(|id| terminal_number(id));
        let index = |key: &Option<String>| ids.iter().position(|id| Some(*id) == key.as_ref());
        let capacity = self
            .strip
            .capacity
            .unwrap_or_else(|| Capacity::for_width(334.));
        let layout = Layout::new(
            ids.len(),
            capacity,
            index(&self.strip.open),
            self.strip.expanded,
            self.strip.anchor,
        );
        let hovered = index(&self.strip.hovered);
        let height = (layout.rows() - 1) as f32 * ROW;
        let ([viewport], _) = animate("ai-dot-height", [height.min(2. * ROW)], window, cx);
        let mut first = div()
            .relative()
            .h(px(ROW))
            .flex_1()
            .min_w_0()
            .overflow_hidden();
        if ids.is_empty() {
            first = first
                .flex()
                .items_center()
                .pl(px(6.))
                .text_size(px(12.))
                .text_color(p.muted)
                .child(crate::localization::text(cx, "ai.action.selectTerminals"));
        }
        let mut rest = div().relative().w_full().h(px(height));
        for i in layout
            .visible
            .clone()
            .filter(|&i| Some(i) != layout.active)
            .chain(layout.active)
        {
            let mut target = layout.geometry(i, hovered);
            let first_row = target[1] == 0.;
            if !first_row {
                target[1] -= ROW;
            }
            let dot = self.terminal_dot(
                ids[i],
                target,
                layout.expanded.then(|| layout.slot(i)),
                window,
                cx,
            );
            if first_row {
                first = first.child(dot);
            } else {
                rest = rest.child(dot);
            }
        }
        let view = cx.weak_entity();
        let header = div()
            .w_full()
            .flex_shrink_0()
            .flex()
            .items_center()
            .on_prepaint(move |bounds, _, cx| {
                let capacity = Capacity::for_width(bounds.size.width.into());
                let _ = view.update(cx, |this, cx| {
                    if this.strip.capacity != Some(capacity) {
                        this.strip.capacity = Some(capacity);
                        this.strip.anchor = None;
                        cx.notify();
                    }
                });
            })
            .child(first)
            .when(layout.overflow, |bar| {
                let expanded = layout.expanded;
                let arrow = crate::components::affix::rotating_arrow(
                    cx.entity_id(),
                    expanded,
                    p.muted,
                    14.,
                    window,
                    cx,
                );
                // Keep the chevron in the last slot in both states. The count
                // takes the preceding slot only while collapsed.
                let width = if expanded { SLOT } else { 2. * SLOT };
                bar.child(
                    bar_button("ai-attached-toggle", width, p)
                        .custom(ButtonCustomVariant::new(cx).highlight(rgba(0).into()))
                        .ink_ripple(false)
                        .text_size(px(12.))
                        .text_color(p.muted)
                        .content_gap(px(0.))
                        .when(!expanded, |b| {
                            b.child(
                                div()
                                    .w(px(SLOT))
                                    .text_right()
                                    .whitespace_nowrap()
                                    .child(format!("+{}", ids.len() - layout.visible.len())),
                            )
                        })
                        .child(
                            div()
                                .size(px(SLOT))
                                .flex_shrink_0()
                                .flex()
                                .items_center()
                                .justify_center()
                                .child(arrow),
                        )
                        .tooltip(if expanded {
                            "common.action.collapse"
                        } else {
                            "common.action.expand"
                        })
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.strip.expanded = !expanded;
                            this.strip.anchor = None;
                            this.strip.hovered = None;
                            cx.notify();
                        })),
                )
                .child(
                    div()
                        .flex_shrink_0()
                        .mx(px(DIVIDER_GAP))
                        .w(px(1.))
                        .h(px(14.))
                        .bg(p.border),
                )
            })
            .child(self.terminal_picker(self.targets_locked() || self.terminals.is_empty(), cx));
        div()
            .w_full()
            .flex_shrink_0()
            .flex()
            .flex_col()
            .pl(px(6.))
            .pr(px(8.))
            .py(px(4.))
            .child(header)
            .when(viewport > 0., |bar| {
                bar.child(
                    div()
                        .id("ai-attached-terminals")
                        .w_full()
                        .h(px(viewport))
                        .overflow_y_scroll()
                        .scrollbars()
                        .hover_only()
                        .child(rest),
                )
            })
    }

    fn terminal_dot(
        &self,
        id: &str,
        target: [f32; 4],
        anchor: Option<usize>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let p = self.palette();
        let open = self.strip.open.as_deref() == Some(id);
        let choice = self.choice(id).filter(|c| c.owner(cx).is_some());
        let color = if choice.is_some() {
            terminal_color(terminal_number(id).unwrap_or_default() as usize)
        } else {
            p.muted
        };
        let name = choice.map_or(&self.attached.links[id].label, |c| &c.label);
        let mut hint = vec![format!("{name} · {id}")];
        if let Some(endpoint) = choice.and_then(|c| c.endpoint.as_ref()) {
            hint.push(endpoint.clone());
        }
        hint.push(
            crate::localization::text(
                cx,
                if choice.is_some() {
                    "common.label.connected"
                } else {
                    "ai.label.requestUnavailable"
                },
            )
            .to_string(),
        );

        let (geometry, repositioning) = animate(
            SharedString::from(format!("ai-dot-motion-{id}")),
            target,
            window,
            cx,
        );
        let [x, y, width, diameter] = geometry;
        let expansion = ((width - SLOT) / (SLOT * 2.)).clamp(0., 1.);
        let dot = if choice.is_some() {
            orb(color, diameter)
        } else {
            div()
                .rounded_full()
                .size(px(diameter))
                .border_1()
                .border_color(color)
                .bg(mix(p.background, color, 0.18))
        };
        let menu_owner = cx.weak_entity();
        let menu_id = id.to_owned();
        let hover_id = id.to_owned();
        let click_id = id.to_owned();
        let label = Button::new(SharedString::from(format!("ai-dot-{id}")))
            .ghost()
            .custom(ButtonCustomVariant::for_surface(p).hover(rgba(0).into()))
            .flex_1()
            .min_w_0()
            .h(px(SLOT))
            .p_0()
            .rounded_full()
            .content_start()
            .content_gap(px(0.))
            .ink_ripple(false)
            .reveal_on_layout(open && repositioning)
            .raw_tooltip(hint.join("\n"))
            .child(
                div()
                    .size(px(SLOT))
                    .flex_shrink_0()
                    .flex()
                    .items_center()
                    .justify_center()
                    .child(dot),
            )
            .when(open, |b| {
                b.child(
                    div()
                        .min_w_0()
                        .flex_1()
                        .text_size(px(12.))
                        .whitespace_nowrap()
                        .text_ellipsis()
                        .child(name.clone()),
                )
            })
            .on_hover(cx.listener(move |this, over, _, cx| {
                if *over {
                    this.strip.hovered = Some(hover_id.clone());
                } else if this.strip.hovered.as_ref() == Some(&hover_id) {
                    this.strip.hovered = None;
                }
                cx.notify();
            }))
            .on_click(cx.listener(move |this, _, _, cx| {
                this.strip.open = (!open).then(|| click_id.clone());
                this.strip.anchor = anchor.filter(|_| !open);
                cx.notify();
            }));
        div()
            .id(SharedString::from(format!("ai-orb-{id}")))
            .absolute()
            .left(px(x))
            .top(px(y + (ROW - SLOT) / 2.))
            .w(px(width))
            .h(px(SLOT))
            .flex()
            .items_center()
            .rounded_full()
            .overflow_hidden()
            .when(expansion > 0., |pill| {
                pill.bg(mix(p.background, color, 0.12 * expansion))
                    .shadow(vec![soft_shadow(color, 0.65 * expansion)])
                    .child(
                        div()
                            .absolute()
                            .inset_0()
                            .rounded_full()
                            .border_1()
                            .border_color(color.alpha(0.26 * expansion)),
                    )
            })
            .child(label)
            .when(open && width >= 2. * SLOT, |pill| {
                let key = id.to_owned();
                pill.child(
                    Button::new(SharedString::from(format!("ai-detach-{id}")))
                        .ghost()
                        .custom(ButtonCustomVariant::for_surface(p))
                        .size(px(SLOT))
                        .flex_shrink_0()
                        .p_0()
                        .rounded_full()
                        .icon(IconName::X)
                        .icon_size(px(13.))
                        .tooltip("ai.action.removeTerminal")
                        .disabled(self.targets_locked())
                        .on_click(
                            cx.listener(move |this, _, _, cx| this.detach_terminal(&key, cx)),
                        ),
                )
            })
            .context_menu(move |menu, _, cx| {
                let Some(chat) = menu_owner.upgrade() else {
                    return menu;
                };
                let chat = chat.read(cx);
                let available = chat.choice(&menu_id).and_then(|c| c.owner(cx)).is_some();
                let owner = menu_owner.clone();
                let id = menu_id.clone();
                terminal_menu(Some(chat), &menu_id, available, move |action, _, cx| {
                    let _ = owner.update(cx, |chat, cx| chat.terminal_action(&id, action, cx));
                })
                .palette(chat.palette())
            })
            .capture_right_click()
            .into_any_element()
    }
}

#[cfg(test)]
mod tests {
    use super::{Capacity, Layout, SLOT, terminal_color, terminal_number};

    #[test]
    fn command_target_colors_use_terminal_ids_only() {
        assert_eq!(terminal_number("t13"), Some(13));
        assert_eq!(terminal_number(""), None);
        assert_eq!(terminal_number("13"), None);
        assert_eq!(terminal_number("terminal"), None);
    }

    #[test]
    fn colors_do_not_restart_after_the_curated_palette() {
        let colors: Vec<_> = (1..=48).map(terminal_color).collect();
        for (i, color) in colors.iter().enumerate() {
            assert!(!colors[..i].contains(color));
        }
    }

    #[test]
    fn open_pill_stays_inside_the_strip() {
        for slots in 5..24 {
            let capacity = Capacity::for_width(slots as f32 * SLOT);
            for count in 1..40 {
                for index in 0..count {
                    for expanded in [false, true] {
                        let l = Layout::new(count, capacity, Some(index), expanded, None);
                        assert!(l.visible.contains(&index));
                        assert_eq!(l.rows() == 1, !l.expanded);
                        let [x, _, width, _] = l.geometry(index, None);
                        let row = l.position(l.slot(index)).0;
                        let limit = if row == 0 { l.first_row } else { l.rest };
                        assert!(x + width <= limit as f32 * SLOT);
                        if l.expanded {
                            assert_eq!(row, l.position(index).0);
                        }
                        let mut used = vec![false; l.visible.len() + l.extra];
                        for i in l.visible.clone() {
                            let start = l.slot(i);
                            let end = start + if i == index { l.extra } else { 0 };
                            for cell in &mut used[start..=end] {
                                assert!(!*cell);
                                *cell = true;
                            }
                        }
                        assert!(used.iter().all(|cell| *cell));
                    }
                }
            }
        }
    }

    #[test]
    fn switching_pills_keeps_the_clicked_row_even_for_displaced_dots() {
        let capacity = Capacity::for_width(300.);
        let mut layout = Layout::new(40, capacity, None, true, None);
        for i in [7, 13, 24, 35] {
            let clicked = layout.slot(i);
            let row = layout.position(clicked).0;
            layout = Layout::new(40, capacity, Some(i), true, Some(clicked));
            assert_eq!(layout.position(layout.slot(i)).0, row);
            assert_eq!(layout.slot(i) + layout.extra, clicked);
            assert_eq!(layout.rows(), 5);
        }
    }

    #[test]
    fn magnification_does_not_cross_rows_or_move_targets() {
        let l = Layout::new(30, Capacity::for_width(300.), None, true, None);
        assert_eq!(l.rows(), 3);
        assert_eq!(l.geometry(18, None), [10. * SLOT, 30., SLOT, 14.]);
        assert_eq!(l.geometry(7, Some(7)), [7. * SLOT, 0., SLOT, 20.]);
        assert_eq!(l.geometry(6, Some(7))[3], 17.);
        assert_eq!(l.geometry(8, Some(7)), [0., 30., SLOT, 14.]);
    }
}
