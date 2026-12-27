use super::{
    Button, ButtonCustomVariant, ControlMetrics, Input,
    motion::{self, Transition},
};
use crate::typography::FontWeights;
use gpui_kit::base::input::{InputState, TextareaState};
use gpui_kit::{
    component::{ActiveTheme, Disableable, Sizable, Size},
    prelude::*,
    *,
};
use std::{cell::Cell, rc::Rc, time::Instant};

/// Cross-field validation stays with the form; operation failures use Message.
pub fn validation_message(error: Option<&str>, cx: &App) -> Option<AnyElement> {
    error.map(|error| {
        div()
            .w_full()
            .min_w_0()
            .flex_shrink_0()
            .text_size(px(12.))
            .line_height(px(18.))
            .text_color(rgb(0xe5453d))
            .child(crate::localization::message(cx, error))
            .into_any_element()
    })
}

/// External label shared by terminal appearance controls and inline tool forms.
pub fn terminal_field(
    label: &'static str,
    control: impl IntoElement,
    palette: crate::palette::Palette,
) -> AnyElement {
    div()
        .w_full()
        .min_w_0()
        .flex_shrink_0()
        .flex()
        .flex_col()
        .gap(px(5.))
        .child(
            div()
                .text_size(px(11.5))
                .line_height(px(18.))
                .text_color(palette.muted)
                .child(crate::localization::view(label)),
        )
        .child(control)
        .into_any_element()
}

enum Content {
    Input(Entity<InputState>),
    Multiline(Entity<TextareaState>, Option<f32>),
    Trigger(Box<Button>, bool),
    Control(AnyElement, FocusHandle, bool, LabelNotch),
}

/// The field and its frame share the label bounds from this frame's layout.
#[derive(Clone, Default)]
pub(crate) struct LabelNotch(Rc<Cell<Option<Bounds<Pixels>>>>);

impl LabelNotch {
    pub(super) fn paint_outline(
        &self,
        bounds: Bounds<Pixels>,
        corners: Corners<Pixels>,
        width: Pixels,
        color: Rgba,
        window: &mut Window,
    ) {
        let corners = corners.clamp_radii_for_quad_size(bounds.size);
        let mut stroke = outline(bounds, color, BorderStyle::Solid);
        stroke.background = color.opacity(0.).into();
        stroke.corner_radii = corners;
        stroke.border_widths = width.into();

        if let Some(label) = self
            .0
            .get()
            .filter(|label| label.top() <= bounds.top() && label.bottom() > bounds.top())
        {
            let start = label.left().max(bounds.left() + corners.top_left);
            let end = label.right().min(bounds.right() - corners.top_right);
            if start < end {
                let bottom = label.bottom().min(bounds.bottom());
                // Clip only the stroke. Each region paints the same rounded
                // outline, so the notch cannot change its corner geometry.
                for (left, top, right) in [
                    (bounds.left(), bounds.top(), start),
                    (end, bounds.top(), bounds.right()),
                    (start, bottom, end),
                ] {
                    if left < right && top < bounds.bottom() {
                        let clip =
                            Bounds::from_corners(point(left, top), point(right, bounds.bottom()));
                        window.with_content_mask(Some(ContentMask { bounds: clip }), |window| {
                            window.paint_quad(stroke.clone());
                        });
                    }
                }
                return;
            }
        }
        window.paint_quad(stroke);
    }
}
/// Workspace floating-label/error presentation, not the settings label layout.
/// Never clones the input text to decide label position, including passwords.
#[derive(gpui_kit::IntoElement)]
pub struct Field {
    content: Content,
    label: SharedString,
    localize_label: bool,
    secret: bool,
    digits_only: bool,
    disabled: bool,
    error: Option<SharedString>,
    palette: Option<crate::palette::Palette>,
    size: Size,
}
impl Field {
    pub(crate) fn control(
        control: impl IntoElement,
        label: impl Into<SharedString>,
        focus: FocusHandle,
        nonempty: bool,
        notch: LabelNotch,
    ) -> Self {
        Self {
            content: Content::Control(control.into_any_element(), focus, nonempty, notch),
            label: label.into(),
            localize_label: true,
            secret: false,
            digits_only: false,
            disabled: false,
            error: None,
            palette: None,
            size: Size::Large,
        }
    }
    /// An input-shaped selector using the same label/error frame. The supplied
    /// Button retains keyboard, focus, disabled and accessibility semantics.
    pub fn trigger(button: Button, label: impl Into<SharedString>, has_content: bool) -> Self {
        Self {
            content: Content::Trigger(Box::new(button), has_content),
            label: label.into(),
            localize_label: true,
            secret: false,
            digits_only: false,
            disabled: false,
            error: None,
            palette: None,
            size: Size::Large,
        }
    }
    pub fn input(state: &Entity<InputState>, label: impl Into<SharedString>) -> Self {
        Self {
            content: Content::Input(state.clone()),
            label: label.into(),
            localize_label: true,
            secret: false,
            digits_only: false,
            disabled: false,
            error: None,
            palette: None,
            size: Size::Large,
        }
    }
    pub fn multiline(
        state: &Entity<TextareaState>,
        label: impl Into<SharedString>,
        height: f32,
    ) -> Self {
        Self {
            content: Content::Multiline(state.clone(), Some(height)),
            label: label.into(),
            localize_label: true,
            secret: false,
            digits_only: false,
            disabled: false,
            error: None,
            palette: None,
            size: Size::Large,
        }
    }
    /// Intrinsic multiline height, using the editor state's row/auto-grow policy.
    /// Wrapping, selection, scrolling and IME still belong to the base editor.
    pub fn multiline_auto(state: &Entity<TextareaState>, label: impl Into<SharedString>) -> Self {
        Self {
            content: Content::Multiline(state.clone(), None),
            label: label.into(),
            localize_label: true,
            secret: false,
            digits_only: false,
            disabled: false,
            error: None,
            palette: None,
            size: Size::Large,
        }
    }
    pub(crate) fn with_palette(mut self, palette: Option<crate::palette::Palette>) -> Self {
        self.palette = palette;
        self
    }
    pub fn secret(mut self, secret: bool) -> Self {
        self.secret = secret;
        self
    }
    pub(crate) fn verbatim_label(mut self) -> Self {
        self.localize_label = false;
        self
    }
    pub fn digits_only(mut self) -> Self {
        self.digits_only = true;
        self
    }
    pub fn disabled(mut self, disabled: bool) -> Self {
        self.disabled = disabled;
        self
    }
    pub fn error(mut self, error: Option<SharedString>) -> Self {
        self.error = error;
        self
    }
}
impl Sizable for Field {
    fn with_size(mut self, size: impl Into<Size>) -> Self {
        self.size = size.into();
        self
    }
}
impl RenderOnce for Field {
    fn render(mut self, window: &mut Window, cx: &mut App) -> impl IntoElement {
        // Only the field's UI caption is localized; the editor state is data.
        if self.localize_label {
            self.label = crate::localization::label(cx, &self.label);
        }
        let (focus, nonempty, multiline) = match &self.content {
            Content::Input(state) => (
                Some(state.read(cx).focus_handle(cx)),
                state.read(cx).text().len() > 0,
                false,
            ),
            Content::Multiline(state, _) => (
                Some(state.read(cx).focus_handle(cx)),
                state.read(cx).text().len() > 0,
                true,
            ),
            Content::Trigger(_, nonempty) => (None, *nonempty, false),
            Content::Control(_, focus, nonempty, _) => (Some(focus.clone()), *nonempty, false),
        };
        let focused = !self.disabled
            && match &self.content {
                Content::Input(state) => state.read(cx).has_selection_focus(window, cx),
                Content::Multiline(state, _) => state.read(cx).has_selection_focus(window, cx),
                _ => focus.as_ref().is_some_and(|focus| focus.is_focused(window)),
            };
        let floating = !self.label.is_empty() && (nonempty || focused);
        let key: ElementId = match &self.content {
            Content::Input(state) => ("field-label", state.entity_id()).into(),
            Content::Multiline(state, _) => ("field-label", state.entity_id()).into(),
            Content::Trigger(button, _) => (button.element_id(), "field-label").into(),
            Content::Control(_, focus, ..) => (ElementId::from(focus), "field-label").into(),
        };
        let motion = window.use_keyed_state((key.clone(), "motion"), cx, |_, _| {
            Transition::new(f32::from(floating))
        });
        let reduced = cx.reduce_motion();
        let (amount, moving) = motion.update(cx, |state, _| {
            state.set(
                f32::from(floating),
                Instant::now(),
                motion::OVERLAY,
                reduced,
            )
        });
        if moving {
            window.request_animation_frame();
        }
        let palette = self
            .palette
            .unwrap_or_else(|| crate::palette::Palette::new(cx.theme().is_dark()));
        let fill = if self.palette.is_some() {
            palette.control
        } else {
            palette.surface
        };
        let invalid = self.error.is_some();
        let label_color = if invalid {
            rgb(0xe5453d)
        } else {
            palette.muted
        };
        let layout = LabelLayout::at(multiline, amount, self.size);
        let notch = match &self.content {
            Content::Control(_, _, _, notch) => notch.clone(),
            _ => LabelNotch::default(),
        };
        let measure = notch.clone();
        let label = div()
            .id(key)
            .relative()
            .min_w_0()
            .px(px(3. * amount))
            .h(px(layout.line_height))
            .line_height(px(layout.line_height))
            .truncate()
            .text_color(label_color)
            .text_size(px(layout.font))
            .font_weight(FontWeights::REGULAR)
            .child(self.label.clone())
            .child(
                canvas(
                    move |bounds, _, _| measure.0.set(Some(bounds)),
                    |_, _, _, _| {},
                )
                .absolute()
                .inset_0(),
            )
            .when_some(
                focus.filter(|_| !self.disabled && !matches!(self.content, Content::Control(..))),
                |label, focus| {
                    label.on_mouse_down(MouseButton::Left, move |_, window, cx| {
                        focus.focus(window, cx)
                    })
                },
            );
        let control = match self.content {
            Content::Input(state) => Input::new(&state)
                .when(self.digits_only, |input| input.digits_only())
                .with_size(self.size)
                .label_notch(notch)
                .when_some(self.palette, |input, p| input.palette(p).bg(p.control))
                .aria_label(self.label.clone())
                .cleanable(!self.secret)
                .disabled(self.disabled)
                .invalid(invalid)
                .when(self.secret, |field| field.mask_toggle())
                .into_any_element(),
            Content::Multiline(state, height) => Input::multiline(&state)
                .with_size(self.size)
                .label_notch(notch)
                .when_some(self.palette, |input, p| input.palette(p).bg(p.control))
                .when_some(height, |field, height| field.h(px(height)))
                .aria_label(self.label.clone())
                .cleanable(!self.secret)
                .disabled(self.disabled)
                .invalid(invalid)
                .into_any_element(),
            Content::Trigger(button, _) => (*button)
                .with_size(self.size)
                .custom(
                    ButtonCustomVariant::new(cx)
                        .color(fill.into())
                        .foreground(palette.text.into())
                        .highlight(rgba(0).into()),
                )
                .ink_ripple(false)
                .field_outline(notch, if invalid { label_color } else { palette.border })
                .rounded(px(8.))
                .h(px(ControlMetrics::input(self.size).height))
                .content_start()
                .w_full()
                .px(px(ControlMetrics::input(self.size).padding + 1.))
                .relative()
                .disabled(self.disabled)
                .accessibility_label(self.label.clone())
                .text_size(px(ControlMetrics::input(self.size).font))
                .line_height(px(ControlMetrics::input(self.size).line_height))
                .font_weight(FontWeights::REGULAR)
                .into_any_element(),
            Content::Control(control, ..) => control,
        };
        div()
            .min_w_0()
            .when(multiline, |field| field.flex_grow_1().flex_shrink_0())
            .when(!multiline, |field| field.flex_1())
            .child(
                div().relative().child(control).child(
                    div()
                        .absolute()
                        .left(px(layout.left))
                        .right(px(8.))
                        .top(px(layout.top))
                        .flex()
                        .child(label),
                ),
            )
            .when_some(self.error, |view, error| {
                view.child(
                    div()
                        .mt(px(4.))
                        .text_size(px(11.))
                        .text_color(rgb(0xe5453d))
                        .child(crate::localization::message(cx, &error)),
                )
            })
    }
}

/// Empty labels share the editor's actual line box, not an inherited page line
/// height. Floating labels shrink slightly and straddle the top stroke.
struct LabelLayout {
    left: f32,
    top: f32,
    font: f32,
    line_height: f32,
}
impl LabelLayout {
    fn at(multiline: bool, amount: f32, size: Size) -> Self {
        let m = ControlMetrics::input(size);
        let empty_top = if multiline {
            1. + m.vertical_padding
        } else {
            (m.height - m.line_height) / 2.
        };
        let floating_font = 10.;
        let floating_line = 15.;
        let mix = |from: f32, to: f32| from + (to - from) * amount;
        Self {
            // The border lies outside frame padding; label's animated gap must
            // not change the glyph's start relative to the editor text.
            left: 1. + m.padding - 3. * amount,
            top: mix(empty_top, 0.5 - floating_line / 2.),
            font: mix(m.font, floating_font),
            line_height: mix(m.line_height, floating_line),
        }
    }
}
