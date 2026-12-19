// ignore_for_file: invalid_use_of_internal_member, implementation_imports

import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui'
    show BoxHeightStyle, BoxWidthStyle, ViewFocusEvent, ViewFocusState;

import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../ai/ai_config.dart';
import '../ai/ai_preset_store.dart';
import '../ai/ai_provider_preset.dart';
import '../app/nauterm_byte_size.dart';
import '../app/nauterm_localizations.dart';
import '../app/nauterm_log.dart';
import '../app/nauterm_theme.dart';
import '../data/ai_provider_store.dart';
import '../data/nauterm_config_store.dart';
import '../data/nauterm_config.dart';
import '../data/nauterm_data_store.dart';
import '../data/nauterm_paths.dart';
import '../data/terminal_theme_store.dart';
import '../terminal/terminal_config.dart';
import '../terminal/terminal_ffi.dart' show listTerminalFontFaces;
import '../terminal/external_editor_catalog.dart';
import '../terminal/terminal_models.dart';
import '../terminal/system_font_catalog.dart';
import '../terminal/system_shells.dart';
import '../terminal/terminal_theme.dart';
import '../ui/nauterm_overlay.dart';
import '../ui/nauterm_typography.dart';
import '../ui/terminal_theme_preview.dart';
import '../update/desktop_update.dart';
import '../update/macos_sparkle_updater.dart';
import '../app/window_config.dart';
import '../window/native_windowing.dart';
import '../window/connection_uri_channel.dart';
import 'github_device_flow.dart';
import 'cloud_oauth.dart';

part 'settings_panel_pages.dart';
part 'settings_panel_controls.dart';
part 'settings_panel_theme.dart';
part 'settings_panel_shortcuts.dart';
part 'settings_panel_ai.dart';
part 'settings_panel_sync.dart';
part 'settings_panel_cloud_sync.dart';
part 'settings_panel_update.dart';
part 'settings_panel_connection_links.dart';

final ValueNotifier<int> nautermDatabaseBulkChangeRevision = ValueNotifier(0);
final ValueNotifier<int> nautermSyncPreferencesRevision = ValueNotifier(0);
final ValueNotifier<int> nautermSyncStatusRevision = ValueNotifier(0);

@visibleForTesting
Future<void> Function(Directory directory)? settingsDirectoryOpenerOverride;

@visibleForTesting
Future<void> Function(NautermRuntimeSettings settings)?
settingsRuntimeSettingsSaverOverride;

@visibleForTesting
Future<List<TerminalFontFace>> Function(String family)?
settingsFontFacesLoaderOverride;

void notifyNautermDatabaseBulkChange() {
  nautermDatabaseBulkChangeRevision.value++;
}

void notifyNautermSyncPreferencesChanged() {
  nautermSyncPreferencesRevision.value++;
}

void notifyNautermSyncCompleted() {
  _cachedGithubSyncDatabasePath = null;
  _cachedGithubSyncSettings = null;
  nautermSyncStatusRevision.value++;
}

bool get _settingsDark {
  return switch (appThemeMode) {
    AppThemeMode.dark => true,
    AppThemeMode.light => false,
    AppThemeMode.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
  };
}

Color get _primary =>
    _settingsDark ? NautermPalette.dark.primary : const Color(0xff2563eb);
Color get _secondary =>
    _settingsDark ? NautermPalette.dark.secondary : const Color(0xff10b981);
Color get _surface =>
    _settingsDark ? NautermPalette.dark.surface : Colors.white;
Color get _surfaceContainer => _settingsDark
    ? NautermPalette.dark.surfaceContainer
    : const Color(0xfff9fafb);
Color get _text =>
    _settingsDark ? NautermPalette.dark.text : const Color(0xff111827);
Color get _mutedText =>
    _settingsDark ? NautermPalette.dark.mutedText : const Color(0xff4b5563);
Color get _faintText =>
    _settingsDark ? NautermPalette.dark.faintText : const Color(0xff9ca3af);
Color get _softOutline =>
    _settingsDark ? NautermPalette.dark.outline : const Color(0xffe5e7eb);
Color get _settingsFieldHover =>
    _settingsDark ? const Color(0xff3a3a3a) : const Color(0xfff8fafc);
const double _settingsSelectHeight = 34;
const double _settingsFieldFontSize = NautermFontSizes.body;
const double _settingsFieldTextHeight = 18;
const int _settingsSelectMaximumVisibleRows = 6;
const double _settingsCompactSidebarBreakpoint = 720;
const double _settingsSidebarWidth = 200;
const double _settingsCompactSidebarWidth = 68;
const double _settingsStackedRowBreakpoint = 480;
const double _settingsStackedFieldsBreakpoint = 520;
const double _settingsContentMaxWidth = 1000;
const EdgeInsets _settingsSelectPadding = EdgeInsets.only(left: 10, right: 8);
const EdgeInsets _settingsInputPadding = EdgeInsets.symmetric(horizontal: 10);

BoxDecoration _settingsFieldDecoration({
  required bool focused,
  required bool hovered,
}) {
  return BoxDecoration(
    color: hovered && !focused ? _settingsFieldHover : _surface,
    borderRadius: BorderRadius.circular(7),
    border: Border.all(color: focused ? _primary : _softOutline, width: 1),
    boxShadow: focused
        ? const [
            BoxShadow(color: Color(0x1a2563eb), blurRadius: 0, spreadRadius: 2),
          ]
        : null,
  );
}

enum _SettingsPage { general, terminal, sftp, ai, sync, shortcuts, about }

String _aboutTitle([String appName = nautermApplicationName]) => tr(
  'settings.pages.about.title',
  fallback: 'About {appName}',
  args: {'appName': appName},
);

_SettingsPage? _takeRequestedSettingsPage() =>
    switch (takeRequestedSettingsPage()) {
      NautermSettingsPage.terminal => _SettingsPage.terminal,
      NautermSettingsPage.ai => _SettingsPage.ai,
      NautermSettingsPage.about => _SettingsPage.about,
      null => null,
    };

class _SettingsSearchEntry {
  const _SettingsSearchEntry({
    required this.page,
    required this.section,
    required this.title,
    required this.subtitle,
    this.titleKey,
    this.subtitleKey,
    this.keywords = '',
    this.indexSubtitle = true,
  });

  final _SettingsPage page;
  final String? section;
  final String title;
  final String subtitle;
  final String? titleKey;
  final String? subtitleKey;
  final String keywords;
  final bool indexSubtitle;

  String get localizedTitle => page == _SettingsPage.about
      ? _aboutTitle()
      : tr(titleKey ?? title, fallback: title);

  bool matches(String query) {
    final searchableSubtitle = indexSubtitle
        ? '$subtitle ${subtitleKey == null ? '' : tr(subtitleKey!)}'
        : '';
    final haystack =
        '${page.name} $title $localizedTitle $searchableSubtitle $keywords'
            .toLowerCase();
    return query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .every(haystack.contains);
  }
}

const _settingsSearchEntries = <_SettingsSearchEntry>[
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-default-url-handler',
    title: 'Default URL Handler',
    titleKey: 'settings.general.defaultUrlHandler.title',
    subtitle:
        'Use {appName} as the default handler for SSH, SFTP, and Telnet links.',
    subtitleKey: 'settings.general.defaultUrlHandler.description',
    keywords:
        'ssh sftp telnet uri url scheme default application connection links',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-appearance',
    title: 'Application Theme',
    titleKey: 'settings.general.applicationTheme.title',
    subtitle: 'Light, dark, or system application appearance.',
    subtitleKey: 'settings.general.applicationTheme.summary',
    keywords: 'color appearance',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-appearance',
    title: 'Host Icon',
    titleKey: 'settings.general.hostIcon.label',
    subtitle: 'Default host icon, OS badge, or OS icon.',
    subtitleKey: 'settings.general.hostIcon.summary',
    keywords: 'workspace operating system badge',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-window',
    title: 'Window Size',
    titleKey: 'settings.label.windowSize',
    subtitle: 'Default window width and height.',
    subtitleKey: 'settings.general.window.summary',
    keywords: 'dimensions pixels',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-behavior',
    title: 'Workspace Page',
    titleKey: 'settings.general.workspacePage.label',
    subtitle: 'Show the workspace overview page.',
    subtitleKey: 'settings.general.workspacePage.summary',
    keywords: 'sessions',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-behavior',
    title: 'Restore Workspace on Startup',
    titleKey: 'settings.general.workspaceRestore.label',
    subtitle: 'Tabs, split panes, connections, and active port forwards.',
    subtitleKey: 'settings.general.workspaceRestore.description',
    keywords: 'workspace restore reopen restart launch ask always never',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.general,
    section: 'general-behavior',
    title: 'Confirm on Close',
    titleKey: 'settings.general.confirmOnClose.label',
    subtitle: 'Ask before closing a connected terminal tab.',
    subtitleKey: 'settings.general.confirmOnClose.summary',
    keywords: 'tabs confirmation',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-theme',
    title: 'Terminal Theme',
    titleKey: 'settings.label.terminalTheme',
    subtitle: 'Terminal colors and custom theme.',
    subtitleKey: 'settings.terminal.theme.summary',
    keywords: 'background foreground ansi',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-font',
    title: 'Terminal Font',
    titleKey: 'settings.label.terminalFont',
    subtitle:
        'Font families, size, weight, line height, spacing, and ligatures.',
    keywords: 'text typography primary family families size weight cjk chinese japanese korean line height spacing 字体 字号 字重 行高 间距',
    indexSubtitle: false,
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-font',
    title: 'Ligatures',
    titleKey: 'settings.terminal.ligatures.label',
    subtitle: 'Enable font ligatures (e.g. -> => !=).',
    subtitleKey: 'settings.terminal.ligatures.description',
    keywords: 'font 连字',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-cursor',
    title: 'Cursor',
    titleKey: 'common.label.cursor',
    subtitle: 'Cursor shape and blinking behavior.',
    subtitleKey: 'settings.terminal.cursor.summary',
    keywords: 'block beam underline blink',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-layout',
    title: 'Terminal Padding',
    titleKey: 'settings.label.terminalPadding',
    subtitle: 'Inner spacing around terminal content.',
    subtitleKey: 'settings.terminal.padding.summary',
    keywords: 'layout scrollbar',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-layout',
    title: 'Composer',
    titleKey: 'settings.terminal.composer.label',
    subtitle: 'Show the command input bar by default in new terminal panes.',
    subtitleKey: 'settings.terminal.composer.description',
    keywords: 'input suggestions autocomplete multiline editor 命令 输入 编辑器',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-session',
    title: 'Shell Path',
    titleKey: 'settings.label.shellPath',
    subtitle: 'Shell executable used for local sessions.',
    subtitleKey: 'settings.terminal.shellExecutable.description',
    keywords: 'bash zsh fish command',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-session',
    title: 'Terminal Emulation',
    titleKey: 'settings.label.terminalEmulation',
    subtitle: 'Emulation engine and TERM type for new sessions.',
    subtitleKey: 'settings.terminal.emulator.summary',
    keywords: 'xterm scrollback ssh keepalive',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-session',
    title: 'Multiple Tabs',
    titleKey: 'settings.terminal.multipleTabs.label',
    subtitle: 'Allow multiple terminal sessions in the same pane.',
    subtitleKey: 'settings.terminal.multipleTabs.description',
    keywords: 'multi tab sessions split pane 标签 多标签 分屏',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-input',
    title: 'Report Mouse Events',
    titleKey: 'settings.terminal.input.reportMouseEvents.label',
    subtitle: 'Send mouse input to terminal applications that request it.',
    subtitleKey: 'settings.terminal.input.reportMouseEvents.description',
    keywords: 'input pointer click drag move scroll wheel application vim',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-input',
    title: 'Scroll with Navigation Keys',
    titleKey: 'settings.terminal.input.navigationKeysScroll.label',
    subtitle: 'Use Page Up/Down and Home/End to scroll terminal history.',
    subtitleKey: 'settings.terminal.input.navigationKeysScroll.description',
    keywords: 'input paging page up down home end scroll vim less emacs',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-input',
    title: 'Open Links and Files',
    titleKey: 'settings.terminal.pointer.openTarget.title',
    subtitle: 'Open the recognized link or file in the default application.',
    subtitleKey:
        'settings.terminal.pointer.commandClickOpensTarget.description',
    keywords:
        'pointer mouse command cmd control click url filename link 文件 链接 路径',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-input',
    title: 'Click to Move Cursor',
    titleKey: 'settings.terminal.pointer.clickMovesCursor.title',
    subtitle:
        'Move the input cursor to the clicked position in the shell prompt.',
    subtitleKey: 'settings.terminal.pointer.optionClickMovesCursor.description',
    keywords: 'pointer mouse option alt caret 光标 点击',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-selection',
    title: 'Copy on Select',
    titleKey: 'settings.terminal.copyOnSelect.label',
    subtitle: 'Automatically copy selected terminal text.',
    subtitleKey: 'settings.terminal.copyOnSelect.summary',
    keywords: 'clipboard',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-selection',
    title: 'Select Command Block on Click',
    titleKey: 'settings.terminal.selectCommandBlockOnClick.label',
    subtitle: 'Click a command or its output to select the block.',
    subtitleKey: 'settings.terminal.selectCommandBlockOnClick.description',
    keywords: 'selection click command block highlight 命令块 选择 高亮',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-selection',
    title: 'Word Selection Boundaries',
    titleKey: 'settings.terminal.wordBoundaries.label',
    subtitle: r'Characters that separate words on double-click. Use \t for Tab and \\ for a backslash.',
    subtitleKey: 'settings.terminal.wordBoundaries.description',
    keywords: 'word selection boundaries separators double click 选词 边界 分隔符 双击',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-bell',
    title: 'Bell',
    titleKey: 'settings.terminal.bell.title',
    subtitle: 'Sound, visual feedback, and background tab indicators.',
    subtitleKey: 'settings.terminal.bell.summary',
    keywords: 'alert beep flash notification tab',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-recording',
    title: 'History & Storage',
    titleKey: 'settings.terminal.recording.title',
    subtitle: 'Manage terminal history and session recordings.',
    subtitleKey: 'settings.terminal.recording.summary',
    keywords: 'capture logs retention encryption storage privacy',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.terminal,
    section: 'terminal-recording',
    title: 'Recording Storage',
    subtitle: 'Retention period, per-session limit, and total storage.',
    titleKey: 'settings.terminal.recording.storage.title',
    subtitleKey: 'settings.terminal.recording.storage.description',
    keywords: 'location folder directory days quota cleanup 存储 目录 保留 清理',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.sftp,
    section: 'sftp-workspace',
    title: 'SFTP Tab',
    titleKey: 'settings.sftp.workspaceTab.label',
    subtitle: 'Show the SFTP tab in the workspace.',
    subtitleKey: 'settings.sftp.workspaceTab.summary',
    keywords: 'file transfer',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.sftp,
    section: 'sftp-editors',
    title: 'Editors',
    titleKey: 'common.label.editors',
    subtitle: 'SSH editor, external editor, and text extensions.',
    subtitleKey: 'settings.sftp.editors.summary',
    keywords: 'vim nano vscode file types',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.sftp,
    section: 'sftp-transfers',
    title: 'Transfers',
    titleKey: 'settings.sftp.transfers.label',
    subtitle: 'Concurrent tasks and parallel requests per transfer.',
    subtitleKey: 'settings.sftp.transfers.summary',
    keywords: 'parallel concurrency upload performance',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.sftp,
    section: 'sftp-files',
    title: 'SFTP Files',
    titleKey: 'settings.label.sftpFiles',
    subtitle: 'Default directory and hidden files.',
    subtitleKey: 'settings.sftp.files.summary',
    keywords: 'download dotfiles folder',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.ai,
    section: 'ai-providers',
    title: 'AI Providers',
    titleKey: 'settings.label.aiProviders',
    subtitle: 'Protocol, endpoint, models, API key, and generation settings.',
    subtitleKey: 'settings.ai.providers.summary',
    keywords: 'openai anthropic base url',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.ai,
    section: 'ai-context',
    title: 'Terminal Context',
    titleKey: 'settings.label.terminalContext',
    subtitle: 'Include selection and recent terminal output.',
    subtitleKey: 'settings.ai.terminalContext.summary',
    keywords: 'ai assistant context',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.ai,
    section: 'ai-permissions',
    title: 'Tool Permissions',
    titleKey: 'ai.permissions.title',
    subtitleKey: 'ai.permissions.default.description',
    subtitle: 'Choose which tools can run without approval.',
    keywords: 'ai assistant permissions tools balanced ask',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.shortcuts,
    section: 'shortcuts-keyboard',
    title: 'Use Option as Meta Key',
    titleKey: 'settings.shortcuts.optionAsMeta.label',
    subtitle: 'Send Option/Alt key combinations with an Escape prefix.',
    subtitleKey: 'settings.shortcuts.optionAsMeta.description',
    keywords: 'alt escape keyboard',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.shortcuts,
    section: 'shortcuts-keyboard',
    title: 'Terminal Shortcuts',
    titleKey: 'settings.label.terminalShortcuts',
    subtitle: 'Platform and Control Shift shortcuts.',
    keywords: 'cmd ctrl copy paste',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.shortcuts,
    section: 'shortcuts-bindings',
    title: 'Key Bindings',
    titleKey: 'settings.label.keyBindings',
    subtitle: 'Configure application keyboard shortcuts.',
    subtitleKey: 'settings.pages.shortcuts.summary',
    keywords: 'hotkeys commands',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.sync,
    section: null,
    title: 'Sync & Backup',
    titleKey: 'settings.pages.sync.title',
    subtitle:
        'Configure encrypted backups, automatic sync, and conflict handling.',
    subtitleKey: 'settings.pages.sync.description',
    keywords: 'github gist webdav s3 google drive onedrive backup',
  ),
  _SettingsSearchEntry(
    page: _SettingsPage.about,
    section: null,
    title: 'About {appName}',
    titleKey: 'settings.pages.about.title',
    subtitle: 'Version, build, platform, licenses, and updates.',
    subtitleKey: 'settings.pages.about.description',
    keywords: 'build platform license download upgrade',
  ),
];

LoadedAiProviderCatalog? _cachedSettingsAiProviders;
String? _cachedSettingsAiProvidersDatabasePath;
Future<void>? _settingsSecureDataPreload;

Future<void> preloadNautermSettingsSecureData() {
  return _settingsSecureDataPreload ??= _preloadNautermSettingsSecureData();
}

Future<void> _preloadNautermSettingsSecureData() async {
  await waitForNautermUiPresentation();
  final paths = NautermPaths.resolve();
  try {
    final settings = await NautermConfigStore(paths).loadRuntimeSettings();
    _cachedSettingsAiProviders = await AiProviderStore(paths)
        .loadCatalogAsync(settings.aiAssistant);
    _cachedSettingsAiProvidersDatabasePath = paths.databasePath;
  } on Object {
    // Settings can retry this read if startup preloading is unavailable.
  }
  try {
    await _loadGithubSyncSettingsInBackground(paths.databasePath);
  } on Object {
    // Sync settings remain optional when the encrypted store is unavailable.
  }
}

class SettingsPanel extends StatefulWidget {
  const SettingsPanel({
    super.key,
    this.detectExternalEditors = true,
    this.aiProviderStore,
    this.syncDatabasePath,
  });

  final bool detectExternalEditors;
  final AiProviderStore? aiProviderStore;
  @visibleForTesting
  final String? syncDatabasePath;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  AppThemeMode _applicationTheme = appThemeMode;
  AppLanguage _applicationLanguage = appLanguage;
  bool _copyOnSelect = terminalCopyOnSelect;
  bool _selectCommandBlockOnClick = terminalSelectCommandBlockOnClick;
  bool _composerEnabled = terminalComposerEnabled;
  bool _multiTabEnabled = terminalMultiTabEnabled;
  bool _scrollbarEnabled = terminalScrollbarEnabled;
  String _shellPath = _normalizedSettingsShellPath(terminalShellPath);
  late List<String> _shellPaths;
  List<String> get _selectableShellPaths {
    final defaultPath = systemDefaultShellPath();
    return _shellPaths
        .where((path) => path != defaultPath)
        .toList(growable: false);
  }

  String _scrollbackLines = terminalScrollbackLines.toString();
  String _sshKeepaliveIntervalSeconds = terminalSshKeepaliveIntervalSeconds
      .toString();
  TerminalType _emulationType = terminalEmulationType;
  TerminalEmulatorBackend _emulatorBackend = terminalEmulatorBackend;
  bool _editingDarkTheme = false;
  String? _lightThemeId = terminalThemeId;
  String? _darkThemeId = terminalDarkThemeId;
  TerminalTheme _lightCustomTheme = terminalCustomTheme;
  TerminalTheme _darkCustomTheme = terminalDarkCustomTheme;
  String? get _themeId => _editingDarkTheme ? _darkThemeId : _lightThemeId;
  set _themeId(String? value) {
    if (_editingDarkTheme) {
      _darkThemeId = value;
    } else {
      _lightThemeId = value;
    }
  }

  TerminalTheme get _customTheme =>
      _editingDarkTheme ? _darkCustomTheme : _lightCustomTheme;
  set _customTheme(TerminalTheme value) {
    if (_editingDarkTheme) {
      _darkCustomTheme = value;
    } else {
      _lightCustomTheme = value;
    }
  }

  TerminalTheme _themeForSlot(bool dark) {
    final id = dark ? _darkThemeId : _lightThemeId;
    if (id == 'custom') return dark ? _darkCustomTheme : _lightCustomTheme;
    return _allThemes?.where((entry) => entry.id == id).firstOrNull?.theme ??
        (dark ? nysaDarkTerminalTheme : defaultTerminalTheme);
  }

  void _publishThemeSelection() {
    if (_editingDarkTheme) {
      terminalDarkThemeId = _themeId ?? nysaDarkTerminalThemeId;
      terminalDarkCustomTheme = _effectiveTheme;
    } else {
      terminalThemeId = _themeId;
      terminalCustomTheme = _effectiveTheme;
    }
  }

  List<StoredTerminalTheme>? _allThemes;
  String _themeSearchQuery = '';
  TerminalTheme get _effectiveTheme => _themeForSlot(_editingDarkTheme);

  bool _useOptionAsMetaKey = terminalKeyboardConfig.useOptionAsMetaKey;
  bool _reportMouseEvents = terminalKeyboardConfig.reportMouseEvents;
  bool _navigationKeysScrollOutsideInteractiveApps =
      terminalKeyboardConfig.navigationKeysScrollOutsideInteractiveApps;
  TerminalShortcutConfig _shortcutConfig = terminalShortcutConfig;
  bool _sftpTabEnabled = sftpTabEnabled;
  bool _workspacePageEnabled = workspacePageEnabled;
  WorkspaceRestoreBehavior _workspaceRestoreBehavior = workspaceRestoreBehavior;
  String _sftpDefaultDownloadDir = sftpDefaultDownloadDir ?? '';
  List<String> _sftpTextFileExtensions = sftpTextFileExtensions;
  bool _sftpShowHiddenFiles = sftpShowHiddenFiles;
  int _sftpConcurrentTasks = sftpConcurrentTasks;
  int _sftpTransferThreads = sftpTransferThreads;
  bool _includeTerminalSelection = aiAssistantConfig.includeTerminalSelection;
  bool _includeRecentTerminalOutput =
      aiAssistantConfig.includeRecentTerminalOutput;
  String _fontFamily = terminalFontConfig.resolvedFamily();
  String _cjkFontFamily = terminalFontConfig.cjkFamily ?? '';
  List<String> _monospaceFontFamilies = fallbackMonospaceFontFamilies;
  List<String> _systemFontFamilies = fallbackMonospaceFontFamilies;
  String _fontSize = terminalFontConfig.size.toStringAsFixed(0);
  EdgeInsets _terminalPadding = terminalPadding;
  String _windowWidth = (terminalWindowWidth ?? mainWindowSize.width)
      .round()
      .toString();
  String _windowHeight = (terminalWindowHeight ?? mainWindowSize.height)
      .round()
      .toString();
  _SettingsPage _selectedPage = _SettingsPage.general;
  String _settingsSearchQuery = '';
  late TextEditingController _settingsSearchController;
  final Map<String, GlobalKey> _settingsSectionKeys = {};
  late TextEditingController _sshEditorController;
  late TextEditingController _scrollbackLinesController;
  late TextEditingController _wordBoundariesController;
  late TextEditingController _sshKeepaliveIntervalSecondsController;
  late TextEditingController _sftpDownloadDirController;
  late TextEditingController _sftpTextFileExtensionsController;
  late TextEditingController _windowWidthController;
  late TextEditingController _windowHeightController;
  late TextEditingController _githubTokenController;
  late TextEditingController _githubRepositoryUrlController;
  late TextEditingController _githubBranchController;
  late TextEditingController _githubPathController;
  late TextEditingController _githubGistIdController;
  late TextEditingController _webdavUrlController;
  late TextEditingController _webdavUsernameController;
  late TextEditingController _webdavPasswordController;
  late TextEditingController _webdavPathController;
  late TextEditingController _s3EndpointController;
  late TextEditingController _s3RegionController;
  late TextEditingController _s3BucketController;
  late TextEditingController _s3AccessKeyController;
  late TextEditingController _s3SecretKeyController;
  late TextEditingController _s3PrefixController;
  late TextEditingController _s3FilenameController;
  late TextEditingController _syncMasterKeyController;
  late TextEditingController _syncMasterKeyConfirmController;
  late TextEditingController _autoSyncMinutesController;
  late TextEditingController _syncBackupCountController;
  final ScrollController _contentScrollController = ScrollController();
  Timer? _windowSizeUpdateTimer;
  bool _windowSizeDirty = false;
  Timer? _syncPreferencesSaveTimer;
  List<AiProviderEntry> _aiProviders = [];
  AiProviderStore get _providerStore =>
      widget.aiProviderStore ?? AiProviderStore(NautermPaths.resolve());
  String? _aiProvidersError;
  late bool _aiProvidersLoading = widget.aiProviderStore == null;
  List<_EditorEntry> _externalEditors = const [];
  late _EditorCatalogState _editorCatalogState = widget.detectExternalEditors
      ? _EditorCatalogState.loading
      : _EditorCatalogState.ready;
  SftpExternalEditorCommand? _externalEditor;
  Map<String, AiProviderPreset> _aiPresets = {};
  bool _aiPresetsRefreshing = false;
  String? _aiPresetsStatus;
  bool _githubHasToken = false;
  bool _githubGistHasToken = false;
  bool _s3HasCredentials = false;
  bool _s3CredentialsDirty = false;
  List<_CloudProviderInstance> _cloudProviders = const [];
  bool _hasLocalSyncKey = false;
  bool _githubSyncRunning = false;
  String? _githubSyncStatus;
  bool _githubSyncStatusIsError = false;
  bool _syncManagementUnlocked = false;
  String? _activeSyncProviderId;
  _SyncStrategy _syncStrategy = _SyncStrategy.smartMerge;
  bool _autoSync = false;
  bool _syncKeychainEnabled = false;
  bool _changingSyncKeychain = false;
  int? _syncRevision;
  String? _syncSnapshotId;
  int? _remoteSyncRevision;
  String? _remoteSyncSnapshotId;
  bool _remoteSyncStatusRefreshing = false;

  @override
  void initState() {
    super.initState();
    _aiProviders = widget.aiProviderStore?.listProviders() ?? [];
    nautermSyncStatusRevision.addListener(_reloadSyncStatus);
    final requestedPage = _takeRequestedSettingsPage();
    if (requestedPage != null) {
      _selectedPage = requestedPage;
    }
    _settingsSearchController = TextEditingController();
    settingsPageRequestRevision.addListener(_handleSettingsPageRequest);
    _sshEditorController = TextEditingController(text: sftpSshEditor);
    _shellPaths = discoverSystemShells(current: _shellPath);
    _scrollbackLinesController = TextEditingController(text: _scrollbackLines);
    _wordBoundariesController = TextEditingController(
      text: formatTerminalWordBoundaries(terminalWordBoundaries),
    );
    _sshKeepaliveIntervalSecondsController = TextEditingController(
      text: _sshKeepaliveIntervalSeconds,
    );
    _sftpDownloadDirController = TextEditingController(
      text: _sftpDefaultDownloadDir,
    );
    _sftpTextFileExtensionsController = TextEditingController(
      text: _sftpTextFileExtensions.join(', '),
    );
    _windowWidthController = TextEditingController(text: _windowWidth);
    _windowHeightController = TextEditingController(text: _windowHeight);
    _githubTokenController = TextEditingController();
    _githubRepositoryUrlController = TextEditingController();
    _githubBranchController = TextEditingController(text: 'main');
    _githubPathController = TextEditingController(text: 'nauterm-sync.enc');
    _githubGistIdController = TextEditingController();
    _autoSyncMinutesController = TextEditingController(
      text: '${nautermDefaultSyncIntervalMilliseconds ~/ 60000}',
    );
    _syncBackupCountController = TextEditingController(text: '10');
    _webdavUrlController = TextEditingController();
    _webdavUsernameController = TextEditingController();
    _webdavPasswordController = TextEditingController();
    _webdavPathController = TextEditingController(text: 'nauterm-sync.enc');
    _s3EndpointController = TextEditingController();
    _s3RegionController = TextEditingController(text: 'auto');
    _s3BucketController = TextEditingController();
    _s3AccessKeyController = TextEditingController();
    _s3SecretKeyController = TextEditingController();
    _s3PrefixController = TextEditingController();
    _s3FilenameController = TextEditingController(text: 'nauterm-sync.enc');
    _syncMasterKeyController = TextEditingController();
    _syncMasterKeyConfirmController = TextEditingController();
    _applyCachedGithubSyncSettings();
    _externalEditor = sftpExternalEditor;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadInitialDataAfterUiPresentation());
    });
  }

  Future<void> _loadInitialDataAfterUiPresentation() async {
    await waitForNautermUiPresentation();
    if (!mounted) {
      return;
    }
    await _loadRuntimeSettings();
    if (!mounted) {
      return;
    }
    unawaited(_loadAiPresets());
    unawaited(_loadSystemFonts());
    if (widget.detectExternalEditors) {
      unawaited(_detectEditors());
    }
  }

  Future<void> _loadSystemFonts() async {
    final families = await Future.wait([
      loadMonospaceFontFamilies(),
      loadSystemFontFamilies(),
    ]);
    if (!mounted) return;
    final monospaceFamilies = families[0];
    setState(() {
      _monospaceFontFamilies = monospaceFamilies;
      _systemFontFamilies = families[1];
    });
  }

  void _reloadSyncStatus() {
    unawaited(_reloadSyncSettingsAfterBackgroundSync());
  }

  void _handleSettingsPageRequest() {
    final requestedPage = _takeRequestedSettingsPage();
    if (requestedPage != null) {
      _selectPage(requestedPage);
    }
  }

  Future<void> _reloadSyncSettingsAfterBackgroundSync() async {
    try {
      final preferences = await _loadSyncStatusInBackground(
        _githubSyncDatabasePath,
      );
      final snapshot = Map<String, dynamic>.from(
        preferences['sync_snapshot'] as Map? ?? const <String, dynamic>{},
      );
      if (!mounted) return;
      _mutate(() {
        _syncRevision = snapshot['revision'] as int?;
        _syncSnapshotId = snapshot['snapshot_id'] as String?;
        _remoteSyncRevision = preferences['remote_revision'] as int?;
        _remoteSyncSnapshotId = preferences['remote_snapshot_id'] as String?;
      });
      _cacheGithubSyncSetting(
        _githubSyncDatabasePath,
        'syncPreferences',
        preferences,
      );
    } on Object {
      // The next settings refresh can retry a failed status read.
    }
  }

  Future<void> _loadRuntimeSettings() async {
    try {
      await preloadNautermSettingsSecureData();
      final paths = NautermPaths.resolve();
      final configStore = NautermConfigStore(paths);
      final settings = await configStore.loadRuntimeSettings();
      final catalog =
          _cachedSettingsAiProvidersDatabasePath ==
              _providerStore.paths.databasePath
          ? _cachedSettingsAiProviders
          : null;
      final providers = widget.aiProviderStore != null
          ? await _providerStore.loadCatalogAsync(settings.aiAssistant)
          : catalog ??
                await _providerStore.loadCatalogAsync(settings.aiAssistant);
      _cachedSettingsAiProviders = providers;
      _cachedSettingsAiProvidersDatabasePath =
          _providerStore.paths.databasePath;
      final provider = providers.active;
      applyNautermRuntimeSettings(settings);
      syncNativeMenuShortcuts();
      setAiAssistantConfig(provider.config);
      final allProviders = providers.providers;
      if (!mounted) return;
      setState(() {
        _aiProviders = allProviders;
        _aiProvidersLoading = false;
        _copyOnSelect = settings.copyOnSelect;
        _selectCommandBlockOnClick = settings.selectCommandBlockOnClick;
        _applicationLanguage = settings.appLanguage;
        _composerEnabled = settings.composerEnabled;
        _multiTabEnabled = settings.multiTabEnabled;
        _scrollbarEnabled = settings.scrollbarEnabled;
        _shellPath = _normalizedSettingsShellPath(settings.shellPath);
        terminalShellPath = _shellPath.isEmpty ? null : _shellPath;
        _shellPaths = discoverSystemShells(current: _shellPath);
        _scrollbackLines = settings.scrollbackLines.toString();
        _scrollbackLinesController.text = _scrollbackLines;
        _wordBoundariesController.text = formatTerminalWordBoundaries(
          settings.wordBoundaries,
        );
        _sshKeepaliveIntervalSeconds = settings.sshKeepaliveIntervalSeconds
            .toString();
        _sshKeepaliveIntervalSecondsController.text =
            _sshKeepaliveIntervalSeconds;
        _emulationType = settings.emulationType;
        _emulatorBackend = settings.emulatorBackend;
        _lightThemeId = settings.themeId;
        _darkThemeId = settings.darkThemeId;
        _darkCustomTheme = settings.darkCustomThemeJson == null
            ? nysaDarkTerminalTheme
            : TerminalTheme.fromJson(settings.darkCustomThemeJson!);
        if (settings.customThemeJson != null) {
          _lightCustomTheme = TerminalTheme.fromJson(settings.customThemeJson!);
        }
        _windowWidth = (settings.window.width ?? mainWindowSize.width)
            .round()
            .toString();
        _windowHeight = (settings.window.height ?? mainWindowSize.height)
            .round()
            .toString();
        _windowWidthController.text = _windowWidth;
        _windowHeightController.text = _windowHeight;
        _fontFamily = Platform.isWindows
            ? settings.font.resolvedFamily()
            : settings.font.family;
        _cjkFontFamily = settings.font.cjkFamily ?? '';
        _fontSize = settings.font.size.toStringAsFixed(0);
        _terminalPadding = settings.padding;
        _useOptionAsMetaKey = settings.keyboard.useOptionAsMetaKey;
        _reportMouseEvents = settings.keyboard.reportMouseEvents;
        _navigationKeysScrollOutsideInteractiveApps =
            settings.keyboard.navigationKeysScrollOutsideInteractiveApps;
        _sftpTabEnabled = settings.sftp.showTab;
        _sftpConcurrentTasks = settings.sftp.concurrentTasks;
        _sftpTransferThreads = settings.sftp.transferThreads;
        _workspacePageEnabled = settings.workspacePageEnabled;
        _workspaceRestoreBehavior = settings.workspaceRestoreBehavior;
        _includeTerminalSelection = provider.config.includeTerminalSelection;
        _includeRecentTerminalOutput =
            provider.config.includeRecentTerminalOutput;
        _sshEditorController.text = settings.sftp.sshEditor;
        _sftpTextFileExtensions = settings.sftp.textFileExtensions;
        _sftpTextFileExtensionsController.text = _sftpTextFileExtensions.join(
          ', ',
        );
        _externalEditor = settings.sftp.externalEditor;
        final externalEditor = settings.sftp.externalEditor;
        if (externalEditor != null &&
            !_externalEditors.any(
              (entry) => entry.command.id == externalEditor.id,
            )) {
          _externalEditors = [
            ..._externalEditors,
            _EditorEntry(name: externalEditor.label, command: externalEditor),
          ];
        }
      });
    } on Object {
      // Settings still work in-memory if the config file is unavailable.
      if (mounted && _aiProvidersLoading) {
        setState(() => _aiProvidersLoading = false);
      }
    }
    _loadThemeCatalog();
  }

  Future<void> _loadThemeCatalog() async {
    try {
      final paths = NautermPaths.resolve();
      final catalog = TerminalThemeCatalog(
        paths.themesDirectory,
        additionalDirectories: paths.additionalThemeDirectories,
      );
      final themes = await catalog.loadThemes();
      if (!mounted) return;
      setState(() {
        _allThemes = themes;
      });
    } on Object {
      // Themes still work with just the default.
    }
  }

  Future<void> _loadAiPresets() async {
    try {
      final paths = NautermPaths.resolve();
      final configStore = NautermConfigStore(paths);
      final presetsUrl = await configStore.loadAiPresetsUrl();
      final presetStore = AiPresetStore(paths);
      final presets = await presetStore.loadPresets(remoteUrl: presetsUrl);
      if (!mounted) return;
      setState(() {
        _aiPresets = presets;
      });
    } on Object {
      // Presets are optional, settings work without them.
    }
  }

  Future<void> _refreshAiPresets() async {
    if (_aiPresetsRefreshing) {
      return;
    }
    setState(() {
      _aiPresetsRefreshing = true;
      _aiPresetsStatus = null;
    });
    try {
      final paths = NautermPaths.resolve();
      final configStore = NautermConfigStore(paths);
      final presetsUrl = await configStore.loadAiPresetsUrl();
      final presetStore = AiPresetStore(paths);
      final presets = await presetStore.refreshPresets(remoteUrl: presetsUrl);
      if (!mounted) return;
      setState(() {
        _aiPresets = presets;
        _aiPresetsStatus = tr(
          'settings.ai.providerPreset.updated',
          args: {'count': presets.length},
        );
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _aiPresetsStatus = 'Unable to update presets.';
      });
    } finally {
      if (mounted) {
        setState(() => _aiPresetsRefreshing = false);
      }
    }
  }

  void _persistRuntimeSettings() {
    final settings = currentNautermRuntimeSettings();
    final saver = settingsRuntimeSettingsSaverOverride;
    unawaited(
      saver != null
          ? saver(settings)
          : NautermConfigStore(NautermPaths.resolve())
                .saveRuntimeSettings(settings),
    );
    terminalConfigNotifier.value++;
    syncNativeMenuShortcuts();
  }

  void _setRawTerminalCaptureEnabled(bool enabled) {
    _mutate(() {
      terminalRecordingConfig = terminalRecordingConfig.copyWith(
        captureEnabled: enabled,
      );
    });
    _persistRuntimeSettings();
  }

  void _mutate(VoidCallback fn) {
    if (!mounted) {
      return;
    }
    setState(fn);
  }

  void _scheduleWindowSizeUpdate() {
    _windowSizeUpdateTimer?.cancel();
    _windowSizeUpdateTimer = Timer(
      const Duration(milliseconds: 300),
      _applyWindowSizeSettings,
    );
  }

  void _applyWindowSizeSettings() {
    _windowSizeUpdateTimer?.cancel();
    _windowSizeUpdateTimer = null;
    if (!_windowSizeDirty) {
      return;
    }
    final width = double.tryParse(_windowWidthController.text);
    final height = double.tryParse(_windowHeightController.text);
    if (width == null ||
        height == null ||
        width < mainWindowMinSize.width ||
        height < mainWindowMinSize.height) {
      return;
    }
    _windowSizeDirty = false;
    final applied = resizeMainWindow(Size(width, height));
    terminalWindowWidth = applied.width;
    terminalWindowHeight = applied.height;
    _windowWidth = applied.width.round().toString();
    _windowHeight = applied.height.round().toString();
    _persistRuntimeSettings();
  }

  void _updateKeyboardSettings(TerminalKeyboardConfig keyboard) {
    setState(() {
      _useOptionAsMetaKey = keyboard.useOptionAsMetaKey;
      _reportMouseEvents = keyboard.reportMouseEvents;
      _navigationKeysScrollOutsideInteractiveApps =
          keyboard.navigationKeysScrollOutsideInteractiveApps;
    });
    terminalKeyboardConfig = keyboard;
    _persistRuntimeSettings();
  }

  void _updateShortcutSettings(TerminalShortcutConfig shortcut) {
    setState(() => _shortcutConfig = shortcut);
    terminalShortcutConfig = shortcut;
    _persistRuntimeSettings();
  }

  void _updateTerminalFont({
    String? family,
    double? size,
    double? lineHeight,
    double? letterSpacing,
    bool? enableLigatures,
    int? weight,
    int? boldWeight,
    TerminalFontFaceStyle? style,
    TerminalFontFaceStyle? boldStyle,
  }) {
    final nextFont = terminalFontConfig.copyWith(
      family: family,
      size: size,
      lineHeight: lineHeight,
      letterSpacing: letterSpacing,
      enableLigatures: enableLigatures,
      weight: weight,
      boldWeight: boldWeight,
      style: style,
      boldStyle: boldStyle,
    );
    setState(() {
      _fontFamily = nextFont.family;
      _fontSize = nextFont.size.toStringAsFixed(0);
    });
    terminalFontConfig = nextFont;
    _persistRuntimeSettings();
  }

  void _updateTerminalCjkFont(String value) {
    final normalized = value.trim();
    final nextFont = terminalFontConfig.copyWith(
      cjkFamily: normalized,
      useAutomaticCjkFont: normalized.isEmpty,
    );
    setState(() {
      _cjkFontFamily = nextFont.cjkFamily ?? '';
    });
    terminalFontConfig = nextFont;
    _persistRuntimeSettings();
  }

  void _updateAiSettings(AiAssistantConfig config) {
    setAiAssistantConfig(config);
    _persistRuntimeSettings();
  }

  void _cacheAiProviderState() {
    final paths = _providerStore.paths;
    final activeEntry = _aiProviders.where((entry) => entry.active).firstOrNull;
    final preferences = aiAssistantConfig;
    final activeConfig = activeEntry == null
        ? preferences
        : AiAssistantConfig(
            protocol: AiApiProtocol.fromString(activeEntry.protocol),
            baseUrl: activeEntry.baseUrl,
            model: activeEntry.model,
            apiKey: activeEntry.apiKey,
            maxTokens: activeEntry.maxTokens,
            temperature: activeEntry.temperature,
            includeTerminalSelection: preferences.includeTerminalSelection,
            includeRecentTerminalOutput:
                preferences.includeRecentTerminalOutput,
            toolPermissions: preferences.toolPermissions,
          );
    _cachedSettingsAiProviders = LoadedAiProviderCatalog(
      active: LoadedAiProvider(config: activeConfig, entry: activeEntry),
      providers: List<AiProviderEntry>.unmodifiable(_aiProviders),
    );
    _cachedSettingsAiProvidersDatabasePath = paths.databasePath;
  }

  Future<void> _detectEditors() async {
    final candidates = <_EditorEntry>[];
    final seen = <String>{};

    if (Platform.isMacOS) {
      final List<SystemFileApplication> applications;
      try {
        applications = await loadSystemFileApplications(sftpTextFileExtensions);
      } on Object catch (error, stackTrace) {
        NautermLog.warning(
          'settings',
          'Unable to load applications',
          error: error,
          stackTrace: stackTrace,
        );
        if (mounted) {
          setState(() => _editorCatalogState = _EditorCatalogState.failed);
        }
        return;
      }
      for (final application in applications) {
        final normalizedName = application.name.toLowerCase();
        if (seen.add(normalizedName)) {
          candidates.add(
            _EditorEntry(
              name: application.name,
              command: application.command,
              iconBytes: application.iconBytes,
            ),
          );
        }
      }
    } else {
      for (final (name, command) in _externalEditorCliCandidates()) {
        if (seen.contains(name.toLowerCase())) continue;
        try {
          final result = await Process.run(
            Platform.isWindows ? 'where' : 'which',
            [command.executable],
          );
          if (result.exitCode == 0) {
            final resolvedExecutable = result.stdout
                .toString()
                .split(RegExp(r'[\r\n]+'))
                .map((line) => line.trim())
                .firstWhere(
                  (line) => line.isNotEmpty,
                  orElse: () => command.executable,
                );
            seen.add(name.toLowerCase());
            candidates.add(
              _EditorEntry(
                name: name,
                command: SftpExternalEditorCommand(
                  label: command.label,
                  executable: resolvedExecutable,
                  arguments: command.arguments,
                ),
              ),
            );
          }
        } on Object {
          // Missing binaries are expected on most machines.
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _editorCatalogState = _EditorCatalogState.ready;
      final current = _externalEditor;
      final resolvedCurrent = current == null
          ? null
          : candidates
                .where(
                  (entry) =>
                      entry.command.id == current.id ||
                      entry.name.toLowerCase() == current.label.toLowerCase(),
                )
                .firstOrNull;
      if (resolvedCurrent != null) {
        _externalEditor = resolvedCurrent.command;
        sftpExternalEditor = resolvedCurrent.command;
      }
      _externalEditors = [
        ...candidates,
        if (current != null && resolvedCurrent == null)
          _EditorEntry(name: current.label, command: current),
      ];
      if (_externalEditor == null && candidates.isNotEmpty) {
        _externalEditor = candidates.first.command;
        sftpExternalEditor = _externalEditor;
      }
    });
  }

  List<(String, SftpExternalEditorCommand)> _externalEditorCliCandidates() {
    return [
      (
        'Cursor',
        const SftpExternalEditorCommand(label: 'Cursor', executable: 'cursor'),
      ),
      (
        'VS Code',
        const SftpExternalEditorCommand(label: 'VS Code', executable: 'code'),
      ),
      (
        'VS Code Insiders',
        const SftpExternalEditorCommand(
          label: 'VS Code Insiders',
          executable: 'code-insiders',
        ),
      ),
      ('Zed', const SftpExternalEditorCommand(label: 'Zed', executable: 'zed')),
      (
        'Sublime Text',
        const SftpExternalEditorCommand(
          label: 'Sublime Text',
          executable: 'subl',
        ),
      ),
      if (Platform.isMacOS) ...[
        (
          'BBEdit',
          const SftpExternalEditorCommand(
            label: 'BBEdit',
            executable: 'bbedit',
          ),
        ),
        (
          'TextMate',
          const SftpExternalEditorCommand(
            label: 'TextMate',
            executable: 'mate',
          ),
        ),
        (
          'MacVim',
          const SftpExternalEditorCommand(label: 'MacVim', executable: 'mvim'),
        ),
      ],
      if (Platform.isLinux) ...[
        (
          'GNOME Text Editor',
          const SftpExternalEditorCommand(
            label: 'GNOME Text Editor',
            executable: 'gnome-text-editor',
          ),
        ),
        (
          'Gedit',
          const SftpExternalEditorCommand(label: 'Gedit', executable: 'gedit'),
        ),
        (
          'Kate',
          const SftpExternalEditorCommand(label: 'Kate', executable: 'kate'),
        ),
      ],
      if (Platform.isWindows)
        (
          'Notepad',
          const SftpExternalEditorCommand(
            label: 'Notepad',
            executable: 'notepad',
          ),
        ),
    ];
  }

  void _selectPage(_SettingsPage page) {
    if (_selectedPage == page && _settingsSearchQuery.isEmpty) return;
    final enteredSyncPage =
        page == _SettingsPage.sync && _selectedPage != _SettingsPage.sync;
    setState(() {
      _selectedPage = page;
      _settingsSearchQuery = '';
      _settingsSearchController.clear();
    });
    if (_contentScrollController.hasClients) {
      _contentScrollController.jumpTo(0);
    }
    if (enteredSyncPage) {
      unawaited(_refreshRemoteSyncStatus());
    }
  }

  @override
  void dispose() {
    nautermSyncStatusRevision.removeListener(_reloadSyncStatus);
    settingsPageRequestRevision.removeListener(_handleSettingsPageRequest);
    _applyWindowSizeSettings();
    _sshEditorController.dispose();
    _scrollbackLinesController.dispose();
    _wordBoundariesController.dispose();
    _sshKeepaliveIntervalSecondsController.dispose();
    _sftpDownloadDirController.dispose();
    _sftpTextFileExtensionsController.dispose();
    _windowWidthController.dispose();
    _windowHeightController.dispose();
    _githubTokenController.dispose();
    _githubRepositoryUrlController.dispose();
    _githubBranchController.dispose();
    _githubPathController.dispose();
    _githubGistIdController.dispose();
    _autoSyncMinutesController.dispose();
    _syncBackupCountController.dispose();
    _syncPreferencesSaveTimer?.cancel();
    _webdavUrlController.dispose();
    _webdavUsernameController.dispose();
    _webdavPasswordController.dispose();
    _webdavPathController.dispose();
    _s3EndpointController.dispose();
    _s3RegionController.dispose();
    _s3BucketController.dispose();
    _s3AccessKeyController.dispose();
    _s3SecretKeyController.dispose();
    _s3PrefixController.dispose();
    _s3FilenameController.dispose();
    _syncMasterKeyController.dispose();
    _syncMasterKeyConfirmController.dispose();
    _settingsSearchController.dispose();
    _contentScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.nautermPalette;
    return Scaffold(
      backgroundColor: palette.background,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final compactSidebar =
              constraints.maxWidth < _settingsCompactSidebarBreakpoint;
          return DefaultTextStyle.merge(
            style: NautermTextStyles.body.copyWith(color: palette.text),
            child: IconTheme.merge(
              data: IconThemeData(color: palette.text),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border.all(color: palette.softOutline),
                ),
                child: Row(
                  children: [
                    FocusScope(
                      key: const ValueKey('settings-sidebar-focus-scope'),
                      child: FocusTraversalGroup(
                        key: const ValueKey('settings-sidebar-focus-group'),
                        policy: OrderedTraversalPolicy(),
                        child: _SettingsSidebar(
                          selectedPage: _selectedPage,
                          compact: compactSidebar,
                          onPageSelected: _selectPage,
                        ),
                      ),
                    ),
                    Expanded(
                      child: FocusScope(
                        key: const ValueKey('settings-content-focus-scope'),
                        child: FocusTraversalGroup(
                          key: const ValueKey('settings-content-focus-group'),
                          policy: OrderedTraversalPolicy(),
                          child: Column(
                            children: [
                              _SettingsHeader(
                                searchController: _settingsSearchController,
                                onSearchChanged: (value) => setState(
                                  () => _settingsSearchQuery = value.trim(),
                                ),
                                onResetPage: _canResetPage
                                    ? () =>
                                          unawaited(_resetSettings(all: false))
                                    : null,
                                onResetAll: () =>
                                    unawaited(_resetSettings(all: true)),
                                onDone: closeSettingsWindow,
                              ),
                              Expanded(child: _buildContent()),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildContent() {
    if (_settingsSearchQuery.isNotEmpty) {
      return _buildSettingsSearchResults(this);
    }
    if (_selectedPage == _SettingsPage.terminal) {
      return _buildTerminalContent();
    }

    if (_selectedPage == _SettingsPage.sftp) {
      return _buildSftpContent();
    }

    if (_selectedPage == _SettingsPage.ai) {
      return _buildAiContent();
    }

    if (_selectedPage == _SettingsPage.sync) {
      return _buildSyncContent();
    }

    if (_selectedPage == _SettingsPage.shortcuts) {
      return _buildShortcutsContent();
    }

    if (_selectedPage == _SettingsPage.about) {
      return const _AboutSettingsPage();
    }

    return _buildSettingsGeneralContent(this);
  }

  bool get _canResetPage => switch (_selectedPage) {
    _SettingsPage.general ||
    _SettingsPage.terminal ||
    _SettingsPage.sftp ||
    _SettingsPage.ai ||
    _SettingsPage.shortcuts => true,
    _ => false,
  };

  GlobalKey _settingsSectionKey(String id) {
    return _settingsSectionKeys.putIfAbsent(id, GlobalKey.new);
  }

  void _openSearchResult(_SettingsSearchEntry entry) {
    final enteredSyncPage =
        entry.page == _SettingsPage.sync && _selectedPage != _SettingsPage.sync;
    setState(() {
      _selectedPage = entry.page;
      _settingsSearchQuery = '';
      _settingsSearchController.clear();
    });
    if (enteredSyncPage) {
      unawaited(_refreshRemoteSyncStatus());
    }
    unawaited(_scrollToSearchResult(entry));
  }

  Future<void> _scrollToSearchResult(_SettingsSearchEntry entry) async {
    final section = entry.section;
    if (section == null) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    var targetContext = _settingsSectionKeys[section]?.currentContext;
    if (targetContext == null) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      targetContext = _settingsSectionKeys[section]?.currentContext;
    }
    if (targetContext == null) return;
    if (!targetContext.mounted) return;
    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  Future<void> _resetSettings({required bool all}) async {
    final defaults = await NautermConfigStore(NautermPaths.resolve())
        .loadDefaultRuntimeSettings();
    if (!mounted) return;
    final pages = all
        ? const {
            _SettingsPage.general,
            _SettingsPage.terminal,
            _SettingsPage.sftp,
            _SettingsPage.ai,
            _SettingsPage.shortcuts,
          }
        : {_selectedPage};

    setState(() {
      if (pages.contains(_SettingsPage.general)) {
        _applicationTheme = defaults.appThemeMode;
        setAppThemeMode(defaults.appThemeMode);
        _applicationLanguage = defaults.appLanguage;
        setAppLanguage(defaults.appLanguage);
        hostIconMode = defaults.hostIconMode;
        terminalWindowWidth = defaults.window.width;
        terminalWindowHeight = defaults.window.height;
        terminalWindowX = defaults.window.x;
        terminalWindowY = defaults.window.y;
        _windowWidth = (defaults.window.width ?? mainWindowSize.width)
            .round()
            .toString();
        _windowHeight = (defaults.window.height ?? mainWindowSize.height)
            .round()
            .toString();
        _windowWidthController.text = _windowWidth;
        _windowHeightController.text = _windowHeight;
        _workspacePageEnabled = defaults.workspacePageEnabled;
        setWorkspacePageEnabled(defaults.workspacePageEnabled);
        terminalConfirmOnClose = defaults.confirmOnClose;
      }
      if (pages.contains(_SettingsPage.terminal)) {
        _copyOnSelect = defaults.copyOnSelect;
        terminalCopyOnSelect = defaults.copyOnSelect;
        _selectCommandBlockOnClick = defaults.selectCommandBlockOnClick;
        terminalSelectCommandBlockOnClick = defaults.selectCommandBlockOnClick;
        _composerEnabled = defaults.composerEnabled;
        terminalComposerEnabled = defaults.composerEnabled;
        terminalAutocompleteEnabled = defaults.autocompleteEnabled;
        _multiTabEnabled = defaults.multiTabEnabled;
        terminalMultiTabEnabled = defaults.multiTabEnabled;
        _scrollbarEnabled = defaults.scrollbarEnabled;
        terminalScrollbarEnabled = defaults.scrollbarEnabled;
        _shellPath = defaults.shellPath ?? '';
        terminalShellPath = defaults.shellPath;
        _shellPaths = discoverSystemShells(current: _shellPath);
        _scrollbackLines = defaults.scrollbackLines.toString();
        terminalScrollbackLines = defaults.scrollbackLines;
        terminalWordBoundaries = defaults.wordBoundaries;
        _wordBoundariesController.text = formatTerminalWordBoundaries(
          defaults.wordBoundaries,
        );
        _scrollbackLinesController.text = _scrollbackLines;
        _sshKeepaliveIntervalSeconds = defaults.sshKeepaliveIntervalSeconds
            .toString();
        terminalSshKeepaliveIntervalSeconds =
            defaults.sshKeepaliveIntervalSeconds;
        terminalSshPredictionMode = defaults.sshPredictionMode;
        _sshKeepaliveIntervalSecondsController.text =
            _sshKeepaliveIntervalSeconds;
        _emulationType = defaults.emulationType;
        terminalEmulationType = defaults.emulationType;
        _emulatorBackend = defaults.emulatorBackend;
        terminalEmulatorBackend = defaults.emulatorBackend;
        _editingDarkTheme = false;
        _lightThemeId = defaults.themeId;
        _darkThemeId = defaults.darkThemeId;
        _darkCustomTheme = nysaDarkTerminalTheme;
        terminalDarkThemeId = defaults.darkThemeId;
        terminalDarkCustomTheme = nysaDarkTerminalTheme;
        terminalFollowAppTheme = defaults.followAppTheme;
        terminalThemeId = defaults.themeId;
        _customTheme = defaults.customThemeJson == null
            ? defaultTerminalTheme
            : TerminalTheme.fromJson(defaults.customThemeJson!);
        terminalCustomTheme = _customTheme;
        _fontFamily = defaults.font.resolvedFamily();
        _cjkFontFamily = defaults.font.cjkFamily ?? '';
        _fontSize = defaults.font.size.toStringAsFixed(0);
        terminalFontConfig = defaults.font;
        _terminalPadding = defaults.padding;
        terminalPadding = defaults.padding;
        terminalCursorShape = defaults.cursor.shape;
        terminalCursorBlink = defaults.cursor.blink;
        terminalBellConfig = defaults.bell;
        terminalPointerConfig = defaults.pointer;
        terminalRecordingConfig = defaults.recording;
        _reportMouseEvents = defaults.keyboard.reportMouseEvents;
        _navigationKeysScrollOutsideInteractiveApps =
            defaults.keyboard.navigationKeysScrollOutsideInteractiveApps;
        terminalKeyboardConfig = terminalKeyboardConfig.copyWith(
          reportMouseEvents: defaults.keyboard.reportMouseEvents,
          navigationKeysScrollOutsideInteractiveApps:
              defaults.keyboard.navigationKeysScrollOutsideInteractiveApps,
        );
        terminalPaddingNotifier.value++;
      }
      if (pages.contains(_SettingsPage.sftp)) {
        _sftpTabEnabled = defaults.sftp.showTab;
        setSftpTabEnabled(defaults.sftp.showTab);
        _sshEditorController.text = defaults.sftp.sshEditor;
        sftpSshEditor = defaults.sftp.sshEditor;
        sftpExternalEditor = defaults.sftp.externalEditor;
        _sftpTextFileExtensions = defaults.sftp.textFileExtensions;
        sftpTextFileExtensions = defaults.sftp.textFileExtensions;
        _sftpTextFileExtensionsController.text = defaults
            .sftp
            .textFileExtensions
            .join(', ');
        _sftpDefaultDownloadDir = defaults.sftp.defaultDownloadDir ?? '';
        sftpDefaultDownloadDir = defaults.sftp.defaultDownloadDir;
        _sftpDownloadDirController.text = _sftpDefaultDownloadDir;
        _sftpShowHiddenFiles = defaults.sftp.showHiddenFiles;
        sftpShowHiddenFiles = defaults.sftp.showHiddenFiles;
        _sftpConcurrentTasks = defaults.sftp.concurrentTasks;
        sftpConcurrentTasks = defaults.sftp.concurrentTasks;
        _sftpTransferThreads = defaults.sftp.transferThreads;
        sftpTransferThreads = defaults.sftp.transferThreads;
      }
      if (pages.contains(_SettingsPage.shortcuts)) {
        _useOptionAsMetaKey = defaults.keyboard.useOptionAsMetaKey;
        terminalKeyboardConfig = terminalKeyboardConfig.copyWith(
          useOptionAsMetaKey: defaults.keyboard.useOptionAsMetaKey,
        );
        _shortcutConfig = defaults.shortcuts;
        terminalShortcutConfig = defaults.shortcuts;
      }
      if (pages.contains(_SettingsPage.ai)) {
        _includeTerminalSelection =
            defaults.aiAssistant.includeTerminalSelection;
        _includeRecentTerminalOutput =
            defaults.aiAssistant.includeRecentTerminalOutput;
        setAiAssistantConfig(
          aiAssistantConfig.copyWith(
            includeTerminalSelection:
                defaults.aiAssistant.includeTerminalSelection,
            includeRecentTerminalOutput:
                defaults.aiAssistant.includeRecentTerminalOutput,
            toolPermissions: defaults.aiAssistant.toolPermissions,
          ),
        );
      }
    });
    _persistRuntimeSettings();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              all
                  ? 'All settings reset to defaults.'
                  : 'Page reset to defaults.',
            ),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _selectTheme(String? id) {
    setState(() {
      _themeId = id;
      if (id != 'custom') {
        _publishThemeSelection();
      }
    });
    _persistRuntimeSettings();
  }

  void _updateThemeColor(String field, Color color) {
    setState(() {
      final t = _effectiveTheme;
      _customTheme = TerminalTheme(
        name: t.name,
        type: t.type,
        primary: switch (field) {
          'accent' => TerminalPrimaryColors(
            accent: color,
            background: t.primary.background,
            foreground: t.primary.foreground,
          ),
          'foreground' => TerminalPrimaryColors(
            accent: t.primary.accent,
            background: t.primary.background,
            foreground: color,
          ),
          'background' => TerminalPrimaryColors(
            accent: t.primary.accent,
            background: color,
            foreground: t.primary.foreground,
          ),
          _ => t.primary,
        },
        cursor: switch (field) {
          'cursor' => TerminalCursorColors(cursor: color, text: t.cursor.text),
          'cursorText' => TerminalCursorColors(
            cursor: t.cursor.cursor,
            text: color,
          ),
          _ => t.cursor,
        },
        selection: switch (field) {
          'selection' => TerminalSelectionColors(
            background: color,
            text: t.selection.text,
          ),
          'selectionText' => TerminalSelectionColors(
            background: t.selection.background,
            text: color,
          ),
          _ => t.selection,
        },
        normal: t.normal,
        bright: t.bright,
      );
      _themeId = 'custom';
      _publishThemeSelection();
    });
    _persistRuntimeSettings();
  }

  void _updateAnsiColor(bool bright, int index, Color color) {
    setState(() {
      _customTheme = _effectiveTheme;
      if (bright) {
        _customTheme = TerminalTheme(
          name: _customTheme.name,
          type: _customTheme.type,
          primary: _customTheme.primary,
          cursor: _customTheme.cursor,
          selection: _customTheme.selection,
          normal: _customTheme.normal,
          bright: _customTheme.bright.copyWithIndex(index, color),
        );
      } else {
        _customTheme = TerminalTheme(
          name: _customTheme.name,
          type: _customTheme.type,
          primary: _customTheme.primary,
          cursor: _customTheme.cursor,
          selection: _customTheme.selection,
          normal: _customTheme.normal.copyWithIndex(index, color),
          bright: _customTheme.bright,
        );
      }
      _themeId = 'custom';
      _publishThemeSelection();
    });
    _persistRuntimeSettings();
  }

  Widget _buildTerminalContent() => _buildSettingsTerminalContent(this);

  Widget _buildSftpContent() => _buildSettingsSftpContent(this);

  Widget _buildShortcutsContent() => _buildSettingsShortcutsContent(this);

  Widget _buildAiContent() => _buildSettingsAiContent(this);

  Widget _buildSyncContent() => _buildSettingsSyncContent(this);

  void _selectAiProvider(int index) {
    if (index < 0 || index >= _aiProviders.length) return;
    unawaited(_showAiProviderEditor(_aiProviders[index]));
  }

  Future<void> _showAiProviderEditor(AiProviderEntry entry) {
    return showNautermDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AiProviderEditor(
        provider: entry,
        onSave: (name, config) {
          final store = _providerStore;
          store.save(
            config,
            existing: entry,
            name: name,
            active: entry.id == null
                ? !_aiProviders.any((p) => p.active)
                : entry.active,
          );
          _refreshAiProviderState(store);
        },
      ),
    );
  }

  void _addAiProvider() {
    if (_aiPresets.isEmpty) {
      _createAiProviderFromPreset(null);
    } else {
      unawaited(_showAddAiProviderDialog());
    }
  }

  Future<void> _showAddAiProviderDialog() async {
    final result = await showNautermDialog<_AiPresetDialogResult>(
      context: context,
      builder: (_) => _AiPresetDialog(presets: _aiPresets),
    );
    if (!mounted || result == null) return;
    _createAiProviderFromPreset(result.preset);
  }

  void _createAiProviderFromPreset(AiProviderPreset? preset) {
    final protocol = AiApiProtocol.fromString(preset?.protocol);
    unawaited(
      _showAiProviderEditor(
        AiProviderEntry(
          name:
              preset?.name ??
              tr(
                'settings.ai.provider.defaultName',
                fallback: 'Custom Provider',
              ),
          protocol: protocol.storageValue,
          baseUrl: preset?.baseUrl ?? protocol.defaultBaseUrl,
          model: preset?.defaultModels.join(', ') ?? '',
          apiKey: '',
          config: const {},
          active: false,
        ),
      ),
    );
  }

  Future<void> _deleteAiProvider(int index) async {
    if (index < 0 || index >= _aiProviders.length) return;
    final entry = _aiProviders[index];
    final onlyProvider = _aiProviders.length == 1;
    final confirmed = await showNautermDialog<bool>(
      context: context,
      builder: (context) => _AiProviderDialogFrame(
        width: 320,
        title: tr(
          'settings.ai.provider.deleteTitle',
          fallback: 'Delete Provider',
        ),
        actions: [
          const Spacer(),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(shape: _aiProviderButtonShape),
            child: Text(tr('common.action.cancel', fallback: 'Cancel')),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('settings-ai-confirm-delete'),
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffef4444),
              shape: _aiProviderButtonShape,
            ),
            child: Text(tr('common.action.delete', fallback: 'Delete')),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr(
                'settings.ai.provider.deleteConfirmation',
                fallback: 'Delete "{name}" and any saved API key?',
                args: {'name': entry.name},
              ),
              style: TextStyle(color: _text, fontSize: 13),
            ),
            if (onlyProvider || entry.active) ...[
              const SizedBox(height: 8),
              Text(
                onlyProvider
                    ? context.tr(
                        'settings.ai.provider.deletion.lastProvider',
                        fallback: 'This is your only provider. The assistant will be unavailable until you add another.',
                      )
                    : context.tr(
                        'settings.ai.provider.deletion.activeProvider',
                        fallback: 'Another provider will become active.',
                      ),
                style: TextStyle(color: _mutedText, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      final store = _providerStore;
      store.deleteProvider(entry);
      final remaining = store.listProviders();
      if (remaining.isNotEmpty && !remaining.any((p) => p.active)) {
        final next = remaining.first;
        store.save(_configForAiProvider(next), existing: next, active: true);
      }
      _refreshAiProviderState(store);
    } on Object {
      setState(
        () => _aiProvidersError = tr(
          'settings.ai.provider.error.delete',
          fallback: 'Unable to delete the AI provider.',
        ),
      );
    }
  }

  AiAssistantConfig _configForAiProvider(AiProviderEntry entry) =>
      AiAssistantConfig(
        protocol: AiApiProtocol.fromString(entry.protocol),
        baseUrl: entry.baseUrl,
        model: entry.model,
        apiKey: entry.apiKey,
        maxTokens: entry.maxTokens,
        temperature: entry.temperature,
        includeTerminalSelection: aiAssistantConfig.includeTerminalSelection,
        includeRecentTerminalOutput:
            aiAssistantConfig.includeRecentTerminalOutput,
        toolPermissions: aiAssistantConfig.toolPermissions,
      );

  void _refreshAiProviderState(AiProviderStore store) {
    final providers = store.listProviders();
    setState(() {
      _aiProviders = providers;
      _aiProvidersError = null;
    });
    final active = providers.where((p) => p.active).firstOrNull;
    setAiAssistantConfig(
      active == null
          ? AiAssistantConfig(
              includeTerminalSelection:
                  aiAssistantConfig.includeTerminalSelection,
              includeRecentTerminalOutput:
                  aiAssistantConfig.includeRecentTerminalOutput,
              toolPermissions: aiAssistantConfig.toolPermissions,
            )
          : _configForAiProvider(active),
    );
    _cacheAiProviderState();
    _persistRuntimeSettings();
  }

  void _setActiveAiProvider(int index) {
    if (index < 0 || index >= _aiProviders.length) return;
    final entry = _aiProviders[index];
    try {
      final store = _providerStore;
      store.save(_configForAiProvider(entry), existing: entry, active: true);
      _refreshAiProviderState(store);
    } on Object {
      setState(
        () => _aiProvidersError = tr(
          'settings.ai.provider.error.save',
          fallback: 'Unable to save the AI provider.',
        ),
      );
    }
  }
}

bool _usesDefaultAiBaseUrl(String value, AiApiProtocol protocol) {
  final normalized = value.trim().replaceFirst(RegExp(r'/+$'), '');
  if (normalized == protocol.defaultBaseUrl) return true;
  return switch (protocol) {
    AiApiProtocol.anthropic => normalized == 'https://api.anthropic.com/v1',
    AiApiProtocol.google =>
      normalized == 'https://generativelanguage.googleapis.com/v1beta/openai',
    AiApiProtocol.ollama => normalized == 'http://localhost:11434/v1',
    AiApiProtocol.openAi => false,
  };
}
