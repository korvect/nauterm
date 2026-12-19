part of 'settings_panel.dart';

Widget _buildSettingsGeneralContent(_SettingsPanelState state) {
  return Scrollbar(
    controller: state._contentScrollController,
    thumbVisibility: true,
    child: ListView(
      key: const ValueKey('settings-general-scroll-view'),
      scrollCacheExtent: const ScrollCacheExtent.viewport(100),
      controller: state._contentScrollController,
      padding: _settingsContentPadding(state.context),
      children: [
        Text(
          state.context.tr(
            'settings.pages.general.title',
            fallback: 'General Settings',
          ),
          style: TextStyle(
            color: _text,
            fontSize: 20,
            height: 1.4,
            fontWeight: NautermFontWeights.semibold,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 3),
        Text(
          state.context.tr(
            'settings.pages.general.description',
            fallback:
                'Manage appearance, window size, and application behavior.',
          ),
          style: TextStyle(
            color: _mutedText,
            fontSize: 12,
            fontWeight: NautermFontWeights.regular,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('general-appearance'),
          icon: Icons.palette_outlined,
          title: state.context.tr(
            'common.label.appearance',
            fallback: 'Appearance',
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _ApplicationThemeSelector(
                  value: state._applicationTheme,
                  onChanged: (value) {
                    state._mutate(() => state._applicationTheme = value);
                    setAppThemeMode(value);
                    state._persistRuntimeSettings();
                  },
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.general.language',
                  title: 'Language',
                  subtitle: 'Choose the language used by {appName}.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-language-select'),
                    label: state.context.tr(
                      'common.label.language',
                      fallback: 'Language',
                    ),
                    showLabel: false,
                    value: state._applicationLanguage.configValue,
                    values: AppLanguage.values
                        .map((language) => language.configValue)
                        .toList(growable: false),
                    format: (value) =>
                        AppLanguage.fromString(value)
                            .displayName(state.context.l10n),
                    onChanged: (value) {
                      final language = AppLanguage.fromString(value);
                      state._mutate(
                        () => state._applicationLanguage = language,
                      );
                      setAppLanguage(language);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.general.hostIcon',
                  title: 'Host Icon',
                  subtitle: 'How to display host icons in the workspace.',
                  trailing: _SettingsSelect(
                    label: 'settings.general.hostIcon.label',
                    showLabel: false,
                    value: hostIconMode.name,
                    values: HostIconMode.values
                        .map((m) => m.name)
                        .toList(growable: false),
                    format: _hostIconModeLabel,
                    localizeOptions: false,
                    onChanged: (value) {
                      final mode = HostIconMode.values.byName(value);
                      state._mutate(() => hostIconMode = mode);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('general-window'),
          icon: Icons.crop_rounded,
          title: state.context.tr('common.label.window', fallback: 'Window'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final widthField = _SettingsRow(
                  localizationKey: 'settings.general.window.width',
                  title: 'Width',
                  subtitle: 'Default window width in pixels.',
                  trailing: _SettingsTextField(
                    controller: state._windowWidthController,
                    onChanged: (value) {
                      state._windowWidth = value;
                      state._windowSizeDirty = true;
                      state._scheduleWindowSizeUpdate();
                    },
                    onSubmitted: (_) => state._applyWindowSizeSettings(),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                );
                final heightField = _SettingsRow(
                  localizationKey: 'settings.general.window.height',
                  title: 'Height',
                  subtitle: 'Default window height in pixels.',
                  trailing: _SettingsTextField(
                    controller: state._windowHeightController,
                    onChanged: (value) {
                      state._windowHeight = value;
                      state._windowSizeDirty = true;
                      state._scheduleWindowSizeUpdate();
                    },
                    onSubmitted: (_) => state._applyWindowSizeSettings(),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                );
                if (constraints.maxWidth < _settingsStackedFieldsBreakpoint) {
                  return Column(
                    children: [widthField, SizedBox(height: 18), heightField],
                  );
                }
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: widthField),
                        SizedBox(width: 16),
                        Expanded(child: heightField),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('general-default-url-handler'),
          icon: LucideIcons.link,
          title: 'Default URL Handler',
          localizationKey: 'settings.general.defaultUrlHandler.title',
          child: const _ConnectionLinkDefaults(),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('general-behavior'),
          icon: Icons.tune_rounded,
          title: state.context.tr(
            'common.label.behavior',
            fallback: 'Behavior',
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.general.confirmOnClose',
                  title: 'Confirm on Close',
                  subtitle:
                      'Ask for confirmation before closing a terminal tab.',
                  trailing: _SettingsSwitch(
                    value: terminalConfirmOnClose,
                    onChanged: (value) {
                      state._mutate(() => terminalConfirmOnClose = value);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.general.workspacePage',
                  title: 'Workspace Page',
                  subtitle:
                      'Show the workspace overview page in the sessions tab.',
                  trailing: _SettingsSwitch(
                    value: state._workspacePageEnabled,
                    onChanged: (value) {
                      state._mutate(() => state._workspacePageEnabled = value);
                      setWorkspacePageEnabled(value);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.general.workspaceRestore',
                  title: 'Restore Workspace on Startup',
                  subtitle: 'Tabs, split panes, connections, and active port forwards.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-workspace-restore-behavior'),
                    label: 'settings.general.workspaceRestore.label',
                    showLabel: false,
                    value: state._workspaceRestoreBehavior.name,
                    values: WorkspaceRestoreBehavior.values
                        .map((behavior) => behavior.name)
                        .toList(growable: false),
                    format: (value) => state.context.tr(
                      'settings.general.workspaceRestore.$value',
                    ),
                    onChanged: (value) {
                      final behavior = WorkspaceRestoreBehavior.fromString(
                        value,
                      );
                      state._mutate(() {
                        state._workspaceRestoreBehavior = behavior;
                        workspaceRestoreBehavior = behavior;
                      });
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _buildSettingsExternalEditorSelect(_SettingsPanelState state) {
  if (state._externalEditors.isEmpty) {
    final status = switch (state._editorCatalogState) {
      _EditorCatalogState.loading => state.context.tr(
        'applications.catalog.loading',
        fallback: 'Loading applications…',
      ),
      _EditorCatalogState.ready => state.context.tr(
        'settings.sftp.externalEditor.noRecommendations',
        fallback: 'No recommended text applications found',
      ),
      _EditorCatalogState.failed => state.context.tr(
        'applications.catalog.error',
        fallback: 'Unable to load applications',
      ),
    };
    return _SettingsRow(
      localizationKey: 'settings.sftp.externalEditor',
      title: 'External Editor',
      subtitle: 'Editor used for configured text file extensions.',
      trailing: Text(
        status,
        textAlign: TextAlign.end,
        style: TextStyle(color: _mutedText, fontSize: 12),
      ),
    );
  }

  return _SettingsRow(
    localizationKey: 'settings.sftp.externalEditor',
    title: 'External Editor',
    subtitle: 'Editor used for configured text file extensions.',
    trailing: _SettingsSelect(
      label: 'settings.sftp.externalEditor.label',
      showLabel: false,
      value:
          state._externalEditors
              .where((entry) => entry.command.id == state._externalEditor?.id)
              .firstOrNull
              ?.command
              .id ??
          state._externalEditors.first.command.id,
      values: state._externalEditors.map((entry) => entry.command.id).toList(),
      leadingBuilder: (id) {
        final iconBytes = state._externalEditors
            .where((entry) => entry.command.id == id)
            .firstOrNull
            ?.iconBytes;
        if (iconBytes == null) {
          return Icon(LucideIcons.appWindow, size: 17, color: _mutedText);
        }
        return Image.memory(
          iconBytes,
          width: 18,
          height: 18,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) =>
              Icon(LucideIcons.appWindow, size: 17, color: _mutedText),
        );
      },
      format: (id) {
        final match = state._externalEditors
            .where((entry) => entry.command.id == id)
            .firstOrNull;
        return match?.name ?? id;
      },
      onChanged: (value) {
        final command = state._externalEditors
            .where((entry) => entry.command.id == value)
            .firstOrNull
            ?.command;
        if (command == null) return;
        state._mutate(() => state._externalEditor = command);
        sftpExternalEditor = command;
        state._persistRuntimeSettings();
      },
    ),
  );
}

Widget _buildSettingsTerminalContent(_SettingsPanelState state) {
  final fontOptions = [...state._monospaceFontFamilies];
  final fontSizeOptions = [
    for (final size in terminalFontSizeOptions)
      size.toStringAsFixed(size == size.roundToDouble() ? 0 : 1),
    if (!terminalFontSizeOptions.contains(double.tryParse(state._fontSize)))
      state._fontSize,
  ];
  final cjkFontOptions = [
    '',
    ...state._systemFontFamilies,
    if (state._cjkFontFamily.isNotEmpty &&
        !state._systemFontFamilies.contains(state._cjkFontFamily))
      state._cjkFontFamily,
  ];

  return Scrollbar(
    controller: state._contentScrollController,
    thumbVisibility: true,
    child: ListView(
      key: const ValueKey('settings-terminal-scroll-view'),
      scrollCacheExtent: const ScrollCacheExtent.viewport(100),
      controller: state._contentScrollController,
      padding: _settingsContentPadding(state.context),
      children: [
        Text(
          tr('settings.pages.terminal.title', fallback: 'Terminal'),
          style: TextStyle(
            color: _text,
            fontSize: 20,
            height: 1.4,
            fontWeight: NautermFontWeights.semibold,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 3),
        Text(
          tr(
            'settings.pages.terminal.description',
            fallback:
                'Configure terminal display and text interaction defaults.',
          ),
          style: TextStyle(
            color: _mutedText,
            fontSize: 12,
            fontWeight: NautermFontWeights.regular,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-theme'),
          icon: Icons.palette_outlined,
          title: 'Theme',
          localizationKey: 'common.label.theme',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: _buildSettingsThemeSection(state),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-font'),
          icon: Icons.text_format,
          title: 'Font',
          localizationKey: 'common.label.font',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final fontField = _SettingsSelect(
                      key: const ValueKey('settings-terminal-font-select'),
                      label: 'common.label.font',
                      semanticsLabel: 'Terminal Font select',
                      value: state._fontFamily,
                      values: fontOptions,
                      filterable: true,
                      allowCustomValue: true,
                      localizeOptions: false,
                      optionPreviewBuilder: (value) =>
                          _fontOptionPreview(value),
                      onChanged: (value) =>
                          state._updateTerminalFont(family: value),
                    );
                    final fontSizeField = _SettingsSelect(
                      key: const ValueKey('settings-terminal-font-size-select'),
                      label: 'settings.label.fontSize',
                      value: state._fontSize,
                      values: fontSizeOptions,
                      onChanged: (value) {
                        final size = double.tryParse(value);
                        if (size != null) {
                          state._updateTerminalFont(size: size);
                        }
                      },
                    );
                    if (constraints.maxWidth <
                        _settingsStackedFieldsBreakpoint) {
                      return Column(
                        children: [
                          fontField,
                          SizedBox(height: 14),
                          fontSizeField,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: fontField),
                        SizedBox(width: 16),
                        Expanded(child: fontSizeField),
                      ],
                    );
                  },
                ),
                SizedBox(height: 18),
                _SettingsFontFaces(
                  font: terminalFontConfig,
                  onFaceChanged: (face) => state._updateTerminalFont(
                    weight: face.weight,
                    style: face.style,
                  ),
                  onBoldFaceChanged: (face) => state._updateTerminalFont(
                    boldWeight: face.weight,
                    boldStyle: face.style,
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.lineHeight',
                  title: 'Line Height',
                  subtitle: 'Multiplier for line spacing.',
                  trailing: _SettingsSelect(
                    label: 'settings.terminal.lineHeight.label',
                    showLabel: false,
                    value: terminalFontConfig.lineHeight.toStringAsFixed(2),
                    values: const [
                      '1.00',
                      '1.10',
                      '1.18',
                      '1.20',
                      '1.30',
                      '1.40',
                      '1.50',
                      '1.60',
                    ],
                    onChanged: (value) {
                      final parsed = double.tryParse(value);
                      if (parsed != null) {
                        state._updateTerminalFont(lineHeight: parsed);
                      }
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.letterSpacing',
                  title: 'Letter Spacing',
                  subtitle: 'Extra space between characters (px).',
                  trailing: _SettingsSelect(
                    label: 'settings.terminal.letterSpacing.label',
                    showLabel: false,
                    value: terminalFontConfig.letterSpacing.toStringAsFixed(1),
                    values: const ['0.0', '0.5', '1.0', '1.5', '2.0'],
                    onChanged: (value) {
                      final parsed = double.tryParse(value);
                      if (parsed != null) {
                        state._updateTerminalFont(letterSpacing: parsed);
                      }
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.cjkFont',
                  title: 'CJK Font',
                  subtitle:
                      'Fallback font for Chinese, Japanese, and Korean text.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-terminal-cjk-font-select'),
                    label: 'settings.terminal.cjkFont.label',
                    showLabel: false,
                    value: state._cjkFontFamily,
                    values: cjkFontOptions,
                    format: (value) => value.isEmpty
                        ? tr(
                            'settings.terminal.cjkFont.auto',
                            fallback: 'Automatic',
                          )
                        : value,
                    localizeOptions: false,
                    optionPreviewBuilder: (value) =>
                        _fontOptionPreview(value, cjk: true),
                    onChanged: state._updateTerminalCjkFont,
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.ligatures',
                  title: 'Ligatures',
                  subtitle: 'Enable font ligatures (e.g. -> => !=).',
                  trailing: _SettingsSwitch(
                    value: terminalFontConfig.enableLigatures,
                    onChanged: (value) {
                      state._updateTerminalFont(enableLigatures: value);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-cursor'),
          icon: Icons.text_fields_rounded,
          title: 'Cursor',
          localizationKey: 'common.label.cursor',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.cursorShape',
                  title: 'Shape',
                  subtitle: 'Cursor appearance in the terminal.',
                  trailing: _SettingsSelect(
                    key: const ValueKey(
                      'settings-terminal-cursor-shape-select',
                    ),
                    label: 'settings.terminal.cursorShape.label',
                    showLabel: false,
                    value: terminalCursorShape.name,
                    values: TerminalCursorShape.values
                        .map((s) => s.name)
                        .toList(growable: false),
                    format: _cursorShapeLabel,
                    localizeOptions: false,
                    onChanged: (value) {
                      final shape = TerminalCursorShape.values.firstWhere(
                        (s) => s.name == value,
                        orElse: () => TerminalCursorShape.block,
                      );
                      state._mutate(() => terminalCursorShape = shape);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.cursorBlink',
                  title: 'Blink',
                  subtitle: 'Cursor blinks at regular intervals.',
                  trailing: _SettingsSwitch(
                    value: terminalCursorBlink,
                    onChanged: (value) {
                      state._mutate(() => terminalCursorBlink = value);
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-layout'),
          icon: Icons.aspect_ratio_rounded,
          title: 'Layout',
          localizationKey: 'common.label.layout',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.padding',
                  title: 'Padding',
                  subtitle: 'Inner spacing around terminal content. Enter 1 to 4 comma-separated values.',
                  trailing: _TerminalPaddingControl(
                    padding: state._terminalPadding,
                    onChanged: (value) {
                      state._mutate(() => state._terminalPadding = value);
                      terminalPadding = value;
                      terminalPaddingNotifier.value++;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.scrollbar',
                  title: 'Scrollbar',
                  subtitle:
                      'Show a scrollbar when scrollback history is available.',
                  trailing: _SettingsSwitch(
                    value: state._scrollbarEnabled,
                    onChanged: (value) {
                      state._mutate(() => state._scrollbarEnabled = value);
                      terminalScrollbarEnabled = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.composer',
                  title: 'Composer',
                  subtitle: 'Show the command input bar by default in new terminal panes.',
                  trailing: _SettingsSwitch(
                    value: state._composerEnabled,
                    onChanged: (value) {
                      state._mutate(() => state._composerEnabled = value);
                      terminalComposerEnabled = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-session'),
          icon: Icons.terminal_rounded,
          localizationKey: 'settings.terminal.session.title',
          title: 'Session',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.shell',
                  title: 'Shell',
                  subtitle: 'Shell used for new local terminal sessions.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-terminal-shell-select'),
                    label: 'Shell',
                    showLabel: false,
                    value: state._shellPath,
                    values: ['', ...state._selectableShellPaths],
                    format: _shellPathLabel,
                    onChanged: (value) {
                      state._mutate(() => state._shellPath = value);
                      terminalShellPath = value.isEmpty ? null : value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.emulator',
                  title: 'Emulation Engine',
                  subtitle: 'Selects the emulation engine used by new terminal sessions.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-terminal-emulator-select'),
                    label: 'settings.terminal.emulator.label',
                    showLabel: false,
                    value: state._emulatorBackend.name,
                    values: TerminalEmulatorBackend.values
                        .map((backend) => backend.name)
                        .toList(growable: false),
                    format: (value) => switch (value) {
                      'ghostty' => 'Ghostty',
                      _ => 'Alacritty',
                    },
                    onChanged: (value) {
                      final backend = TerminalEmulatorBackend.fromString(value);
                      state._mutate(() => state._emulatorBackend = backend);
                      terminalEmulatorBackend = backend;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.emulation',
                  title: 'Emulation Type',
                  subtitle: 'Set the TERM value for new terminal sessions.',
                  trailing: _SettingsSelect(
                    label: 'settings.terminal.emulation.label',
                    showLabel: false,
                    value: state._emulationType.term,
                    values: TerminalType.values
                        .map((t) => t.term)
                        .toList(growable: false),
                    onChanged: (value) {
                      final type = TerminalType.values.firstWhere(
                        (t) => t.term == value,
                        orElse: () => TerminalType.xterm256Color,
                      );
                      state._mutate(() => state._emulationType = type);
                      terminalEmulationType = type;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.scrollback',
                  title: 'Scrollback Lines',
                  subtitle: 'Maximum number of lines kept in the scroll buffer. Set to 0 to disable scrollback.',
                  trailing: _SettingsTextField(
                    controller: state._scrollbackLinesController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed != null &&
                          parsed >= 0 &&
                          parsed <= 0xffffffff) {
                        state._scrollbackLines = parsed.toString();
                        terminalScrollbackLines = parsed;
                        state._persistRuntimeSettings();
                      }
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.sshPrediction',
                  title: 'SSH Local Predictive Echo',
                  subtitle: 'Shows safe local input predictions on high-latency SSH connections.',
                  trailing: _SettingsSelect(
                    key: const ValueKey(
                      'settings-terminal-ssh-prediction-select',
                    ),
                    label: 'settings.terminal.sshPrediction.label',
                    showLabel: false,
                    value: terminalSshPredictionMode.name,
                    values: TerminalSshPredictionMode.values
                        .map((mode) => mode.name)
                        .toList(growable: false),
                    format: (value) => switch (value) {
                      'always' => state.context.tr(
                        'settings.terminal.sshPrediction.always',
                        fallback: 'Always',
                      ),
                      'never' => state.context.tr(
                        'settings.terminal.sshPrediction.never',
                        fallback: 'Off',
                      ),
                      _ => state.context.tr(
                        'settings.terminal.sshPrediction.adaptive',
                        fallback: 'Adaptive',
                      ),
                    },
                    onChanged: (value) {
                      terminalSshPredictionMode =
                          TerminalSshPredictionMode.fromString(value);
                      state._mutate(() {});
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.sshKeepalive',
                  title: 'SSH Keepalive Interval',
                  subtitle: 'Seconds between SSH protocol keepalive packets. Set to 0 to disable.',
                  trailing: _SettingsTextField(
                    controller: state._sshKeepaliveIntervalSecondsController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed != null &&
                          parsed >= 0 &&
                          parsed <= maxSshKeepaliveIntervalSeconds) {
                        state._sshKeepaliveIntervalSeconds = parsed.toString();
                        terminalSshKeepaliveIntervalSeconds = parsed;
                        state._persistRuntimeSettings();
                      }
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.multipleTabs',
                  title: 'Multiple Tabs',
                  subtitle:
                      'Allow multiple terminal sessions in the same pane.',
                  trailing: _SettingsSwitch(
                    value: state._multiTabEnabled,
                    onChanged: (value) {
                      state._mutate(() => state._multiTabEnabled = value);
                      terminalMultiTabEnabled = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-input'),
          icon: Icons.input_rounded,
          localizationKey: 'settings.terminal.input.title',
          title: 'Input',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.input.reportMouseEvents',
                  title: 'Report Mouse Events',
                  subtitle: 'Send mouse input to terminal applications that request it.',
                  trailing: _SettingsSwitch(
                    value: state._reportMouseEvents,
                    onChanged: (value) {
                      state._updateKeyboardSettings(
                        terminalKeyboardConfig.copyWith(
                          reportMouseEvents: value,
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey:
                      'settings.terminal.input.navigationKeysScroll',
                  title: 'Scroll with Navigation Keys',
                  subtitle: 'Use Page Up/Down and Home/End to scroll terminal history.',
                  trailing: _SettingsSwitch(
                    value: state._navigationKeysScrollOutsideInteractiveApps,
                    onChanged: (value) {
                      state._updateKeyboardSettings(
                        terminalKeyboardConfig.copyWith(
                          navigationKeysScrollOutsideInteractiveApps: value,
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey:
                      'settings.terminal.pointer.commandClickOpensTarget',
                  labelLocalizationKey: Platform.isMacOS ? null : 'settings.terminal.pointer.controlClickOpensTarget.label',
                  title: Platform.isMacOS
                      ? 'Command-Click Opens Links and Files'
                      : 'Ctrl-Click Opens Links and Files',
                  subtitle: 'Open the recognized link or file in the default application.',
                  trailing: _SettingsSwitch(
                    value: terminalPointerConfig.commandClickOpensFilenameOrUrl,
                    onChanged: (value) {
                      state._mutate(
                        () => terminalPointerConfig = terminalPointerConfig
                            .copyWith(commandClickOpensFilenameOrUrl: value),
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey:
                      'settings.terminal.pointer.optionClickMovesCursor',
                  labelLocalizationKey: Platform.isMacOS
                      ? null
                      : 'settings.terminal.pointer.altClickMovesCursor.label',
                  title: Platform.isMacOS
                      ? 'Option-Click Moves Cursor'
                      : 'Alt-Click Moves Cursor',
                  subtitle: 'Move the input cursor to the clicked position in the shell prompt.',
                  trailing: _SettingsSwitch(
                    value: terminalPointerConfig.optionClickMovesCursor,
                    onChanged: (value) {
                      state._mutate(
                        () => terminalPointerConfig = terminalPointerConfig
                            .copyWith(optionClickMovesCursor: value),
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-selection'),
          icon: Icons.content_copy_rounded,
          localizationKey: 'settings.terminal.selection.title',
          title: 'Selection',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.copyOnSelect',
                  title: 'Copy on Select',
                  subtitle:
                      'Automatically copy selected text to the clipboard.',
                  trailing: _SettingsSwitch(
                    value: state._copyOnSelect,
                    onChanged: (value) {
                      state._mutate(() => state._copyOnSelect = value);
                      terminalCopyOnSelect = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey:
                      'settings.terminal.selectCommandBlockOnClick',
                  title: 'Select Command Block on Click',
                  subtitle:
                      'Click a command or its output to select the block.',
                  trailing: _SettingsSwitch(
                    key: const ValueKey(
                      'settings-terminal-select-command-block-on-click-switch',
                    ),
                    value: state._selectCommandBlockOnClick,
                    onChanged: (value) {
                      state._mutate(
                        () => state._selectCommandBlockOnClick = value,
                      );
                      terminalSelectCommandBlockOnClick = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.wordBoundaries',
                  title: 'Word Selection Boundaries',
                  subtitle: r'Characters that separate words on double-click. Use \t for Tab and \\ for a backslash.',
                  trailing: _SettingsTextField(
                    key: const ValueKey('settings-terminal-word-boundaries'),
                    controller: state._wordBoundariesController,
                    onChanged: (value) {
                      terminalWordBoundaries = parseTerminalWordBoundaries(
                        value,
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-bell'),
          icon: Icons.notifications_none_rounded,
          localizationKey: 'settings.terminal.bell.title',
          title: 'Bell',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.bell.sound',
                  title: 'Sound',
                  subtitle:
                      'Play the system alert sound when a bell is received.',
                  trailing: _SettingsSwitch(
                    value: terminalBellConfig.sound,
                    onChanged: (value) {
                      state._mutate(
                        () => terminalBellConfig = terminalBellConfig.copyWith(
                          sound: value,
                        ),
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.bell.visual',
                  title: 'Visual Bell',
                  subtitle:
                      'Briefly flash the terminal when a bell is received.',
                  trailing: _SettingsSwitch(
                    value: terminalBellConfig.visual,
                    onChanged: (value) {
                      state._mutate(
                        () => terminalBellConfig = terminalBellConfig.copyWith(
                          visual: value,
                        ),
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.bell.tabIndicator',
                  title: 'Show Bell in Tab',
                  subtitle:
                      'Keep a bell marker on background tabs until selected.',
                  trailing: _SettingsSwitch(
                    value: terminalBellConfig.tabIndicator,
                    onChanged: (value) {
                      state._mutate(
                        () => terminalBellConfig = terminalBellConfig.copyWith(
                          tabIndicator: value,
                        ),
                      );
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('terminal-recording'),
          icon: Icons.history_rounded,
          localizationKey: 'settings.terminal.recording.title',
          title: 'History & Storage',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.terminal.recording.history',
                  title: 'Terminal History',
                  subtitle: 'Save connection history on this device.',
                  trailing: _SettingsSwitch(
                    value: terminalRecordingConfig.enabled,
                    onChanged: (value) {
                      state._mutate(() {
                        terminalRecordingConfig = terminalRecordingConfig
                            .copyWith(enabled: value);
                      });
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.recording.rawOutput',
                  title: 'Record Terminal Sessions',
                  subtitle:
                      'Encrypt and save terminal output for later replay.',
                  trailing: _SettingsSwitch(
                    key: const ValueKey('settings-terminal-raw-output-switch'),
                    value: terminalRecordingConfig.captureEnabled,
                    onChanged: state._setRawTerminalCaptureEnabled,
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.recording.retention',
                  title: 'Retention Period',
                  subtitle: 'Delete completed sessions after this many days.',
                  trailing: _SettingsSelect(
                    key: const ValueKey(
                      'settings-terminal-retention-days-select',
                    ),
                    label: 'settings.terminal.recording.retention.label',
                    showLabel: false,
                    value: terminalRecordingConfig.retentionDays.toString(),
                    values: const ['7', '30', '90', '180', '365'],
                    format: (value) =>
                        tr('common.duration.days', args: {'count': value}),
                    localizeOptions: false,
                    onChanged: (value) {
                      state._mutate(() {
                        terminalRecordingConfig = terminalRecordingConfig
                            .copyWith(retentionDays: int.parse(value));
                      });
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.recording.sessionLimit',
                  title: 'Per-session Limit',
                  subtitle: 'Keep the latest output when a session exceeds this size.',
                  trailing: _SettingsSelect(
                    key: const ValueKey(
                      'settings-terminal-session-limit-select',
                    ),
                    label: 'settings.terminal.recording.sessionLimit.label',
                    showLabel: false,
                    value:
                        '${terminalRecordingConfig.maxSessionBytes ~/ mebibyte}',
                    values: const ['25', '50', '100', '250', '500'],
                    format: (value) =>
                        formatByteSize(int.parse(value) * mebibyte),
                    localizeOptions: false,
                    onChanged: (value) {
                      state._mutate(() {
                        terminalRecordingConfig = terminalRecordingConfig
                            .copyWith(
                              maxSessionBytes: int.parse(value) * mebibyte,
                            );
                      });
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.terminal.recording.storageLimit',
                  title: 'Total Storage Limit',
                  subtitle: 'Delete the oldest completed sessions when storage is full.',
                  trailing: _SettingsSelect(
                    key: const ValueKey('settings-terminal-total-limit-select'),
                    label: 'settings.terminal.recording.storageLimit.label',
                    showLabel: false,
                    value:
                        '${terminalRecordingConfig.maxTotalBytes ~/ gibibyte}',
                    values: const ['1', '2', '5', '10', '20'],
                    format: (value) =>
                        formatByteSize(int.parse(value) * gibibyte),
                    localizeOptions: false,
                    onChanged: (value) {
                      state._mutate(() {
                        terminalRecordingConfig = terminalRecordingConfig
                            .copyWith(
                              maxTotalBytes: int.parse(value) * gibibyte,
                            );
                      });
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _TerminalRecordingLocation(
                    directory: NautermPaths.resolve().terminalLogsDirectory,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _TerminalRecordingLocation extends StatelessWidget {
  const _TerminalRecordingLocation({required this.directory});

  final Directory directory;

  Future<void> _open(BuildContext context) async {
    try {
      final override = settingsDirectoryOpenerOverride;
      if (override != null) {
        await override(directory);
        return;
      }
      await directory.create(recursive: true);
      if (Platform.isMacOS) {
        await Process.start('open', [
          directory.path,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isWindows) {
        await Process.start('explorer.exe', [
          directory.path,
        ], mode: ProcessStartMode.detached);
      } else {
        await Process.start('xdg-open', [
          directory.path,
        ], mode: ProcessStartMode.detached);
      }
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'settings.terminal.recording.location.openError',
              fallback: 'Unable to open location.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          tr(
            'settings.terminal.recording.location.label',
            fallback: 'Location',
          ),
          style: TextStyle(color: _mutedText, fontSize: 12),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Tooltip(
            message: tr(
              'settings.terminal.recording.location.open',
              fallback: 'Open location',
            ),
            child: TextButton.icon(
              key: const ValueKey('settings-terminal-recording-location'),
              onPressed: () => unawaited(_open(context)),
              icon: const Icon(Icons.folder_open_rounded, size: 15),
              label: Text(
                directory.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: TextButton.styleFrom(
                foregroundColor: _primary,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Widget? _fontOptionPreview(String family, {bool cjk = false}) {
  if (family.isEmpty) return null;
  return SizedBox(
    width: 64,
    child: ClipRect(
      child: Text(
        cjk ? '汉字 Aa' : 'Aa 0123',
        key: ValueKey('settings-font-option-preview:$family'),
        maxLines: 1,
        overflow: TextOverflow.clip,
        textAlign: TextAlign.right,
        style: TextStyle(
          color: _mutedText,
          fontSize: 13,
          height: 1,
          fontFamily: family,
          fontWeight: FontWeight.w400,
        ),
      ),
    ),
  );
}

Widget _buildSettingsSftpContent(_SettingsPanelState state) {
  return Scrollbar(
    controller: state._contentScrollController,
    thumbVisibility: true,
    child: ListView(
      scrollCacheExtent: const ScrollCacheExtent.viewport(100),
      controller: state._contentScrollController,
      padding: _settingsContentPadding(state.context),
      children: [
        Text(
          tr('settings.pages.sftp.title', fallback: 'SFTP'),
          style: TextStyle(
            color: _text,
            fontSize: 20,
            height: 1.4,
            fontWeight: NautermFontWeights.semibold,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 3),
        Text(
          tr(
            'settings.pages.sftp.description',
            fallback: 'Configure file transfer and editor behavior.',
          ),
          style: TextStyle(
            color: _mutedText,
            fontSize: 12,
            fontWeight: NautermFontWeights.regular,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('sftp-workspace'),
          icon: Icons.tab_rounded,
          title: 'Workspace',
          localizationKey: 'common.label.workspace',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: _SettingsRow(
              localizationKey: 'settings.sftp.workspaceTab',
              title: 'SFTP Tab',
              subtitle: 'Show the dedicated SFTP tab in the workspace bar.',
              trailing: _SettingsSwitch(
                value: state._sftpTabEnabled,
                onChanged: (value) {
                  state._mutate(() => state._sftpTabEnabled = value);
                  setSftpTabEnabled(value);
                  state._persistRuntimeSettings();
                },
              ),
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('sftp-editors'),
          icon: Icons.cloud_sync_rounded,
          title: 'Editors',
          localizationKey: 'common.label.editors',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.sftp.sshEditor',
                  title: 'SSH Editor',
                  subtitle:
                      'Terminal editor for remote files (e.g. vim, nano).',
                  trailing: _SettingsTextField(
                    key: const ValueKey('settings-sftp-ssh-editor-input'),
                    controller: state._sshEditorController,
                    onChanged: (value) {
                      sftpSshEditor = value.trim();
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _buildSettingsExternalEditorSelect(state),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.sftp.textExtensions',
                  title: 'Text File Extensions',
                  subtitle:
                      'Extensions that show the configured external editor.',
                  trailing: _SettingsTextField(
                    controller: state._sftpTextFileExtensionsController,
                    hint: 'txt, md, json, yaml, sh, py',
                    onChanged: (_) {},
                    onFocusLost: (value) {
                      final extensions = parseSftpTextFileExtensions(value);
                      state._sftpTextFileExtensions = extensions;
                      sftpTextFileExtensions = extensions;
                      state._sftpTextFileExtensionsController.text = extensions
                          .join(', ');
                      state._persistRuntimeSettings();
                      if (state.widget.detectExternalEditors) {
                        unawaited(state._detectEditors());
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('sftp-transfers'),
          icon: Icons.swap_vert_circle_outlined,
          title: 'Transfers',
          localizationKey: 'settings.sftp.transfers.label',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.sftp.concurrentTasks',
                  title: 'Concurrent Tasks',
                  subtitle: 'Maximum number of SFTP tasks running at once.',
                  trailing: _SettingsSelect(
                    label: 'settings.sftp.concurrentTasks.label',
                    showLabel: false,
                    localizeOptions: false,
                    value: state._sftpConcurrentTasks.toString(),
                    values: const ['1', '2', '3', '4', '5', '6', '7', '8'],
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed == null) return;
                      state._mutate(() => state._sftpConcurrentTasks = parsed);
                      sftpConcurrentTasks = parsed;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.sftp.transferConcurrency',
                  title: 'Transfer Concurrency',
                  subtitle: 'Maximum parallel SFTP requests or files within each transfer task.',
                  trailing: _SettingsSelect(
                    label: 'settings.sftp.transferConcurrency.label',
                    showLabel: false,
                    localizeOptions: false,
                    value: state._sftpTransferThreads.toString(),
                    values: const ['1', '2', '4', '8', '16', '32'],
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed == null) return;
                      state._mutate(() => state._sftpTransferThreads = parsed);
                      sftpTransferThreads = parsed;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('sftp-files'),
          icon: Icons.folder_outlined,
          title: 'Files',
          localizationKey: 'common.label.files',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.sftp.defaultDirectory',
                  title: 'Initial Local Directory',
                  subtitle: 'Initial local directory when opening SFTP.',
                  trailing: _SettingsTextField(
                    controller: state._sftpDownloadDirController,
                    hint: defaultSftpLocalDirectory(),
                    onChanged: (value) {
                      state._sftpDefaultDownloadDir = value.trim();
                      sftpDefaultDownloadDir =
                          state._sftpDefaultDownloadDir.isNotEmpty
                          ? state._sftpDefaultDownloadDir
                          : null;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.sftp.showHiddenFiles',
                  title: 'Show Hidden Files',
                  subtitle: 'Display dotfiles by default in file listings.',
                  trailing: _SettingsSwitch(
                    value: state._sftpShowHiddenFiles,
                    onChanged: (value) {
                      state._mutate(() => state._sftpShowHiddenFiles = value);
                      sftpShowHiddenFiles = value;
                      state._persistRuntimeSettings();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _buildSettingsShortcutsContent(_SettingsPanelState state) {
  return Scrollbar(
    controller: state._contentScrollController,
    thumbVisibility: true,
    child: ListView(
      scrollCacheExtent: const ScrollCacheExtent.viewport(100),
      controller: state._contentScrollController,
      padding: _settingsContentPadding(state.context),
      children: [
        Text(
          tr('settings.pages.shortcuts.title', fallback: 'Shortcuts'),
          style: TextStyle(
            color: _text,
            fontSize: 20,
            height: 1.4,
            fontWeight: NautermFontWeights.semibold,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 3),
        Text(
          tr(
            'settings.pages.shortcuts.description',
            fallback:
                'Customize keyboard shortcuts for the workspace and terminal.',
          ),
          style: TextStyle(
            color: _mutedText,
            fontSize: 12,
            fontWeight: NautermFontWeights.regular,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('shortcuts-keyboard'),
          icon: Icons.keyboard_command_key_rounded,
          title: 'Keyboard Behavior',
          localizationKey: 'settings.label.keyboardBehavior',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  title: state.context.tr(
                    defaultTargetPlatform == TargetPlatform.macOS
                        ? 'settings.shortcuts.optionAsMeta.label'
                        : 'settings.shortcuts.altAsMeta.label',
                  ),
                  subtitle: state.context.tr(
                    'settings.shortcuts.optionAsMeta.description',
                  ),
                  trailing: _SettingsSwitch(
                    value: state._useOptionAsMetaKey,
                    onChanged: (value) {
                      state._updateKeyboardSettings(
                        terminalKeyboardConfig.copyWith(
                          useOptionAsMetaKey: value,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('shortcuts-bindings'),
          icon: Icons.keyboard_rounded,
          title: 'Key Bindings',
          localizationKey: 'settings.label.keyBindings',
          trailing: _ShortcutResetAllButton(
            onPressed: () =>
                state._updateShortcutSettings(const TerminalShortcutConfig()),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: _ShortcutBindingsTable(
              config: state._shortcutConfig,
              onChanged: state._updateShortcutSettings,
            ),
          ),
        ),
      ],
    ),
  );
}

Widget _buildSettingsAiContent(_SettingsPanelState state) {
  return Scrollbar(
    controller: state._contentScrollController,
    thumbVisibility: true,
    child: ListView(
      scrollCacheExtent: const ScrollCacheExtent.viewport(100),
      controller: state._contentScrollController,
      padding: _settingsContentPadding(state.context),
      children: [
        Text(
          tr(
            'settings.pages.ai.title',
            fallback: 'AI Assistant (Alpha Preview)',
          ),
          style: TextStyle(
            color: _text,
            fontSize: 20,
            height: 1.4,
            fontWeight: NautermFontWeights.semibold,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 3),
        Text(
          tr(
            'settings.pages.ai.description',
            fallback: 'Configure AI providers, terminal context and tool permissions.',
          ),
          style: TextStyle(
            color: _mutedText,
            fontSize: 12,
            fontWeight: NautermFontWeights.regular,
            letterSpacing: 0,
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('ai-providers'),
          icon: LucideIcons.sparkles,
          title: 'Providers',
          localizationKey: 'common.label.providers',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: _AiProvidersEditor(
              providers: state._aiProviders,
              providersLoading: state._aiProvidersLoading,
              onProviderSelected: state._selectAiProvider,
              onProviderAdded: state._addAiProvider,
              onProviderDeleted: (index) =>
                  unawaited(state._deleteAiProvider(index)),
              onProviderSetActive: state._setActiveAiProvider,
              onPresetsRefresh: state._refreshAiPresets,
              presetsRefreshing: state._aiPresetsRefreshing,
              presetsStatus: state._aiPresetsStatus,
              error: state._aiProvidersError,
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('ai-context'),
          icon: LucideIcons.squareTerminal,
          title: 'Terminal Context',
          localizationKey: 'settings.label.terminalContext',
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: _settingsContentMaxWidth,
            ),
            child: Column(
              children: [
                _SettingsRow(
                  localizationKey: 'settings.ai.terminalSelection',
                  title: 'Terminal Selection',
                  subtitle: 'Include selected terminal text in AI Assistant.',
                  trailing: _SettingsSwitch(
                    value: state._includeTerminalSelection,
                    onChanged: (value) {
                      state._mutate(
                        () => state._includeTerminalSelection = value,
                      );
                      state._updateAiSettings(
                        aiAssistantConfig.copyWith(
                          includeTerminalSelection: value,
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: 18),
                _SettingsRow(
                  localizationKey: 'settings.ai.recentOutput',
                  title: 'Recent Output',
                  subtitle: 'Include recent output from the active terminal.',
                  trailing: _SettingsSwitch(
                    value: state._includeRecentTerminalOutput,
                    onChanged: (value) {
                      state._mutate(
                        () => state._includeRecentTerminalOutput = value,
                      );
                      state._updateAiSettings(
                        aiAssistantConfig.copyWith(
                          includeRecentTerminalOutput: value,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 30),
        _SettingsSection(
          key: state._settingsSectionKey('ai-permissions'),
          icon: LucideIcons.shield,
          title: 'Tool Permissions',
          localizationKey: 'ai.permissions.title',
          child: _SettingsRow(
            localizationKey: 'ai.permissions.default',
            title: 'Default mode',
            subtitle: state.context.tr('ai.permissions.default.description'),
            trailing: _SettingsSelect(
              key: const ValueKey('ai-tool-permissions'),
              label: state.context.tr('ai.permissions.default.label'),
              showLabel: false,
              value: aiAssistantConfig.toolPermissions.name,
              values: [for (final mode in AiToolPermissions.values) mode.name],
              format: (value) =>
                  state.context.tr(AiToolPermissions.fromJson(value).labelKey),
              onChanged: (value) {
                state._mutate(
                  () => state._updateAiSettings(
                    aiAssistantConfig.copyWith(
                      toolPermissions: AiToolPermissions.fromJson(value),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}

class _SettingsFontFaces extends StatefulWidget {
  const _SettingsFontFaces({
    required this.font,
    required this.onFaceChanged,
    required this.onBoldFaceChanged,
  });

  final TerminalFontConfig font;
  final ValueChanged<TerminalFontFace> onFaceChanged;
  final ValueChanged<TerminalFontFace> onBoldFaceChanged;

  @override
  State<_SettingsFontFaces> createState() => _SettingsFontFacesState();
}

class _SettingsFontFacesState extends State<_SettingsFontFaces> {
  late Future<List<TerminalFontFace>> _faces = _loadFaces();

  Future<List<TerminalFontFace>> _loadFaces() =>
      (settingsFontFacesLoaderOverride ?? listTerminalFontFaces)(
        widget.font.resolvedFamily(),
      );

  @override
  void didUpdateWidget(covariant _SettingsFontFaces oldWidget) {
    super.didUpdateWidget(oldWidget);
    final family = widget.font.resolvedFamily();
    if (family != oldWidget.font.resolvedFamily()) {
      _faces = _loadFaces();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<TerminalFontFace>>(
      future: _faces,
      builder: (context, snapshot) {
        final faces = <String, TerminalFontFace>{
          if (snapshot.connectionState == ConnectionState.done)
            for (final face in snapshot.data ?? <TerminalFontFace>[])
              face.id: face,
        };

        Widget select({
          required String key,
          required String label,
          required int weight,
          required TerminalFontFaceStyle style,
          required ValueChanged<TerminalFontFace> onChanged,
        }) {
          return _SettingsSelect(
            key: ValueKey(key),
            label: label,
            showLabel: false,
            value: '$weight:${style.name}',
            values: faces.keys.toList(growable: false),
            localizeOptions: false,
            format: (id) =>
                faces[id]?.name ??
                tr(
                  'settings.terminal.fontFace.unavailable',
                  fallback: 'Unavailable',
                ),
            optionTextStyle: (id, base) {
              final face = faces[id];
              return face == null
                  ? base
                  : base.copyWith(
                      fontFamily: widget.font.resolvedFamily(),
                      fontWeight: FontWeight(face.weight),
                      fontStyle: face.style.fontStyle,
                    );
            },
            onChanged: (id) => onChanged(faces[id]!),
          );
        }

        return Column(
          children: [
            _SettingsRow(
              localizationKey: 'settings.terminal.fontFace',
              title: 'Font Face',
              subtitle: 'Font face for normal text.',
              trailing: select(
                key: 'settings-terminal-face-select',
                label: 'settings.terminal.fontFace.label',
                weight: widget.font.weight,
                style: widget.font.style,
                onChanged: widget.onFaceChanged,
              ),
            ),
            SizedBox(height: 18),
            _SettingsRow(
              localizationKey: 'settings.terminal.boldFontFace',
              title: 'Bold Font Face',
              subtitle: 'Font face for bold text.',
              trailing: select(
                key: 'settings-terminal-bold-face-select',
                label: 'settings.terminal.boldFontFace.label',
                weight: widget.font.boldWeight,
                style: widget.font.boldStyle,
                onChanged: widget.onBoldFaceChanged,
              ),
            ),
          ],
        );
      },
    );
  }
}

String _cursorShapeLabel(String value) {
  final fallback = switch (value) {
    'block' => 'Block',
    'underline' => 'Underline',
    'beam' => 'Beam',
    'hollowBlock' => 'Hollow Block',
    _ => value,
  };
  return tr('settings.terminal.cursor.shape.$value', fallback: fallback);
}

String _shellPathLabel(String value) {
  if (value.isEmpty) {
    final path = systemDefaultShellPath();
    if (path == null) return 'System Default';
    return 'System Default — ${shellDisplayNameWithVersion(path)} ($path)';
  }
  return '${shellDisplayNameWithVersion(value)} — $value';
}

String _normalizedSettingsShellPath(String? value) {
  final path = value?.trim() ?? '';
  return path == systemDefaultShellPath() ? '' : path;
}

String _hostIconModeLabel(String value) {
  return switch (value) {
    'defaultIcon' => tr('common.label.default'),
    'osBadge' => tr('settings.general.hostIcon.mode.osBadge'),
    'osIcon' => tr('settings.general.hostIcon.mode.osIcon'),
    _ => value,
  };
}
