import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../terminal/terminal_config.dart';
import '../terminal/terminal_theme.dart';
import 'nauterm_config.dart';
import 'nauterm_paths.dart';
import 'terminal_theme_store.dart';

const String nautermMacOSDefaultConfigAsset =
    'assets/config/default-macos.json';
const String nautermLinuxDefaultConfigAsset =
    'assets/config/default-linux.json';
const String nautermWindowsDefaultConfigAsset =
    'assets/config/default-windows.json';

final nautermUpdatePreferencesRevision = ValueNotifier<int>(0);

class NautermConfigStore {
  NautermConfigStore(this.paths, {AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;

  final NautermPaths paths;
  final AssetBundle _bundle;
  static Future<void> _saveQueue = Future<void>.value();

  Future<void> ensureDefaultConfig({TargetPlatform? platform}) async {
    await paths.ensureCreated();
    final file = paths.configFile;
    if (await file.exists() && await file.length() > 0) return;

    final text = await _bundle.loadString(
      defaultConfigAssetPath(platform ?? defaultTargetPlatform),
    );
    await file.writeAsString(text);
  }

  Future<NautermConfig> loadConfig({bool initialize = true}) async {
    if (initialize) await ensureDefaultConfig();
    return _readConfig();
  }

  Future<NautermRuntimeSettings> loadDefaultRuntimeSettings({
    TargetPlatform? platform,
  }) async {
    final text = await _bundle.loadString(
      defaultConfigAssetPath(platform ?? defaultTargetPlatform),
    );
    return _runtimeSettingsFromConfig(NautermConfig.fromJson(jsonDecode(text)));
  }

  Future<NautermRuntimeSettings> loadRuntimeSettings({
    bool initialize = true,
  }) async {
    var config = await loadConfig(initialize: initialize);
    final appearance = config.terminal.appearance;
    final catalog = TerminalThemeCatalog(
      paths.themesDirectory,
      additionalDirectories: paths.additionalThemeDirectories,
    );
    if (appearance.themeId != null && appearance.themeId != 'custom') {
      final light = await catalog.loadTheme(appearance.themeId);
      if (light != null) {
        config = config.copyWith(
          terminal: config.terminal.copyWith(
            appearance: config.terminal.appearance.copyWith(
              customThemeJson: light.toJson(),
            ),
          ),
        );
      }
    }
    if (appearance.darkThemeId != 'custom') {
      final dark = await catalog.loadTheme(appearance.darkThemeId);
      if (dark != null) {
        config = config.copyWith(
          terminal: config.terminal.copyWith(
            appearance: config.terminal.appearance.copyWith(
              darkCustomThemeJson: dark.toJson(),
            ),
          ),
        );
      }
    }
    return _runtimeSettingsFromConfig(config);
  }

  NautermRuntimeSettings _runtimeSettingsFromConfig(NautermConfig config) {
    final terminal = config.terminal;
    return NautermRuntimeSettings(
      copyOnSelect: terminal.behavior.copyOnSelect,
      selectCommandBlockOnClick: terminal.behavior.selectCommandBlockOnClick,
      font: terminal.appearance.font,
      keyboard: terminal.input,
      shortcuts: config.shortcuts,
      sftp: config.sftp,
      aiAssistant: config.ai.toAssistantConfig(),
      appThemeMode: config.appearance.theme,
      appLanguage: config.appearance.language,
      padding: terminal.appearance.padding,
      composerEnabled: terminal.features.composer,
      autocompleteEnabled: terminal.features.autocomplete,
      multiTabEnabled: terminal.features.multiTab,
      scrollbarEnabled: terminal.appearance.scrollbar,
      scrollbackLines: terminal.behavior.scrollbackLines,
      wordBoundaries: terminal.behavior.wordBoundaries,
      bell: terminal.behavior.bell,
      pointer: terminal.behavior.pointer,
      sshKeepaliveIntervalSeconds: config.ssh.keepaliveInterval ~/ 1000,
      sshPredictionMode: config.ssh.predictionMode,
      emulationType: terminal.emulation,
      emulatorBackend: terminal.emulationEngine,
      themeId: terminal.appearance.themeId,
      darkThemeId: terminal.appearance.darkThemeId,
      darkCustomThemeJson: terminal.appearance.darkCustomThemeJson,
      followAppTheme: terminal.appearance.followAppTheme,
      customThemeJson: terminal.appearance.customThemeJson,
      cursor: terminal.appearance.cursor,
      confirmOnClose: config.tabs.confirmOnClose,
      hostIconMode: config.appearance.hostIcon,
      shellPath: terminal.shellPath,
      window: config.window,
      workspacePageEnabled: config.workspace.enabled,
      workspaceRestoreBehavior: config.workspace.restoreBehavior,
      recording: config.recording,
    );
  }

  Future<void> saveRuntimeSettings(NautermRuntimeSettings settings) {
    return _enqueueSave(() async {
      final existing = await loadConfig();
      final config = NautermConfig(
        appearance: NautermAppearanceConfig(
          theme: settings.appThemeMode,
          hostIcon: settings.hostIconMode,
          language: settings.appLanguage,
        ),
        window: settings.window,
        tabs: NautermTabsConfig(confirmOnClose: settings.confirmOnClose),
        terminal: NautermTerminalConfig(
          shellPath: settings.shellPath,
          emulation: settings.emulationType,
          emulationEngine: settings.emulatorBackend,
          appearance: NautermTerminalAppearanceConfig(
            themeId: settings.themeId,
            darkThemeId: settings.darkThemeId,
            darkCustomThemeJson: settings.darkCustomThemeJson,
            followAppTheme: settings.followAppTheme,
            customThemeJson: settings.customThemeJson,
            font: settings.font,
            cursor: settings.cursor,
            scrollbar: settings.scrollbarEnabled,
            padding: settings.padding,
          ),
          behavior: NautermTerminalBehaviorConfig(
            copyOnSelect: settings.copyOnSelect,
            selectCommandBlockOnClick: settings.selectCommandBlockOnClick,
            scrollbackLines: settings.scrollbackLines,
            wordBoundaries: settings.wordBoundaries,
            bell: settings.bell,
            pointer: settings.pointer,
          ),
          features: NautermTerminalFeaturesConfig(
            composer: settings.composerEnabled,
            autocomplete: settings.autocompleteEnabled,
            multiTab: settings.multiTabEnabled,
          ),
          input: settings.keyboard,
        ),
        ssh: NautermSshConfig(
          keepaliveInterval: settings.sshKeepaliveIntervalSeconds * 1000,
          predictionMode: settings.sshPredictionMode,
        ),
        sftp: settings.sftp,
        workspace: NautermWorkspaceConfig(
          enabled: settings.workspacePageEnabled,
          restoreBehavior: settings.workspaceRestoreBehavior,
        ),
        shortcuts: settings.shortcuts,
        ai: NautermAiConfig(
          presetsUrl: existing.ai.presetsUrl,
          includeTerminalSelection:
              settings.aiAssistant.includeTerminalSelection,
          includeRecentTerminalOutput:
              settings.aiAssistant.includeRecentTerminalOutput,
          toolPermissions: settings.aiAssistant.toolPermissions,
        ),
        recording: settings.recording,
        sync: existing.sync,
        updateMode: existing.updateMode,
      );
      await _writeConfig(config);
    });
  }

  Future<void> saveTerminalTheme({
    required String? themeId,
    required Map<String, Object?> customThemeJson,
    bool dark = false,
  }) {
    return _enqueueSave(() async {
      final config = await loadConfig();
      final appearance = config.terminal.appearance.copyWith(
        darkThemeId: dark ? themeId ?? nysaDarkTerminalThemeId : null,
        darkCustomThemeJson: dark ? customThemeJson : null,
        themeId: dark ? config.terminal.appearance.themeId : themeId,
        customThemeJson: dark
            ? config.terminal.appearance.customThemeJson
            : customThemeJson,
        clearThemeId: !dark && themeId == null,
      );
      await _writeConfig(
        config.copyWith(
          terminal: config.terminal.copyWith(appearance: appearance),
        ),
      );
    });
  }

  Future<String?> loadAiPresetsUrl() async {
    final config = await loadConfig();
    return config.ai.presetsUrl;
  }

  Future<NautermSyncConfig> loadSyncConfig() async {
    return (await loadConfig()).sync;
  }

  Future<void> saveUpdateMode(DesktopUpdateMode mode) {
    return _enqueueSave(() async {
      final config = await loadConfig();
      await _writeConfig(config.copyWith(updateMode: mode));
      nautermUpdatePreferencesRevision.value++;
    });
  }

  Future<void> saveSyncConfig(NautermSyncConfig sync) {
    return _enqueueSave(() async {
      final config = await loadConfig();
      await _writeConfig(config.copyWith(sync: sync));
    });
  }

  Future<NautermConfig> _readConfig() async {
    final file = paths.configFile;
    if (!await file.exists()) return const NautermConfig();
    final decoded = jsonDecode(await file.readAsString());
    return NautermConfig.fromJson(decoded);
  }

  Future<void> _writeConfig(NautermConfig config) async {
    const encoder = JsonEncoder.withIndent('  ');
    await paths.configFile.writeAsString(
      '${encoder.convert(config.toJson())}\n',
    );
  }

  Future<void> _enqueueSave(Future<void> Function() operation) {
    final save = _saveQueue.then((_) => operation());
    _saveQueue = save.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return save;
  }

  static String defaultConfigAssetPath(TargetPlatform platform) {
    return switch (platform) {
      TargetPlatform.macOS => nautermMacOSDefaultConfigAsset,
      TargetPlatform.windows => nautermWindowsDefaultConfigAsset,
      _ => nautermLinuxDefaultConfigAsset,
    };
  }
}
