//! Product text roles, including platform font-selection compatibility.
use gpui_kit::{FontWeight, Styled, px};

pub struct FontWeights;
impl FontWeights {
    // Product roles from lib/ui/nauterm_typography.dart. CoreText reports the
    // system Medium face at 530, so map the 500 role to that face on macOS.
    pub const REGULAR: FontWeight = FontWeight(400.);
    pub const MEDIUM: FontWeight = ui_weight(500, cfg!(target_os = "macos"));
    pub const SEMIBOLD: FontWeight = ui_weight(500, cfg!(target_os = "macos"));
    pub const BOLD: FontWeight = FontWeight(600.);
}

const fn ui_weight(reference: u16, macos: bool) -> FontWeight {
    FontWeight(if macos && reference == 500 {
        530.
    } else {
        reference as f32
    })
}

/// Settings has its own reference text scale. Apply it after a control's size
/// preset so form text does not depend on control or parent defaults.
#[derive(Clone, Copy)]
pub enum SettingsText {
    Body,
    PageTitle,
    Intro,
    Label,
    Description,
    Header,
    Section,
    Caption,
}
impl SettingsText {
    pub fn apply<T: Styled>(self, element: T) -> T {
        let (size, line, weight) = match self {
            Self::Body => (14., 20., FontWeights::REGULAR),
            Self::PageTitle => (20., 28., FontWeights::SEMIBOLD),
            Self::Intro => (12., 17.2, FontWeights::REGULAR),
            Self::Label => (14., 19.6, FontWeights::REGULAR),
            Self::Description => (12., 16.2, FontWeights::REGULAR),
            Self::Header => (14., 20., FontWeights::SEMIBOLD),
            Self::Section => (11., 15.95, FontWeight::BOLD),
            Self::Caption => (13., 18.6, FontWeights::REGULAR),
        };
        element
            .text_size(px(size))
            .line_height(px(line))
            .font_weight(weight)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reference_roles_select_the_platform_medium_face() {
        assert_eq!(FontWeights::SEMIBOLD, FontWeights::MEDIUM);
        assert_eq!(FontWeights::REGULAR, FontWeight(400.));
        assert_eq!(FontWeights::BOLD, FontWeight(600.));
        assert_eq!(ui_weight(500, true), FontWeight(530.));
        assert_eq!(ui_weight(500, false), FontWeight(500.));
        assert_eq!(ui_weight(400, true), FontWeight(400.));
        assert_eq!(ui_weight(600, true), FontWeight(600.));
    }
}
