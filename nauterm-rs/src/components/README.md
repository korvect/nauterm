# Product components

This module holds Nauterm RS's own controls. GPUI Base supplies the low-level
primitives — focus, activation, text editing, IME, and positioning — and these
components add the product's appearance, interaction states, and motion on top.

Behavior is shared; only the skin changes with the surface:

| Surface | Skin | Field labels |
| --- | --- | --- |
| Workspace | Default (`crate::components`) | Floating |
| Settings | `crate::components::settings` | External |
| Terminal tools | Terminal palette, passed in explicitly | External (`terminal_field`) |

```rust,ignore
use crate::components::{Button, Field, Input};
use crate::components::settings::{Button as SettingsButton, Input as SettingsInput};
use gpui_kit::{component::Sizable, px};

Button::new("retry").small().primary().label("Retry");
SettingsButton::new("done").accent().label("Done");
Input::new(&search).aria_label("Search");
Input::multiline(&script).h(px(100.)).aria_label("Script");
Field::input(&password, "Password").secret(true);
```

## Building UI

- **Reuse before you build.** Use the application's Input, Select, Button,
  Menu, Overlay, Modal, and scrollbar components instead of new ones.
  Multiline editing is an `Input` variant (`Input::multiline`); there is no
  separate public Textarea component.
- **Theme samples.** Use `theme_preview::ThemePreview` wherever a terminal
  theme is previewed: terminal tools, host editing, galleries, and settings.
- **Terminal forms.** Use the terminal control skin for terminal appearance
  fields and for inline snippet forms.
- **Icons.** Use Lucide for standard icons such as X, Plus, ChevronDown, and
  CircleCheck. The application glyph catalog keeps only product-specific
  shapes.
- **Stable layout.** Give retained controls and management cards stable
  resource IDs. Selection, hover, and focus must never change their size.

## Interaction

### Buttons

- Buttons activate when the pointer is released inside the control.
- Ordinary buttons show ripple feedback; resizing titlebar tabs do not.

### Menus and Selects

- Never highlight the first option implicitly.
- A Select keeps its committed selection separate from hover and keyboard
  focus.
- Multi-select options stay visible, and the menu stays open after each
  selection.
- Read-only Selects show no text cursor. Editable and multi-select fields can
  be cleared, and filtering always makes a Select editable.
- Affix buttons keep the pointer cursor and do not take focus from the editor.
- Chevrons rotate when their menu opens.

### Scrolling

- Select lists show their scrollbar only while hovered or being dragged.
- The shared scroll components handle nested scrolling and convert platform
  wheel events.

### Overlays and dialogs

- `Overlay` handles layering, positioning, dismissal, and returning focus.
- Dialogs are built from `Modal` and `DialogFrame`. Clicking the backdrop does
  not close a dialog unless the dialog opts in.
- Keep the dialog surface opaque while the backdrop and surface animate.

## Errors and feedback

- Show validation next to the field it belongs to, with `Field::error` or
  `validation_message`.
- Report operational failures through the owning window's Message host.
- Use `message::watch_many` when several independent sources can report
  errors.

## Typography and motion

Use the shared typography roles and transitions that respect the system's
reduced-motion setting.

## Testing

Automated tests cover pure state and layout calculations. Visuals, focus,
keyboard, IME, and pointer interactions are verified manually.
