use super::{Config, Flow, Parity, Port, default_port};
use crate::{
    components::{
        Button, ButtonCustomVariant, Segmented, SelectEvent, SelectModel, SelectOption,
        motion::Transition,
    },
    host_session::Encoding,
    native::Core,
    palette::Palette,
    typography::FontWeights,
};
use gpui_kit::{
    assets::IconName,
    base::{
        ElementExt,
        input::{InputEvent, InputState},
    },
    component::{ActiveTheme, Disableable, Icon, Sizable},
    prelude::*,
    *,
};
use std::{
    sync::Arc,
    time::{Duration, Instant},
};

pub enum Event {
    Connect { config: Config, save_as_host: bool },
}
pub struct Connection {
    core: Option<Arc<Core>>,
    path: Entity<InputState>,
    baud: Entity<InputState>,
    devices: SelectModel<String>,
    rates: SelectModel<u32>,
    data_bits: u32,
    stop_bits: u32,
    parity: Parity,
    flow: Flow,
    encoding: SelectModel<Encoding>,
    ports: Vec<Port>,
    scanning: bool,
    embedded: bool,
    allow_save: bool,
    advanced: bool,
    advanced_motion: Transition,
    advanced_height: Pixels,
    scan_error: Option<String>,
    error: Option<String>,
    validation_error: Option<String>,
    _inputs: Vec<Subscription>,
}
impl EventEmitter<Event> for Connection {}
impl Focusable for Connection {
    fn focus_handle(&self, cx: &App) -> FocusHandle {
        self.path.read(cx).focus_handle(cx)
    }
}
impl Connection {
    pub fn new(core: Option<Arc<Core>>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        Self::with_config(core, None, false, window, cx)
    }

    pub fn embedded(config: Option<&Config>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        Self::with_config(None, config, true, window, cx)
    }

    fn with_config(
        core: Option<Arc<Core>>,
        config: Option<&Config>,
        embedded: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        crate::components::message::watch(window, cx, |view: &Self| {
            view.error
                .clone()
                .map(crate::components::message::Message::error)
        });
        crate::components::message::watch(window, cx, |view: &Self| {
            view.scan_error
                .clone()
                .map(crate::components::message::Message::error)
        });
        let path_value = config.map_or_else(
            || {
                if embedded {
                    default_port().to_owned()
                } else {
                    String::new()
                }
            },
            |config| config.path.clone(),
        );
        let baud_value = config.map_or(115200, |config| config.baud);
        let path = cx.new(|cx| InputState::new(window, cx).default_value(path_value));
        let baud = cx.new(|cx| InputState::new(window, cx).default_value(baud_value.to_string()));
        let devices = SelectModel::editable(vec![], None, &path, window, cx);
        let rates = SelectModel::editable(
            [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400]
                .into_iter()
                .map(|rate| SelectOption::new(rate, rate.to_string()))
                .collect(),
            Some(baud_value),
            &baud,
            window,
            cx,
        );
        let encoding = SelectModel::new(
            Encoding::ALL
                .into_iter()
                .map(|encoding| SelectOption::new(encoding, encoding.label()))
                .collect(),
            Some(config.map_or_else(Encoding::default, |config| config.encoding)),
            window,
            cx,
        );
        let mut inputs: Vec<_> = [&path, &baud]
            .into_iter()
            .map(|input| {
                cx.subscribe(input, |this: &mut Self, _, event: &InputEvent, cx| {
                    if matches!(event, InputEvent::Change) {
                        this.error = None;
                        this.validation_error = None;
                    }
                    cx.notify();
                })
            })
            .collect();
        inputs.push(cx.subscribe(
            &encoding.state,
            |view, _, event: &SelectEvent<Encoding>, cx| {
                if matches!(event, SelectEvent::Confirm(_)) {
                    view.error = None;
                    view.validation_error = None;
                    cx.notify();
                }
            },
        ));
        let mut view = Self {
            core,
            path,
            baud,
            devices,
            rates,
            data_bits: config.map_or(8, |config| config.data_bits),
            stop_bits: config.map_or(1, |config| config.stop_bits),
            parity: config.map_or(Parity::None, |config| config.parity),
            flow: config.map_or(Flow::None, |config| config.flow),
            encoding,
            ports: vec![],
            scanning: false,
            embedded,
            allow_save: false,
            advanced: false,
            advanced_motion: Transition::new(0.),
            advanced_height: px(0.),
            scan_error: None,
            error: None,
            validation_error: None,
            _inputs: inputs,
        };
        if !embedded {
            view.scan(window, cx);
        }
        view
    }
    pub fn allow_save(mut self, allowed: bool) -> Self {
        self.allow_save = allowed;
        self
    }
    pub fn can_save(&self) -> bool {
        self.allow_save
    }
    pub fn failed(&mut self, message: String, cx: &mut Context<Self>) {
        self.error = Some(message);
        self.validation_error = None;
        cx.notify();
    }
    fn scan(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.scanning {
            return;
        }
        self.scanning = true;
        self.scan_error = None;
        let core = self.core.clone();
        cx.spawn_in(window, async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    let core = core.map(Ok).unwrap_or_else(Core::discover)?;
                    let ports = core.serial_ports()?;
                    Ok::<_, anyhow::Error>((core, ports))
                })
                .await;
            let _ = view.update_in(cx, |view, window, cx| {
                view.scanning = false;
                match result {
                    Ok((core, ports)) => {
                        view.core = Some(core);
                        let current = view.path.read(cx).value().trim().to_owned();
                        let chosen = if view.embedded && current.is_empty() {
                            ports
                                .first()
                                .map(|port| port.path.clone())
                                .unwrap_or(current)
                        } else {
                            current
                        };
                        // Editable options use the path itself, never a display
                        // label that could accidentally be opened as a device.
                        let selected = ports
                            .iter()
                            .any(|port| port.path == chosen)
                            .then_some(chosen);
                        let options = ports
                            .iter()
                            .map(|port| SelectOption::new(port.path.clone(), port.path.clone()))
                            .collect();
                        view.ports = ports;
                        view.devices.reconcile(options, selected, window, cx);
                    }
                    Err(error) => {
                        view.scan_error =
                            Some(format!("Unable to enumerate serial devices: {error}"))
                    }
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    pub(crate) fn assistant_inputs(&self) -> [(&'static str, Entity<InputState>); 2] {
        [
            ("serial_port", self.path.clone()),
            ("baud_rate", self.baud.clone()),
        ]
    }
    pub(crate) fn assistant_options(&self) -> (u32, u32, Parity, Flow) {
        (self.data_bits, self.stop_bits, self.parity, self.flow)
    }
    pub(crate) fn set_options(
        &mut self,
        options: (u32, u32, Parity, Flow),
        cx: &mut Context<Self>,
    ) {
        (self.data_bits, self.stop_bits, self.parity, self.flow) = options;
        cx.notify();
    }

    pub(crate) fn hash_fields(&self, cx: &App, hash: &mut impl std::hash::Hasher) {
        use std::hash::Hash;
        self.path.read(cx).value().hash(hash);
        self.baud.read(cx).value().hash(hash);
        self.data_bits.hash(hash);
        self.stop_bits.hash(hash);
        (self.parity as u32).hash(hash);
        self.flow.hash(hash);
        selected(&self.encoding, Encoding::Utf8, cx)
            .label()
            .hash(hash);
    }
    pub fn configuration(&self, cx: &App) -> anyhow::Result<Config> {
        let config = Config {
            path: self.path.read(cx).value().trim().to_owned(),
            baud: self.baud.read(cx).value().trim().parse().map_err(|_| {
                anyhow::anyhow!("Baud rate must be a positive number up to {}.", u32::MAX)
            })?,
            data_bits: self.data_bits,
            stop_bits: self.stop_bits,
            parity: self.parity,
            flow: self.flow,
            encoding: selected(&self.encoding, Encoding::Utf8, cx),
        };
        config.validate()?;
        Ok(config)
    }

    pub fn submit(&mut self, save_as_host: bool, cx: &mut Context<Self>) {
        self.error = None;
        self.validation_error = None;
        match self.configuration(cx) {
            Ok(config) => cx.emit(Event::Connect {
                config,
                save_as_host,
            }),
            Err(error) => self.validation_error = Some(error.to_string()),
        }
        cx.notify();
    }
}
fn selected<V: Copy + PartialEq + 'static>(model: &SelectModel<V>, default: V, cx: &App) -> V {
    model
        .state
        .read(cx)
        .selected_value()
        .copied()
        .flatten()
        .unwrap_or(default)
}
impl Connection {
    pub(crate) fn device_field(&self, cx: &mut Context<Self>) -> AnyElement {
        div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .child(self.devices.field("workspace.label.serialPort", false)),
            )
            .child(
                Button::new("refresh-serial-devices")
                    .icon(IconName::RefreshCw)
                    .large()
                    .disabled(self.scanning)
                    .loading(self.scanning)
                    .tooltip("workspace.label.refreshSerialDevices")
                    .on_click(cx.listener(|this, _, window, cx| this.scan(window, cx))),
            )
            .into_any_element()
    }
}

fn segment<V: Copy + PartialEq + 'static>(
    id: &'static str,
    label: &'static str,
    selected: V,
    values: impl IntoIterator<Item = (V, SharedString)>,
    cx: &Context<Connection>,
    on_change: impl Fn(&mut Connection, V) + 'static,
) -> Div {
    div()
        .flex()
        .flex_col()
        .gap(px(4.))
        .child(
            div()
                .text_size(px(12.))
                .child(crate::localization::text(cx, label)),
        )
        .child(
            Segmented::new(id, selected, values)
                .height(26.)
                .font_weight(FontWeights::REGULAR)
                .on_change(cx.listener(move |view, value, _, cx| {
                    on_change(view, *value);
                    cx.notify();
                })),
        )
}

impl Connection {
    fn option_segments(&self, cx: &Context<Self>) -> Div {
        div()
            .flex()
            .flex_col()
            .gap(px(12.))
            .child(segment(
                "serial-data-bits",
                "workspace.label.dataBits",
                self.data_bits,
                [8, 7, 6, 5].map(|bits| (bits, bits.to_string().into())),
                cx,
                |view, value| view.data_bits = value,
            ))
            .child(segment(
                "serial-stop-bits",
                "workspace.label.stopBits",
                self.stop_bits,
                [1, 2].map(|bits| (bits, bits.to_string().into())),
                cx,
                |view, value| view.stop_bits = value,
            ))
            .child(segment(
                "serial-flow",
                "workspace.label.flowControl",
                self.flow,
                [
                    (
                        Flow::None,
                        crate::localization::text(cx, "common.label.none"),
                    ),
                    (Flow::RtsCts, Flow::RtsCts.label().into()),
                    (Flow::XonXoff, Flow::XonXoff.label().into()),
                ],
                cx,
                |view, value| view.flow = value,
            ))
            .child(segment(
                "serial-parity",
                "common.label.parity",
                self.parity,
                [
                    (
                        Parity::None,
                        crate::localization::text(cx, "common.label.none"),
                    ),
                    (
                        Parity::Odd,
                        crate::localization::text(cx, "common.label.odd"),
                    ),
                    (
                        Parity::Even,
                        crate::localization::text(cx, "common.label.even"),
                    ),
                ],
                cx,
                |view, value| view.parity = value,
            ))
    }

    fn connection_fields(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let p = Palette::new(cx.theme().is_dark());
        let (reveal, moving) = self.advanced_motion.set(
            f32::from(self.advanced),
            Instant::now(),
            Duration::from_millis(180),
            cx.reduce_motion(),
        );
        if moving {
            window.request_animation_frame();
        }
        let advanced_label = crate::localization::text(cx, "workspace.label.advanced");
        let path = self.path.read(cx).value();
        let status = if self.scanning {
            "workspace.serial.scanning".into()
        } else if self.ports.is_empty() {
            "workspace.serial.empty.description".into()
        } else {
            self.ports
                .iter()
                .find(|port| port.path == path.trim())
                .and_then(|port| port.description.as_ref().map(|_| port.label()))
                .unwrap_or_default()
        };
        div()
            .flex()
            .flex_col()
            .gap(px(20.))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(6.))
                    .child(self.device_field(cx))
                    .when(!status.is_empty(), |view| {
                        view.child(
                            div()
                                .text_size(px(12.))
                                .text_color(p.muted)
                                .child(crate::localization::message(cx, &status)),
                        )
                    }),
            )
            .child(self.rates.digits_field("workspace.label.baudRate", false))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .rounded(px(10.))
                    .bg(p.surface)
                    .child(
                        Button::new("serial-advanced")
                            .custom(if self.advanced {
                                ButtonCustomVariant::new(cx).foreground(p.text.into())
                            } else {
                                ButtonCustomVariant::for_surface(p)
                            })
                            .ink_ripple(!self.advanced)
                            .w_full()
                            .h(px(36.))
                            .px(px(10.))
                            .rounded(px(10.))
                            .accessibility_label(advanced_label.clone())
                            .child(
                                div()
                                    .w_full()
                                    .flex()
                                    .items_center()
                                    .justify_between()
                                    .child(advanced_label)
                                    .child(
                                        Icon::new(IconName::ChevronRight)
                                            .size(px(15.))
                                            .rotate(percentage(reveal * 0.25)),
                                    ),
                            )
                            .on_click(cx.listener(|view, _, _, cx| {
                                view.advanced = !view.advanced;
                                cx.notify();
                            })),
                    )
                    .when(self.advanced || reveal > 0., |view| {
                        let fields = div()
                            .flex()
                            .flex_col()
                            .gap(px(12.))
                            .px(px(10.))
                            .pt(px(2.))
                            .pb(px(10.))
                            .on_prepaint({
                                let owner = cx.weak_entity();
                                move |bounds, _, cx| {
                                    let _ = owner.update(cx, |view, cx| {
                                        if view.advanced_height != bounds.size.height {
                                            view.advanced_height = bounds.size.height;
                                            cx.notify();
                                        }
                                    });
                                }
                            })
                            .child(self.encoding.field("common.label.encoding", false))
                            .child(self.option_segments(cx));
                        view.child(
                            div()
                                .relative()
                                .when(reveal < 1., |clip| {
                                    clip.h(self.advanced_height * reveal).overflow_hidden()
                                })
                                .child(fields.when(reveal < 1., |fields| {
                                    // Measure the fields at their natural height while the
                                    // surrounding clip changes size.
                                    fields.absolute().top_0().left_0().right_0()
                                }))
                                .when(!self.advanced, |clip| {
                                    clip.child(div().absolute().inset_0().occlude())
                                }),
                        )
                    }),
            )
            .when_some(
                crate::components::validation_message(self.validation_error.as_deref(), cx),
                |view, error| view.child(error),
            )
            .into_any_element()
    }
}

impl Render for Connection {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        if !self.embedded {
            return self.connection_fields(window, cx);
        }
        div()
            .flex()
            .flex_col()
            .gap(px(12.))
            .child(self.rates.digits_field("workspace.label.baudRate", false))
            .child(self.encoding.field("common.label.encoding", false))
            .child(self.option_segments(cx))
            .when_some(
                crate::components::validation_message(self.validation_error.as_deref(), cx),
                |view, error| view.child(error),
            )
            .into_any_element()
    }
}
