use super::*;
use crate::components::ControlMetrics;
use crate::terminal_appearance::Palette as TerminalPalette;
use crate::theme_preview::ThemePreview;
use gpui_kit::component::{Selectable, Size as ControlSize};

const GALLERY_PADDING: Pixels = px(10.);
const GALLERY_GAP: Pixels = px(10.);
const GALLERY_MIN_HEIGHT: Pixels = px(620.);

// Keep the palette's color names in English, matching the Flutter settings.
const COLOR_NAMES: [&str; 23] = [
    "Accent",
    "Foreground",
    "Background",
    "Color",
    "Text",
    "Background",
    "Text",
    "Black",
    "Red",
    "Green",
    "Yellow",
    "Blue",
    "Magenta",
    "Cyan",
    "White",
    "Black",
    "Red",
    "Green",
    "Yellow",
    "Blue",
    "Magenta",
    "Cyan",
    "White",
];

// Flutter uses FittedBox.scaleDown for these names. Shape the complete name,
// then reduce its font size only when the measured cell actually needs it.
fn color_name(name: &'static str, color: Rgba) -> AnyElement {
    div()
        .w_full()
        .h(px(13.))
        .flex_shrink_0()
        .text_size(px(9.))
        .font_weight(FontWeights::MEDIUM)
        .text_color(color)
        .child(
            canvas(
                move |bounds, window, _| {
                    if bounds.size.width <= px(0.) {
                        return None;
                    }
                    let style = window.text_style();
                    let font_size = style.font_size.to_pixels(window.rem_size());
                    let text = SharedString::from(name);
                    let run = style.to_run(text.len());
                    let line = window.text_system().shape_line(
                        text.clone(),
                        font_size,
                        std::slice::from_ref(&run),
                        None,
                    );
                    Some(if line.width > bounds.size.width {
                        window.text_system().shape_line(
                            text,
                            font_size * (bounds.size.width / line.width),
                            &[run],
                            None,
                        )
                    } else {
                        line
                    })
                },
                |bounds, line, window, cx| {
                    if let Some(line) = line {
                        let _ = line.paint(
                            bounds.origin,
                            bounds.size.height,
                            TextAlign::Center,
                            Some(bounds.size.width),
                            window,
                            cx,
                        );
                    }
                },
            )
            .size_full(),
        )
        .into_any_element()
}

impl Settings {
    pub(super) fn init_theme_colors(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        for (index, color) in self
            .values
            .terminal
            .palette_for_mode(self.edit_dark_terminal_theme)
            .editor_colors()
            .into_iter()
            .enumerate()
        {
            let state = cx.new(|cx| RgbState::new(color, window, cx));
            let events = cx.subscribe_in(
                &state,
                window,
                move |this, state, event: &RgbChange, window, cx| {
                    // A overlay dismissed while selecting another theme cannot later
                    // apply its old draft to the new selection.
                    if state.read(cx).revision != event.revision {
                        return;
                    }
                    if let Err(error) = this.values.terminal.change_mode_color(
                        this.edit_dark_terminal_theme,
                        index,
                        event.color,
                    ) {
                        this.error = Some(error.to_string());
                        cx.notify();
                        return;
                    }
                    this.changed(window, cx);
                },
            );
            self.colors.push(ColorControl {
                state,
                _events: events,
            });
        }
    }
    fn select_theme(&mut self, id: ThemeId, window: &mut Window, cx: &mut Context<Self>) {
        if self.edit_dark_terminal_theme {
            self.values.terminal.dark_theme = id;
            self.values.terminal.dark_custom_palette = None;
            self.refresh_theme_colors(window, cx);
        } else {
            self.external_theme(id, window, cx);
        }
        self.changed(window, cx);
    }
    pub fn external_theme(&mut self, id: ThemeId, window: &mut Window, cx: &mut Context<Self>) {
        self.values.terminal.select_theme(id);
        self.refresh_theme_colors(window, cx);
    }
    fn refresh_theme_colors(&self, window: &mut Window, cx: &mut Context<Self>) {
        let values = self
            .values
            .terminal
            .palette_for_mode(self.edit_dark_terminal_theme)
            .editor_colors();
        for (control, color) in self.colors.iter().zip(values) {
            control
                .state
                .update(cx, |state, cx| state.set_value(color, window, cx));
        }
        cx.notify();
    }
    fn color_row(&self, range: std::ops::Range<usize>, ansi: bool) -> AnyElement {
        div()
            .w_full()
            .flex_shrink_0()
            .flex()
            .items_start()
            .gap(px(if ansi { 0. } else { 8. }))
            .children(range.map(|index| {
                div()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap(px(3.))
                    .when(ansi, |view| view.flex_1().min_w_0())
                    .when(!ansi, |view| view.w(px(56.)))
                    .child(color_name(
                        COLOR_NAMES[index],
                        Palette::settings(self.values.dark).muted,
                    ))
                    .child(RgbPicker::new(
                        &self.colors[index].state,
                        format!(
                            "{} {} color",
                            match index {
                                0..=2 => "Primary",
                                3..=4 => "Cursor",
                                5..=6 => "Selection",
                                7..=14 => "Normal",
                                _ => "Bright",
                            },
                            COLOR_NAMES[index]
                        ),
                    ))
            }))
            .into_any_element()
    }
    fn inspector(&self, cx: &App) -> AnyElement {
        let p = Palette::settings(self.values.dark);
        let label = |text: SharedString| {
            SettingsText::Section
                .apply(div().id(SharedString::from(format!("theme-color-section-{text}"))))
                .role(Role::Heading)
                .aria_label(text.clone())
                .text_color(rgb(0x6b7280))
                .child(TrackedText::new(text, px(0.8)))
        };
        let group = |title, gap, content: AnyElement| {
            div()
                .w_full()
                .flex_shrink_0()
                .flex()
                .flex_col()
                .gap(px(gap))
                .child(label(title))
                .child(content)
        };
        let divider = || {
            div()
                .w_full()
                .h(px(1.))
                .flex_shrink_0()
                .my(px(16.))
                .bg(p.border)
        };
        let ansi = |title: &'static str, range| {
            div()
                .w_full()
                .flex_shrink_0()
                .flex()
                .flex_col()
                .gap(px(8.))
                .child(
                    div()
                        .text_size(px(12.))
                        .line_height(px(17.))
                        .font_weight(FontWeights::MEDIUM)
                        .child(title),
                )
                .child(self.color_row(range, true))
        };
        div()
            .w_full()
            .flex_shrink_0()
            .rounded(px(10.))
            .border_1()
            .border_color(p.border)
            .bg(p.sidebar)
            .p(px(14.))
            .flex()
            .flex_col()
            .child(group(
                crate::localization::text(cx, "settings.terminal.theme.group.primary"),
                10.,
                self.color_row(0..3, false),
            ))
            .child(divider())
            .child(group(
                crate::localization::text(cx, "settings.terminal.theme.group.cursor"),
                10.,
                self.color_row(3..5, false),
            ))
            .child(divider())
            .child(group(
                crate::localization::text(cx, "settings.terminal.theme.group.selection"),
                10.,
                self.color_row(5..7, false),
            ))
            .child(divider())
            .child(group(
                crate::localization::text(cx, "settings.terminal.theme.ansiColors.label"),
                12.,
                div()
                    .w_full()
                    .flex()
                    .flex_col()
                    .gap(px(14.))
                    .child(ansi("Normal", 7..15))
                    .child(ansi("Bright", 15..23))
                    .into_any_element(),
            ))
            .into_any_element()
    }
    pub(super) fn theme_section(&self, window: &Window, cx: &mut Context<Self>) -> AnyElement {
        let p = Palette::settings(self.values.dark);
        let compact = window.viewport_size().width < px(720.);
        let search_height = px(ControlMetrics::settings_input(ControlSize::default()).height);
        let usable = (f32::from(window.viewport_size().width) - 252.).min(1000.);
        let gallery_width = if compact {
            usable - 20.
        } else {
            (usable - 24.) / 2. - 20.
        };
        let columns = if gallery_width < 500. { 2 } else { 3 };
        let (theme, custom) = self
            .values
            .terminal
            .theme_for_mode(self.edit_dark_terminal_theme);
        let selected = custom.is_none().then_some(theme);
        let ready = self.theme_gallery_ready;
        let row_count = if ready {
            self.theme_matches.len().div_ceil(columns)
        } else {
            0
        };
        let previews = div()
            .min_w_0()
            .when(compact, |view| view.w_full())
            .when(!compact, |view| view.flex_1())
            .flex()
            .flex_col()
            .gap(px(14.))
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .children([false, true].into_iter().map(|dark| {
                        let (theme, custom) = self.values.terminal.theme_for_mode(dark);
                        let title = if custom.is_some() {
                            "Custom".into()
                        } else {
                            theme.label()
                        };
                        let label = if dark {
                            "settings.terminal.darkTheme"
                        } else {
                            "settings.terminal.lightTheme"
                        };
                        div()
                            .flex_1()
                            .min_w_0()
                            .flex()
                            .flex_col()
                            .gap(if compact { px(4.) } else { GALLERY_GAP })
                            .child(
                                div()
                                    .when(!compact, |view| {
                                        view.mt(GALLERY_PADDING + px(1.))
                                            .h(search_height)
                                            .flex()
                                            .items_center()
                                    })
                                    .child(crate::localization::text(cx, label)),
                            )
                            .child(
                                Button::new(if dark {
                                    "edit-dark-terminal-theme"
                                } else {
                                    "edit-light-terminal-theme"
                                })
                                .ghost()
                                .p_0()
                                .h(px(ThemePreview::COMPACT_HEIGHT))
                                .child(
                                    ThemePreview::new(
                                        title,
                                        self.values.terminal.palette_for_mode(dark),
                                    )
                                    .compact()
                                    .selected(self.edit_dark_terminal_theme == dark),
                                )
                                .on_click(cx.listener(
                                    move |this, _, window, cx| {
                                        this.edit_dark_terminal_theme = dark;
                                        this.refresh_theme_colors(window, cx);
                                    },
                                )),
                            )
                    })),
            )
            .child(self.inspector(cx));

        // The inspector establishes the desktop row height. Keep the
        // virtualized list inside the gallery's resulting viewport.
        let gallery = div().relative().min_w_0().min_h(GALLERY_MIN_HEIGHT)
                .when(compact, |view| view.w_full())
                .when(!compact, |view| view.flex_1())
            .child(div().absolute().inset_0()
                .rounded(px(10.)).border_1().border_color(p.border).bg(p.sidebar).p(GALLERY_PADDING).flex().flex_col().gap(GALLERY_GAP)
                .child(Input::new(&self.theme_search).aria_label(crate::localization::text(cx, "common.label.searchThemes")).cleanable(true).prefix(Icon::new(IconName::Search).with_size(px(14.))))
                .child(div().flex_1().min_h_0().overflow_hidden()
                    .when(!ready, |view| view.flex().items_center().justify_center().child(crate::components::Spinner::new()))
                    .when(ready && row_count == 0, |view| view.flex().items_center().justify_center().text_color(p.muted).child(crate::localization::text(cx, "workspace.description.noMatchingThemes")))
                    .when(row_count > 0, |view| view.child(crate::components::uniform_scrollbar("theme-grid-scrollbar", uniform_list("terminal-theme-grid", row_count,
                        cx.processor(move |this, rows: std::ops::Range<usize>, _, cx| {
                            rows.map(|row| {
                                let start = row * columns;
                                let end = (start + columns).min(this.theme_matches.len());
                                div().w_full().h(px(142.)).pb(px(10.)).flex().gap(px(10.))
                                    .children(this.theme_matches[start..end].iter().copied().map(|id| {
                                        let colors = TerminalPalette::new(id);
                                        Button::new(SharedString::from(format!("theme-{}", id.id()))).ghost().selected(selected == Some(id))
                                            .flex_1().min_w_0().h(px(132.)).p_0().rounded(px(8.)).accessibility_label(id.label())
                                            .child(ThemePreview::new(id.label(), colors).selected(selected == Some(id)))
                                            .on_click(cx.listener(move |this, _, window, cx| this.select_theme(id, window, cx)))
                                    }))
                                    .children((end - start..columns).map(|_| div().flex_1().min_w_0()))
                            }).collect()
                        })).track_scroll(&self.theme_scroll).size_full(), &self.theme_scroll)))));

        div()
            .w_full()
            .flex()
            .flex_col()
            .gap(px(14.))
            .child(
                self.row(
                    "settings.terminal.followTheme.title",
                    "settings.terminal.followTheme.description",
                    Switch::new(
                        "follow-terminal-appearance",
                        "settings.terminal.followTheme.title",
                        self.values.terminal.follow_app_theme,
                    )
                    .on_change(cx.listener(|this, value, window, cx| {
                        this.values.terminal.follow_app_theme = *value;
                        this.changed(window, cx);
                    })),
                ),
            )
            .child(
                div()
                    .w_full()
                    .flex()
                    .gap(px(24.))
                    .when(compact, |view| view.flex_col().items_start())
                    .when(!compact, |view| view.items_stretch())
                    .child(previews)
                    .child(gallery),
            )
            .into_any_element()
    }
}
