//! Settings adapters over the shared font inventory.
use super::*;
pub(super) use crate::fonts::{Options, options};
use nauterm_core::font_faces::{self, FontFace};

#[derive(Default)]
pub(super) struct FaceOptions {
    family: String,
    faces: Vec<FontFace>,
    loading: Option<Task<()>>,
}

impl FaceOptions {
    pub(super) fn options(&self) -> Vec<SelectOption<String>> {
        self.faces
            .iter()
            .map(|face| crate::fonts::face_option(&self.family, face))
            .collect()
    }
}

impl Settings {
    pub(super) fn load_terminal_faces(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let family = self.values.terminal.resolved_family().to_owned();
        if self.terminal_faces.family == family {
            return;
        }
        self.terminal_faces.family.clone_from(&family);
        self.terminal_faces.faces.clear();
        self.reconcile_terminal_faces(window, cx);
        self.terminal_faces.loading = Some(cx.spawn_in(window, async move |this, cx| {
            let requested = family.clone();
            let faces = cx
                .background_spawn(async move { font_faces::list(&requested) })
                .await;
            let _ = this.update_in(cx, |this, window, cx| {
                if this.terminal_faces.family != family {
                    return;
                }
                this.terminal_faces.loading = None;
                this.terminal_faces.faces = faces;
                this.reconcile_terminal_faces(window, cx);
                cx.notify();
            });
        }));
    }

    fn reconcile_terminal_faces(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        for control in &mut self.controls {
            if matches!(control.field, Field::Face | Field::BoldFace) {
                let options = self.terminal_faces.options();
                let value = control.field.value(&self.values.terminal);
                let selected = options
                    .iter()
                    .any(|option| option.value().as_ref() == Some(&value))
                    .then_some(value);
                control.select.reconcile(options, selected, window, cx);
            }
        }
    }

    pub fn external_font(
        &mut self,
        family: &str,
        size: f32,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.values.terminal.family = family.into();
        self.values.terminal.size = size;
        if !self.controls.is_empty() {
            self.load_terminal_faces(window, cx);
        }
        let fonts = self.font_options.clone().unwrap_or_default();
        for control in &mut self.controls {
            let options = match control.field {
                Field::Family => crate::fonts::primary_options(&fonts, family),
                Field::Size => crate::fonts::size_options(size),
                _ => continue,
            };
            control.select.reconcile(
                options,
                Some(control.field.value(&self.values.terminal)),
                window,
                cx,
            );
        }
        cx.notify();
    }
}
