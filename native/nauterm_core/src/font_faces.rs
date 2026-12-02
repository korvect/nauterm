use std::sync::OnceLock;

use fontdb::{Database, FaceInfo, Stretch, Style};
use serde::{Deserialize, Serialize};
use skrifa::string::StringId;
use skrifa::{FontRef, MetadataProvider};

#[derive(Clone, Copy, Debug, Default, Deserialize, Eq, Ord, PartialEq, PartialOrd, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum FontFaceStyle {
    #[default]
    Normal,
    Italic,
    Oblique,
}

impl FontFaceStyle {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Normal => "normal",
            Self::Italic => "italic",
            Self::Oblique => "oblique",
        }
    }
}

impl From<Style> for FontFaceStyle {
    fn from(style: Style) -> Self {
        match style {
            Style::Normal => Self::Normal,
            Style::Italic => Self::Italic,
            Style::Oblique => Self::Oblique,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct FontFace {
    pub name: String,
    pub weight: u16,
    pub style: FontFaceStyle,
}

/// Discovers the named weights and slants available to the terminal's font selector.
/// Run this on a background thread because the first query builds the font catalog.
pub fn list(family: &str) -> Vec<FontFace> {
    static SYSTEM_FONTS: OnceLock<Database> = OnceLock::new();
    let fonts = SYSTEM_FONTS.get_or_init(|| {
        let mut fonts = Database::new();
        fonts.load_system_fonts();
        fonts
    });
    let matches: Vec<_> = fonts
        .faces()
        .filter(|face| {
            face.families
                .iter()
                .any(|(name, _)| name.eq_ignore_ascii_case(family))
        })
        .collect();
    // Both renderers select by weight and slant with the family's default width.
    let has_normal_width = matches.iter().any(|face| face.stretch == Stretch::Normal);
    let mut result = Vec::new();
    for face in matches {
        if has_normal_width && face.stretch != Stretch::Normal {
            continue;
        }
        fonts.with_face_data(face.id, |data, index| {
            if let Ok(font) = FontRef::from_index(data, index) {
                add_faces(&mut result, &font, face);
            }
        });
    }
    result.sort_by_key(|face| (face.weight, face.style));
    result.dedup_by_key(|face| (face.weight, face.style));
    result
}

fn add_faces(output: &mut Vec<FontFace>, font: &FontRef<'_>, face: &FaceInfo) {
    let name = |id| {
        font.localized_strings(id)
            .english_or_first()
            .map(|value| value.to_string())
            .filter(|value| !value.trim().is_empty())
    };
    let style = face.style.into();
    let weight = face.weight.0.clamp(1, 1000);
    if let Some(name) =
        name(StringId::TYPOGRAPHIC_SUBFAMILY_NAME).or_else(|| name(StringId::SUBFAMILY_NAME))
    {
        output.push(FontFace {
            name,
            weight,
            style,
        });
    }
    for instance in font.named_instances().iter() {
        let mut weight = weight;
        let mut italic = style == FontFaceStyle::Italic;
        let mut oblique = style == FontFaceStyle::Oblique;
        let mut default_other_axes = true;
        for (axis, value) in font.axes().iter().zip(instance.user_coords()) {
            match &axis.tag().to_be_bytes() {
                b"wght" => weight = value.round().clamp(1., 1000.) as u16,
                b"ital" => italic = value >= 0.5,
                b"slnt" => oblique = value != 0.,
                _ => default_other_axes &= value == axis.default_value(),
            }
        }
        if !default_other_axes {
            continue;
        }
        if let Some(name) = name(instance.subfamily_name_id()) {
            let style = if italic {
                FontFaceStyle::Italic
            } else if oblique {
                FontFaceStyle::Oblique
            } else {
                FontFaceStyle::Normal
            };
            output.push(FontFace {
                name,
                weight,
                style,
            });
        }
    }
}
