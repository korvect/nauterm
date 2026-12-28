use super::*;
use crate::host_picker::{HostPicker, PickerEvent};
use crate::localization::{format, text};

pub(super) struct ChainEditor {
    hops: Vec<String>,
    scroll: ScrollHandle,
    picker: Option<(Entity<HostPicker>, Subscription)>,
}

impl Nauterm {
    fn chain_host(&self, uuid: &str) -> Option<&Host> {
        self.data
            .hosts
            .iter()
            .find(|h| h.supports_ssh() && h.uuid.as_deref() == Some(uuid))
    }

    pub(super) fn host_chain_field(
        &self,
        draft: &host_config::Draft,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let p = Palette::new(self.data.dark);
        let hops = &draft.setup.jump_hosts;
        let title = text(cx, "workspace.host.chaining");
        let summary = if hops.is_empty() {
            title.to_string()
        } else {
            hops.iter()
                .map(|uuid| {
                    self.chain_host(uuid)
                        .map(|host| host.name.clone())
                        .unwrap_or_else(|| text(cx, "workspace.host.jumpUnavailable").to_string())
                })
                .collect::<Vec<_>>()
                .join(" → ")
        };
        Field::trigger(
            Button::new("host-chain-field")
                .tooltip(if hops.is_empty() {
                    title.to_string()
                } else {
                    format!("{title} · {summary}")
                })
                .child(
                    div()
                        .flex_1()
                        .min_w_0()
                        .truncate()
                        .text_color(if hops.is_empty() { p.muted } else { p.text })
                        .child(summary),
                )
                .on_click(cx.listener(|this, _, window, cx| {
                    if let Some(draft) =
                        this.editor.as_mut().and_then(|editor| editor.host.as_mut())
                    {
                        draft.chain_page = Some(ChainEditor {
                            hops: draft.setup.jump_hosts.clone(),
                            scroll: ScrollHandle::new(),
                            picker: None,
                        });
                        this.focus.focus(window, cx);
                        cx.notify();
                    }
                })),
            "",
            true,
        )
        .disabled(draft.busy || draft.inheriting)
        .into_any_element()
    }

    fn chain_mut(&mut self) -> Option<&mut ChainEditor> {
        self.editor.as_mut()?.host.as_mut()?.chain_page.as_mut()
    }

    pub(super) fn chain_back(&mut self, window: &mut Window, cx: &mut Context<Self>) -> bool {
        let Some(draft) = self.editor.as_mut().and_then(|editor| editor.host.as_mut()) else {
            return false;
        };
        let Some(page) = &mut draft.chain_page else {
            return false;
        };
        if page.picker.take().is_none() {
            draft.chain_page = None;
        }
        self.focus.focus(window, cx);
        cx.notify();
        true
    }

    fn pick_chain_host(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(editor) = self.editor.as_ref() else {
            return;
        };
        let Some(page) = editor
            .host
            .as_ref()
            .and_then(|draft| draft.chain_page.as_ref())
        else {
            return;
        };
        let mut data = self.data.clone();
        data.hosts
            .retain(|host| eligible(host, editor.id, &page.hops));
        let picker = cx.new(|cx| HostPicker::new(data, window, cx));
        let sub = cx.subscribe_in(
            &picker,
            window,
            |this, picker, event: &PickerEvent, window, cx| {
                let Some(editor) = &mut this.editor else {
                    return;
                };
                let Some(page) = editor
                    .host
                    .as_mut()
                    .and_then(|draft| draft.chain_page.as_mut())
                else {
                    return;
                };
                if !page
                    .picker
                    .as_ref()
                    .is_some_and(|(current, _)| current == picker)
                {
                    return;
                }
                if let PickerEvent::Selected(id) = event
                    && let Some(host) = this
                        .data
                        .hosts
                        .iter()
                        .find(|h| h.id == *id && eligible(h, editor.id, &page.hops))
                    && let Some(uuid) = &host.uuid
                {
                    page.hops.insert(0, uuid.clone());
                }
                page.picker = None;
                this.focus.focus(window, cx);
                cx.notify();
            },
        );
        if let Some(page) = self.chain_mut() {
            page.picker = Some((picker, sub));
            cx.notify();
        }
    }

    pub(super) fn host_chain_page(
        &self,
        editor: &Editor,
        page: &ChainEditor,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let p = Palette::new(self.data.dark);
        if let Some((picker, _)) = &page.picker {
            return div()
                .size_full()
                .border_l_1()
                .border_color(p.border)
                .child(picker.clone())
                .into_any_element();
        }
        let draft = editor.host.as_ref().unwrap();
        let target = self.data.hosts.iter().find(|h| Some(h.id) == editor.id);
        let name = [0, 1]
            .into_iter()
            .map(|i| editor.fields[i].1.read(cx).value().trim().to_owned())
            .find(|s| !s.is_empty())
            .unwrap_or_else(|| text(cx, "common.label.destination").to_string());
        let missing = text(cx, "workspace.host.jumpUnavailable");
        let hosts = page
            .hops
            .iter()
            .map(|id| self.chain_host(id))
            .collect::<Vec<_>>();
        let first = match hosts.first() {
            Some(Some(h)) => h.name.as_str(),
            Some(None) => missing.as_ref(),
            None => &name,
        };
        let can_add = self
            .data
            .hosts
            .iter()
            .any(|h| eligible(h, editor.id, &page.hops));
        let can_save = page.hops != draft.setup.jump_hosts && hosts.iter().all(Option::is_some);
        let mut frame = crate::components::DrawerFrame::new(
            "host-chain",
            "workspace.host.editChain",
            self.data.dark,
        )
        .scroll_handle(&page.scroll)
        .leading(
            Button::new("chain-back")
                .toolbar()
                .ghost()
                .icon(IconName::ArrowLeft)
                .tooltip("common.action.back")
                .on_click(cx.listener(|this, _, window, cx| {
                    this.chain_back(window, cx);
                })),
        )
        .action(
            Button::new("chain-save")
                .small()
                .accent()
                .label("common.action.save")
                .disabled(!can_save)
                .on_click(cx.listener(|this, _, window, cx| {
                    if let Some(draft) = this.editor.as_mut().and_then(|e| e.host.as_mut())
                        && let Some(page) = draft.chain_page.take()
                    {
                        draft.setup.jump_hosts = page.hops;
                        this.focus.focus(window, cx);
                        cx.notify();
                    }
                })),
        )
        .section(
            div()
                .flex_none()
                .flex()
                .flex_col()
                .gap(px(10.))
                .rounded(px(10.))
                .p(px(16.))
                .bg(p.surface)
                .text_size(px(13.))
                .line_height(px(20.))
                .child(format(cx, "workspace.host.chainHint", &[("host", first)]))
                .child(
                    Button::new("chain-add")
                        .large()
                        .secondary()
                        .w_full()
                        .label("workspace.label.addHost")
                        .disabled(!can_add)
                        .on_click(
                            cx.listener(|this, _, window, cx| this.pick_chain_host(window, cx)),
                        ),
                ),
        );
        for (i, host) in hosts.into_iter().chain(std::iter::once(target)).enumerate() {
            let is_target = i == page.hops.len();
            let title = if is_target {
                name.as_str()
            } else {
                host.map_or(missing.as_ref(), |h| h.name.as_str())
            };
            let custom = if is_target {
                draft.selected_icon(cx)
            } else {
                host.and_then(|h| h.icon.as_deref())
            };
            let mut row = div()
                .w_full()
                .flex_none()
                .flex()
                .items_center()
                .gap(px(6.))
                .p(px(10.))
                .rounded(px(10.))
                .bg(p.surface)
                .child(
                    crate::avatar::host(title)
                        .custom_icon(custom)
                        .platform(host.map(|h| h.platform.clone()).unwrap_or_default()),
                )
                .child(
                    div()
                        .min_w_0()
                        .flex_1()
                        .pl(px(4.))
                        .line_clamp(2)
                        .text_size(px(13.))
                        .text_color(if host.is_none() && !is_target {
                            rgb(0xe5453d)
                        } else {
                            p.text
                        })
                        .child(title.to_owned()),
                );
            if !is_target {
                for (id, icon, tip, to) in [
                    (
                        "up",
                        IconName::ChevronUp,
                        "workspace.host.moveUp",
                        i.checked_sub(1),
                    ),
                    (
                        "down",
                        IconName::ChevronDown,
                        "workspace.host.moveDown",
                        Some(i + 1),
                    ),
                    ("remove", IconName::X, "workspace.host.removeJumpHost", None),
                ] {
                    if id != "remove" && to.is_none_or(|index| index >= page.hops.len()) {
                        continue;
                    }
                    row = row.child(
                        Button::new((id, i))
                            .ghost()
                            .size(px(24.))
                            .p_0()
                            .icon(icon)
                            .icon_size(px(14.))
                            .tooltip(tip)
                            .on_click(cx.listener(move |this, _, _, cx| {
                                if let Some(page) = this.chain_mut()
                                    && i < page.hops.len()
                                    && to.is_none_or(|pos| pos < page.hops.len())
                                {
                                    let uuid = page.hops.remove(i);
                                    if let Some(pos) = to {
                                        page.hops.insert(pos, uuid)
                                    }
                                    cx.notify();
                                }
                            })),
                    );
                }
            }
            frame = frame.section(
                div()
                    .flex_none()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap(px(10.))
                    .child(icon(IconName::ArrowDown).text_color(p.muted))
                    .child(row),
            );
        }
        frame
            .footer(
                Button::new("chain-clear")
                    .large()
                    .w_full()
                    .danger()
                    .label("common.action.clear")
                    .disabled(page.hops.is_empty())
                    .on_click(cx.listener(|this, _, _, cx| {
                        if let Some(page) = this.chain_mut() {
                            page.hops.clear();
                            cx.notify();
                        }
                    })),
            )
            .into_any_element()
    }
}

fn eligible(host: &Host, target: Option<Id>, hops: &[String]) -> bool {
    host.supports_ssh()
        && Some(host.id) != target
        && host
            .uuid
            .as_ref()
            .is_some_and(|uuid| !uuid.is_empty() && !hops.contains(uuid))
}
