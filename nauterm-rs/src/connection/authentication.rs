//! Connection prompts reuse Keychain metadata and its existing nested editor.
//! Secrets are resolved by the vault worker only after explicit submission.
use super::*;
use crate::typography::FontWeights;
use crate::{
    components::{Spinner, management::ButtonGroup, menu::MenuItem},
    keychain::{Keychain, Kind, RelatedEvent},
    model::CredentialRef,
    vault::{
        Vault,
        authentication::{self as credentials, Binding, Catalog, Credential},
    },
};
use gpui_kit::component::Icon;
use nauterm_core::ssh::AuthenticationCredentials;

#[derive(Default)]
pub(super) struct State {
    pub(super) vault: Option<Vault>,
    pub(super) keychain: Option<WeakEntity<Keychain>>,
    binding: Option<Binding>,
    catalog: Option<Catalog>,
    pub(super) selected: Option<i64>,
    loaded: bool,
    loaded_keys: bool,
    pub(super) loading: bool,
    pub busy: bool,
    pub(super) save: Option<bool>,
    generation: u64,
    task: Option<Task<()>>,
    pub(super) related: Option<(Entity<Keychain>, Subscription)>,
}
impl State {
    pub fn invalidate(&mut self) {
        self.generation += 1;
        self.task = None;
        self.catalog = None;
        self.loaded = false;
        self.loaded_keys = false;
        self.loading = false;
        self.busy = false;
    }
}
impl Connection {
    pub(crate) fn uses_ssh_authentication(&self) -> bool {
        self.target.ssh().is_some()
    }
    pub(crate) fn with_authentication(
        mut self,
        vault: Option<Vault>,
        keychain: Option<WeakEntity<Keychain>>,
        binding: Option<Binding>,
    ) -> Self {
        self.auth.vault = vault;
        self.auth.keychain = keychain;
        self.auth.binding = binding.filter(|binding| {
            self.target
                .ssh()
                .is_some_and(|options| binding.matches(options))
        });
        self
    }
    pub(crate) fn configure_authentication(
        &mut self,
        vault: Option<Vault>,
        keychain: WeakEntity<Keychain>,
        binding: Option<Binding>,
        cx: &mut Context<Self>,
    ) {
        self.auth.invalidate();
        self.auth.vault = vault;
        self.auth.keychain = Some(keychain);
        self.auth.binding = binding.filter(|binding| {
            self.target
                .ssh()
                .is_some_and(|options| binding.matches(options))
        });
        cx.notify();
    }
    pub(super) fn ensure_authentication(&mut self, cx: &mut Context<Self>) {
        if self.state.phase != Phase::Authentication
            || self.state.challenge.is_some()
            || !matches!(
                self.auth_step(),
                Intervention::Username | Intervention::Password | Intervention::PublicKey
            )
        {
            return;
        }
        let keys = self.mode == AuthMode::PublicKey;
        if self.auth.loading
            || self.auth.busy
            || self.auth.loaded && (!keys || self.auth.loaded_keys)
        {
            return;
        }
        let Some(vault) = self.auth.vault.clone() else {
            return;
        };
        let binding = if self.hop_options.is_some() {
            None
        } else {
            self.auth.binding.clone()
        };
        self.auth.loading = true;
        self.auth.generation += 1;
        let generation = self.auth.generation;
        self.auth.task = Some(cx.spawn(async move |this, cx| {
            let result = vault.authentication_catalog(binding, keys).await;
            let _ = this.update(cx, |this, cx| {
                if generation != this.auth.generation {
                    return;
                }
                this.auth.loading = false;
                this.auth.loaded = true;
                this.auth.loaded_keys = keys;
                match result {
                    Ok(catalog) => {
                        if this.auth.selected.is_none() {
                            this.auth.selected = catalog.selected_key;
                        }
                        this.error = catalog.save_error.clone();
                        this.auth.catalog = Some(catalog);
                    }
                    Err(error) => this.error = Some(error.to_string()),
                }
                cx.notify();
            });
        }));
    }
    pub(super) fn needs_key_passphrase(&self) -> bool {
        self.state.requires_key_passphrase()
            && self
                .auth_options()
                .is_some_and(|options| !options.private_key.is_empty())
    }

    pub(super) fn auth_step(&self) -> Intervention {
        if self.state.challenge.is_some() {
            return Intervention::KeyboardInteractive;
        }
        if self
            .target
            .ssh()
            .is_some_and(|options| options.username.is_empty())
        {
            return Intervention::Username;
        }
        if self.requires_fido2_pin() {
            return Intervention::SecurityKeyPin;
        }
        if self.needs_key_passphrase() {
            return Intervention::Passphrase;
        }
        match self.mode {
            AuthMode::Password => Intervention::Password,
            AuthMode::Interactive => Intervention::KeyboardInteractive,
            AuthMode::PublicKey => Intervention::PublicKey,
        }
    }

    pub(super) fn shows_auth_modes(&self) -> bool {
        self.state.challenge.is_none()
            && matches!(
                self.auth_step(),
                Intervention::Password
                    | Intervention::KeyboardInteractive
                    | Intervention::PublicKey
            )
            && AuthMode::choices(&self.state).count() > 1
    }

    pub(super) fn sync_challenge_inputs(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let challenge = self.state.challenge.as_ref();
        if self.challenge_id == challenge.map(|challenge| challenge.id) {
            return;
        }
        self.challenge_id = challenge.map(|challenge| challenge.id);
        self.challenge_subscriptions.clear();
        self.challenge_scroll = ScrollHandle::new();
        for input in self.challenge_inputs.drain(..) {
            input.update(cx, |input, cx| input.set_value("", window, cx));
        }
        if let Some(challenge) = challenge {
            self.error = None;
            self.needs_auth_focus = true;
            let id = challenge.id;
            for (index, prompt) in challenge.prompts.iter().enumerate() {
                let input = cx.new(|cx| InputState::new(window, cx).masked(!prompt.echo));
                self.challenge_subscriptions.push(cx.subscribe_in(
                    &input,
                    window,
                    move |this, _, event: &InputEvent, window, cx| {
                        if this.state.challenge.as_ref().map(|item| item.id) != Some(id) {
                            return;
                        }
                        if matches!(event, InputEvent::Focus) {
                            this.challenge_scroll.scroll_to_item(index + 1);
                            cx.notify();
                        } else if matches!(event, InputEvent::PressEnter { .. }) {
                            if let Some(next) = this.challenge_inputs.get(index + 1) {
                                next.update(cx, |input, cx| input.focus(window, cx));
                            } else {
                                this.authenticate(window, cx);
                            }
                        }
                    },
                ));
                self.challenge_inputs.push(input);
            }
        }
    }

    pub(super) fn cancel_challenge(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let Some(challenge) = self.state.challenge.take() else {
            return;
        };
        let owner = self.attached.as_ref().and_then(WeakEntity::upgrade);
        if let Some(session) = self
            .session
            .as_ref()
            .or_else(|| owner.as_ref().map(|terminal| &terminal.read(cx).session))
        {
            let _ = session.respond_to_authentication(challenge.id, None);
        }
        self.sync_challenge_inputs(window, cx);
    }

    pub(super) fn can_save_connection(&self) -> bool {
        self.hop_options.is_none() && self.auth.binding.is_some()
    }

    fn can_authenticate(&self, cx: &App) -> bool {
        if self.auth.busy {
            return false;
        }
        if self.state.challenge.is_some() {
            return self.state.challenge.as_ref().is_some_and(|challenge| {
                Some(challenge.id) == self.challenge_id
                    && challenge.prompts.len() == self.challenge_inputs.len()
            });
        }
        if self.requires_fido2_pin() {
            return !self.fido2_pin.read(cx).value().is_empty();
        }
        if self.needs_key_passphrase() {
            return !self.passphrase.read(cx).value().is_empty();
        }
        let username = self.username.read(cx).value();
        if self.hop_options.is_none()
            && (username.trim().is_empty() || username.chars().any(char::is_control))
        {
            return false;
        }
        if self
            .target
            .ssh()
            .is_some_and(|options| options.username.is_empty())
        {
            return true;
        }
        match self.mode {
            AuthMode::Password => !self.password.read(cx).value().is_empty(),
            AuthMode::Interactive => self.state.keyboard_interactive_request().is_some(),
            AuthMode::PublicKey => self
                .auth
                .catalog
                .as_ref()
                .and_then(|catalog| catalog.keys.as_ref())
                .is_some_and(|keys| {
                    keys.iter()
                        .any(|key| Some(key.summary.id) == self.auth.selected)
                }),
        }
    }
    pub(super) fn authenticate(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.submit_authentication(self.auth.save.unwrap_or(false), window, cx);
    }
    fn submit_authentication(&mut self, save: bool, window: &mut Window, cx: &mut Context<Self>) {
        if !self.can_authenticate(cx) {
            return;
        }
        if let Some(challenge) = &self.state.challenge {
            let responses = self
                .challenge_inputs
                .iter()
                .map(|input| input.read(cx).value().to_string())
                .collect();
            let owner = self.attached.as_ref().and_then(WeakEntity::upgrade);
            let result = self
                .session
                .as_ref()
                .or_else(|| owner.as_ref().map(|terminal| &terminal.read(cx).session))
                .ok_or_else(|| anyhow::anyhow!("The connection is no longer active."))
                .and_then(|session| {
                    session.respond_to_authentication(challenge.id, Some(responses))
                });
            match result {
                Ok(()) => {
                    self.state.challenge = None;
                    self.state.notices.clear();
                    self.state.phase = Phase::Connecting;
                    self.sync_challenge_inputs(window, cx);
                    self.error = None;
                }
                Err(error) => self.error = Some(error.to_string()),
            }
            cx.notify();
            return;
        }
        if self.requires_fido2_pin() {
            let Some(options) = self.hop_options.as_mut().or_else(|| self.target.ssh_mut()) else {
                return;
            };
            options.fido2_pin = Zeroizing::new(self.fido2_pin.read(cx).value().to_string());
            options.password.zeroize();
            self.fido2_pin
                .update(cx, |input, cx| input.set_value("", window, cx));
            let options = options.clone();
            self.finish_authentication(options, window, cx);
            return;
        }
        let Some(mut options) = self.auth_options().cloned() else {
            return;
        };
        if self.hop_options.is_none() && options.username.is_empty() {
            options.username = self.username.read(cx).value().trim().to_owned();
            let save = save && self.can_save_connection();
            self.auth.save = Some(save);
            if save {
                self.resolve_authentication(options, Credential::Username, true, window, cx);
            } else {
                self.finish_authentication(options, window, cx);
            }
            return;
        }
        if self.needs_key_passphrase() {
            options.passphrase = Zeroizing::new(self.passphrase.read(cx).value().to_string());
            self.finish_authentication(options, window, cx);
            return;
        }
        options.username = self.username.read(cx).value().trim().to_owned();
        let credential = match self.mode {
            AuthMode::Interactive => {
                if let Some(id) = self.state.keyboard_interactive_request() {
                    self.password
                        .update(cx, |input, cx| input.set_value("", window, cx));
                    self.send_credentials(
                        id,
                        AuthenticationCredentials::keyboard_interactive(),
                        cx,
                    );
                }
                return;
            }
            AuthMode::Password => {
                Credential::Password(Zeroizing::new(self.password.read(cx).value().to_string()))
            }
            AuthMode::PublicKey => {
                let Some(key) = self
                    .auth
                    .catalog
                    .as_ref()
                    .and_then(|catalog| catalog.keys.as_ref())
                    .and_then(|keys| {
                        keys.iter()
                            .find(|key| Some(key.summary.id) == self.auth.selected)
                    })
                    .cloned()
                else {
                    return;
                };
                Credential::Key {
                    key,
                    passphrase: None,
                }
            }
        };
        let save = save && self.can_save_connection();
        self.auth.save = Some(save);
        self.resolve_authentication(options, credential, save, window, cx);
    }

    fn resolve_authentication(
        &mut self,
        mut options: SshOptions,
        credential: Credential,
        save: bool,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let save_target = if save {
            let Some(target) = self
                .auth
                .catalog
                .as_ref()
                .and_then(|catalog| catalog.save_target.clone())
            else {
                return;
            };
            Some(target)
        } else {
            None
        };
        // An explicit password-only Continue is independent of Keychain
        // availability and does not need to open a database transaction.
        let credential = match credential {
            Credential::Password(password) if !save => {
                match credentials::apply_password(&mut options, password) {
                    Ok(()) => self.finish_authentication(options, window, cx),
                    Err(error) => {
                        self.error = Some(error.to_string());
                        cx.notify();
                    }
                }
                return;
            }
            credential => credential,
        };
        let Some(vault) = self.auth.vault.clone() else {
            self.error = Some("Keychain is unavailable. Open Keychain and retry.".into());
            cx.notify();
            return;
        };
        self.auth.busy = true;
        self.error = None;
        self.auth.generation += 1;
        let generation = self.auth.generation;
        self.auth.task = Some(cx.spawn_in(window, async move |this, cx| {
            let result = vault
                .authenticate_connection(options, credential, save_target)
                .await;
            let _ = this.update_in(cx, |this, window, cx| {
                if generation != this.auth.generation {
                    return;
                }
                this.auth.busy = false;
                match result {
                    Ok(options) => {
                        if save && let Some(owner) = &this.auth.keychain {
                            let _ = owner.update(cx, |owner, cx| owner.refresh(cx));
                        }
                        this.finish_authentication(options, window, cx);
                    }
                    Err(error) => {
                        this.error = Some(error.to_string());
                        cx.notify();
                    }
                }
            });
        }));
        cx.notify();
    }
    fn send_credentials(
        &mut self,
        id: u64,
        credentials: AuthenticationCredentials,
        cx: &mut Context<Self>,
    ) {
        let owner = self.attached.as_ref().and_then(WeakEntity::upgrade);
        let result = self
            .session
            .as_ref()
            .or_else(|| owner.as_ref().map(|terminal| &terminal.read(cx).session))
            .ok_or_else(|| anyhow::anyhow!("The connection is no longer active."))
            .and_then(|session| session.respond_to_credentials(id, credentials));
        match result {
            Ok(()) => {
                self.state.credentials = None;
                self.state.phase = Phase::Connecting;
                self.error = None;
            }
            Err(error) => self.error = Some(error.to_string()),
        }
        cx.notify();
    }

    fn finish_authentication(
        &mut self,
        options: SshOptions,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let Some(target) = self.hop_options.as_mut().or_else(|| self.target.ssh_mut()) else {
            return;
        };
        *target = options.clone();
        // Standalone SFTP reconnects for every request. Keep the selected
        // credential on this in-memory hop, never on the destination.
        if self.sftp_directory.is_some()
            && self.hop_options.is_some()
            && let Some([stage, _]) = self.state.chain
            && let Some(route) = self
                .target
                .ssh_mut()
                .and_then(|target| target.chain.as_mut())
            && let Some(hop) = route.jump_hosts.get_mut(stage - 1)
        {
            let optional = |value: &str| (!value.is_empty()).then(|| value.to_owned());
            hop.password = optional(&options.password);
            hop.private_key = optional(&options.private_key);
            hop.certificate = optional(&options.certificate);
            hop.passphrase = optional(&options.passphrase);
        }
        for input in [&self.password, &self.passphrase] {
            input.update(cx, |input, cx| input.set_value("", window, cx));
        }
        if let Some((id, _)) = self.state.credentials.as_ref() {
            let optional = |secret: &str| (!secret.is_empty()).then(|| secret.to_owned());
            let passphrase =
                match crate::fido2::authentication(&options.passphrase, &options.fido2_pin) {
                    Ok(passphrase) => passphrase,
                    Err(error) => {
                        self.error = Some(error.to_string());
                        cx.notify();
                        return;
                    }
                };
            let credentials = AuthenticationCredentials {
                method: if options.private_key.is_empty() {
                    "password"
                } else {
                    "publickey"
                }
                .into(),
                password: optional(&options.password),
                private_key: optional(&options.private_key),
                certificate: optional(&options.certificate),
                passphrase: optional(&passphrase),
            };
            self.send_credentials(*id, credentials, cx);
        } else {
            self.start(window, cx);
        }
    }
    pub(super) fn add_authentication_key(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.auth.busy || self.auth.related.is_some() {
            return;
        }
        let source = self.auth.keychain.as_ref().and_then(|owner| {
            owner
                .update(cx, |owner, cx| owner.related_source(cx))
                .ok()
                .flatten()
        });
        let Some(source) = source else {
            return;
        };
        let view = cx.new(|cx| Keychain::related(source, Kind::Key, "", "", window, cx));
        let events = cx.subscribe_in(
            &view,
            window,
            |this, view, event: &RelatedEvent, window, cx| {
                if this
                    .auth
                    .related
                    .as_ref()
                    .is_none_or(|(current, _)| current != view)
                {
                    return;
                }
                if let RelatedEvent::Saved(CredentialRef::Key(id)) = event {
                    this.auth.selected = Some(*id);
                    this.auth.invalidate();
                    this.error = None;
                }
                this.auth.related = None;
                this.focus.focus(window, cx);
                cx.notify();
            },
        );
        self.auth.related = Some((view, events));
        cx.notify();
    }
    pub(super) fn authentication_keys(&self, cx: &mut Context<Self>) -> AnyElement {
        let p = Palette::new(self.dark);
        let keys = self
            .auth
            .catalog
            .as_ref()
            .and_then(|catalog| catalog.keys.as_ref());
        if self.auth.loading
            || keys.is_none() && self.auth.vault.is_some() && !self.auth.loaded_keys
        {
            return div()
                .h(px(64.))
                .flex()
                .items_center()
                .justify_center()
                .child(Spinner::new())
                .into_any_element();
        }
        let Some(keys) = keys.filter(|keys| !keys.is_empty()) else {
            return div()
                .h(px(64.))
                .rounded(px(13.))
                .bg(p.surface)
                .flex()
                .items_center()
                .justify_center()
                .text_size(px(13.))
                .text_color(p.muted)
                .child(crate::localization::text(
                    cx,
                    "workspace.description.noPublicKeysAvailable",
                ))
                .into_any_element();
        };
        div()
            .id("authentication-key-list")
            .min_h_0()
            .max_h(px(220.))
            .overflow_y_scroll()
            .scrollbars()
            .flex()
            .flex_col()
            .gap(px(10.))
            .children(keys.iter().map(|key| {
                let id = key.summary.id;
                let selected = self.auth.selected == Some(id);
                let subtitle = key.summary.algorithm.clone();
                Button::new(("authentication-key", id as u64))
                    .h(px(64.))
                    .w_full()
                    .flex_shrink_0()
                    .px(px(14.))
                    .rounded(px(13.))
                    .disabled(self.auth.busy)
                    .custom(
                        ButtonCustomVariant::new(cx)
                            .color(p.surface.into())
                            .foreground(p.text.into())
                            .hover(p.hover.into())
                            .active(p.control.into()),
                    )
                    .border_1()
                    .border_color(if selected { p.accent } else { p.surface })
                    .child(
                        div()
                            .flex()
                            .w_full()
                            .items_center()
                            .gap(px(14.))
                            .child(
                                div()
                                    .size(px(40.))
                                    .flex_shrink_0()
                                    .rounded(px(10.))
                                    .bg(rgb(0x00649d))
                                    .text_color(rgb(0xffffff))
                                    .flex()
                                    .items_center()
                                    .justify_center()
                                    .child(Icon::new(IconName::KeyRound).with_size(px(24.))),
                            )
                            .child(
                                div()
                                    .flex_1()
                                    .min_w_0()
                                    .flex()
                                    .flex_col()
                                    .items_start()
                                    .gap(px(2.))
                                    .child(
                                        div()
                                            .w_full()
                                            .truncate()
                                            .text_size(px(14.))
                                            .font_weight(FontWeights::SEMIBOLD)
                                            .child(key.summary.name.clone()),
                                    )
                                    .child(
                                        div()
                                            .w_full()
                                            .truncate()
                                            .text_size(px(11.))
                                            .font_weight(FontWeights::MEDIUM)
                                            .text_color(p.muted)
                                            .child(subtitle),
                                    ),
                            )
                            .when(selected, |view| {
                                view.child(
                                    Icon::new(IconName::CircleCheck)
                                        .with_size(px(18.))
                                        .text_color(p.accent),
                                )
                            }),
                    )
                    .on_click(cx.listener(move |this, _, window, cx| {
                        if this.auth.selected != Some(id) {
                            this.passphrase
                                .update(cx, |input, cx| input.set_value("", window, cx));
                        }
                        this.auth.selected = Some(id);
                        this.error = None;
                        cx.notify();
                    }))
            }))
            .into_any_element()
    }
    pub(super) fn authentication_footer(&self, cx: &mut Context<Self>) -> AnyElement {
        let can_continue = self.can_authenticate(cx);
        let unlock = matches!(
            self.auth_step(),
            Intervention::SecurityKeyPin
                | Intervention::Passphrase
                | Intervention::KeyboardInteractive
        );
        if unlock || !self.can_save_connection() || self.auth.save.is_some() {
            let label = if !unlock && self.auth.save == Some(true) && self.can_save_connection() {
                "workspace.label.continueSave"
            } else {
                "common.action.continue"
            };
            return self
                .action("authenticate", label, true)
                .disabled(!can_continue)
                .loading(self.auth.busy)
                .on_click(cx.listener(|this, _, window, cx| this.authenticate(window, cx)))
                .into_any_element();
        }
        let owner = cx.weak_entity();
        let can_save = self
            .auth
            .catalog
            .as_ref()
            .is_some_and(|catalog| catalog.save_target.is_some());
        ButtonGroup::new()
            .controls()
            .button(
                self.action("authenticate", "common.action.continue", true)
                    .disabled(!can_continue)
                    .loading(self.auth.busy)
                    .on_click(cx.listener(|this, _, window, cx| {
                        this.submit_authentication(false, window, cx)
                    })),
            )
            .dropdown(
                super::action_dropdown("authenticate-menu", self.compact_controls())
                    .disabled(!can_continue),
                move |menu, _, _| {
                    let owner = owner.clone();
                    menu.item(
                        MenuItem::localized("workspace.label.continueSave")
                            .disabled(!can_save)
                            .on_click(move |_, window, cx| {
                                let _ = owner.update(cx, |this, cx| {
                                    this.submit_authentication(true, window, cx)
                                });
                            }),
                    )
                },
            )
            .into_any_element()
    }
}

#[cfg(test)]
mod method_tests {
    use super::super::{AuthMode, ConnectionState, Phase};

    #[test]
    fn connection_choices_follow_live_request_in_display_order() {
        use AuthMode::*;
        let mut state = ConnectionState {
            phase: Phase::Authentication,
            ..Default::default()
        };
        let choices = |state: &ConnectionState| {
            AuthMode::choices(state)
                .map(|(mode, _)| mode)
                .collect::<Vec<_>>()
        };
        assert_eq!(choices(&state), [Password, PublicKey]);
        for (offered, expected) in [
            (
                vec!["publickey", "keyboard-interactive", "password"],
                vec![Password, Interactive, PublicKey],
            ),
            (
                vec!["keyboard-interactive", "password"],
                vec![Password, Interactive],
            ),
            (
                vec!["publickey", "keyboard-interactive"],
                vec![Interactive, PublicKey],
            ),
            (vec!["password"], vec![Password]),
            (vec!["publickey"], vec![PublicKey]),
        ] {
            state.credentials = Some((3, offered.into_iter().map(String::from).collect()));
            assert_eq!(choices(&state), expected);
        }
    }
}
