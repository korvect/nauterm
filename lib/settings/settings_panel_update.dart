part of 'settings_panel.dart';

@visibleForTesting
DesktopUpdateService Function()? settingsDesktopUpdateServiceFactoryOverride;

enum _UpdateUiState {
  idle,
  checking,
  available,
  current,
  downloading,
  ready,
  installing,
  restartPending,
  error,
}

class _AboutSettingsPage extends StatefulWidget {
  const _AboutSettingsPage();

  @override
  State<_AboutSettingsPage> createState() => _AboutSettingsPageState();
}

class _AboutSettingsPageState extends State<_AboutSettingsPage> {
  static const _githubRepositoryUrl = 'https://github.com/korvect/nauterm';

  DesktopUpdateMode? _updateMode;
  bool _savingUpdateMode = false;
  final _configStore = NautermConfigStore(NautermPaths.resolve());
  DesktopUpdateService? _service;
  final MacosSparkleUpdater _sparkle = const MacosSparkleUpdater();
  bool? _sparkleConfigured;
  _UpdateUiState _state = _UpdateUiState.idle;
  String _applicationName = nautermApplicationName;
  String _currentVersion = '...';
  String _buildNumber = '...';
  String _packageName = '...';
  DesktopUpdateRelease? _release;
  VerifiedDesktopUpdate? _downloaded;
  DesktopUpdateCancellation? _downloadCancellation;
  bool _discarding = false;
  bool _restarting = false;
  bool _handedToInstaller = false;
  bool _messageIsError = false;
  double? _progress;
  String? _message;
  DesktopUpdateInstallDisposition? _installDisposition;

  bool get _usesSparkle =>
      Platform.isMacOS && settingsDesktopUpdateServiceFactoryOverride == null;

  bool get _busy =>
      _discarding ||
      _restarting ||
      _state == _UpdateUiState.checking ||
      _state == _UpdateUiState.downloading ||
      _state == _UpdateUiState.installing;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVersion());
    unawaited(_loadUpdateMode());
    if (_usesSparkle) unawaited(_loadSparkleConfiguration());
  }

  Future<void> _loadUpdateMode() async {
    try {
      final config = await _configStore.loadConfig(initialize: false);
      if (mounted) setState(() => _updateMode = config.updateMode);
    } on Object catch (error) {
      _showError(error);
    }
  }

  Future<void> _saveUpdateMode(DesktopUpdateMode mode) async {
    if (_savingUpdateMode || mode == _updateMode) return;
    setState(() => _savingUpdateMode = true);
    try {
      await _configStore.saveUpdateMode(mode);
      if (mounted) setState(() => _updateMode = mode);
    } on Object catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _savingUpdateMode = false);
    }
  }

  Future<void> _loadSparkleConfiguration() async {
    final bool configured;
    try {
      configured = await _sparkle.isConfigured();
    } on MissingPluginException {
      if (mounted) setState(() => _sparkleConfigured = false);
      return;
    } on PlatformException catch (error) {
      _showError(error);
      return;
    }
    if (mounted) setState(() => _sparkleConfigured = configured);
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _currentVersion = info.version;
        _buildNumber = info.buildNumber;
        _packageName = info.packageName;
        if (info.appName.trim().isNotEmpty) _applicationName = info.appName;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _currentVersion = 'unknown';
        _state = _UpdateUiState.error;
        _messageIsError = true;
        _message = tr('settings.update.error.versionUnavailable');
      });
    }
  }

  Future<void> _check() async {
    if (_busy ||
        _currentVersion == '...' ||
        _currentVersion == 'unknown' ||
        (_usesSparkle && _sparkleConfigured != true)) {
      return;
    }
    setState(() {
      _state = _UpdateUiState.checking;
      _message = null;
      _progress = null;
      _release = null;
      _messageIsError = false;
      _installDisposition = null;
    });
    try {
      if (_usesSparkle) {
        await _sparkle.checkForUpdates();
        if (!mounted) return;
        setState(() {
          _state = _UpdateUiState.idle;
        });
        return;
      }
      final service = _service ??=
          settingsDesktopUpdateServiceFactoryOverride?.call() ??
          DesktopUpdateService();
      final result = await service.check(
        _currentVersion,
        currentBuild: int.tryParse(_buildNumber),
      );
      if (!mounted) return;
      setState(() {
        _release = result.release;
        _state = result.updateAvailable
            ? _UpdateUiState.available
            : _UpdateUiState.current;
        _message = result.updateAvailable
            ? tr(
                'settings.update.status.available',
                args: {
                  'appName': _applicationName,
                  'version': result.release!.displayVersion,
                },
              )
            : tr('settings.update.status.current');
      });
    } on Object catch (error) {
      _showError(error);
    }
  }

  Future<void> _download() async {
    final release = _release;
    if (release == null || !release.canDownloadInApp || _busy) return;
    final cancellation = DesktopUpdateCancellation();
    setState(() {
      _downloadCancellation = cancellation;
      _state = _UpdateUiState.downloading;
      _progress = null;
      _message = tr('settings.update.status.preparingDownload');
      _messageIsError = false;
    });
    try {
      final download = await _service!.download(
        release,
        cancellation: cancellation,
        onStage: (stage) {
          if (!mounted || cancellation.isCancelled) return;
          setState(() {
            _message = tr(switch (stage) {
              DesktopUpdateDownloadStage.checkingChecksums =>
                'settings.update.status.checkingChecksums',
              DesktopUpdateDownloadStage.downloading =>
                'settings.update.action.downloading',
              DesktopUpdateDownloadStage.verifying =>
                'settings.update.status.verifyingChecksum',
            });
          });
        },
        onProgress: (received, total) {
          if (!mounted || cancellation.isCancelled) return;
          setState(() {
            _progress = total > 0 ? (received / total).clamp(0, 1) : null;
          });
        },
      );
      if (!mounted || cancellation.isCancelled) {
        await download.discard();
        if (mounted) _showDownloadCancelled();
        return;
      }
      setState(() {
        _downloaded = download;
        _handedToInstaller = false;
        _state = _UpdateUiState.ready;
        _progress = 1;
        _message = tr('settings.update.status.downloadVerified');
      });
    } on DesktopUpdateDownloadCancelled {
      if (mounted) _showDownloadCancelled();
    } on Object catch (error) {
      _showError(error, recovery: _UpdateUiState.available);
    } finally {
      _downloadCancellation = null;
    }
  }

  void _showDownloadCancelled() {
    setState(() {
      _state = _UpdateUiState.available;
      _progress = null;
      _message = tr('settings.update.status.cancelled');
    });
  }

  void _cancelDownload() {
    setState(() => _downloadCancellation?.cancel());
  }

  Future<void> _discardDownload() async {
    final download = _downloaded;
    if (_busy || download == null) return;
    final retained = _handedToInstaller;
    setState(() {
      _downloaded = null;
      _discarding = true;
    });
    try {
      if (!retained) await download.discard();
      if (!mounted) return;
      setState(() {
        _handedToInstaller = false;
        _state = _UpdateUiState.available;
        _progress = null;
        _message = null;
        _messageIsError = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      _downloaded = download;
      _showError(error, recovery: _UpdateUiState.ready);
    } finally {
      if (mounted) setState(() => _discarding = false);
    }
  }

  Future<void> _openUpdateLink(Uri uri) async {
    try {
      await _service!.openInBrowser(uri);
    } on Object catch (error) {
      _showError(error, recovery: _state);
    }
  }

  Future<void> _install() async {
    final release = _release;
    final download = _downloaded;
    if (release == null || download == null || _busy) return;
    final previouslyHandedOff = _handedToInstaller;
    setState(() {
      _state = _UpdateUiState.installing;
      _handedToInstaller = true;
      _messageIsError = false;
      _message = tr(
        'settings.update.status.installing',
        fallback: 'Installing the update...',
      );
    });
    try {
      final disposition = await _service!.installVerified(
        download,
        release.asset.kind,
      );
      if (disposition == DesktopUpdateInstallDisposition.restartRequired) {
        unawaited(_discardSafely(download));
      }
      if (!mounted) return;
      if (disposition == DesktopUpdateInstallDisposition.installerLaunched) {
        setState(() {
          _state = _UpdateUiState.ready;
          _message = tr(
            'settings.update.status.installerLaunched',
            fallback: 'The installer is open. Follow its instructions to finish updating.',
          );
        });
        return;
      }
      final packageInstalled =
          disposition == DesktopUpdateInstallDisposition.restartRequired;
      setState(() {
        _installDisposition = disposition;
        _state = _UpdateUiState.restartPending;
        _message = tr(
          packageInstalled
              ? 'settings.update.status.installed'
              : 'settings.update.status.readyToRestart',
          fallback: packageInstalled
              ? 'Update installed successfully. Restart {appName} to use the new version.'
              : 'Update ready. Restart {appName} to finish applying it.',
          args: {'appName': _applicationName},
        );
      });
      final restart = await showNautermDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateInstalledDialog(
          version: release.displayVersion,
          packageInstalled: packageInstalled,
          applicationName: _applicationName,
        ),
      );
      if (restart == true && mounted) {
        await _restartAfterUpdate();
      }
    } on Object catch (error) {
      _handedToInstaller = previouslyHandedOff;
      if (!mounted) {
        if (!previouslyHandedOff) await _discardSafely(download);
        return;
      }
      _showError(
        error,
        recovery: _installDisposition == null
            ? _UpdateUiState.ready
            : _UpdateUiState.restartPending,
      );
    }
  }

  Future<void> _restartAfterUpdate() async {
    final disposition = _installDisposition;
    if (disposition == null || _restarting) return;
    setState(() => _restarting = true);
    final completed = Completer<void>();
    final showProgress = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      unawaited(
        showNautermDialog<void>(
          context: context,
          barrierDismissible: false,
          dismissWhen: completed.future,
          builder: (_) => const _SyncDialogFrame(
            icon: LucideIcons.refreshCw,
            title: 'settings.exit.finishing',
            subtitle: 'settings.exit.continueMainWindow',
            width: 360,
            canClose: false,
            child: Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
        ),
      );
    });
    try {
      await restartNautermApplication(
        launchInstalledExecutable:
            disposition == DesktopUpdateInstallDisposition.restartRequired,
      );
    } on Object catch (error) {
      _showError(error, recovery: _UpdateUiState.restartPending);
    } finally {
      showProgress.cancel();
      completed.complete();
      if (mounted) setState(() => _restarting = false);
    }
  }

  void _showError(
    Object error, {
    _UpdateUiState recovery = _UpdateUiState.error,
  }) {
    if (!mounted) return;
    setState(() {
      _state = recovery;
      _messageIsError = true;
      _progress = null;
      _message = switch (error) {
        PlatformException(code: 'sparkle_not_configured') => tr(
          'settings.update.sparkle.notConfigured',
        ),
        DesktopUpdateException(:final message) => message,
        _ => tr('settings.update.error.failed', args: {'error': error}),
      };
    });
  }

  Future<void> _openGithubRepository() async {
    try {
      if (Platform.isMacOS) {
        await Process.start('open', [
          _githubRepositoryUrl,
        ], mode: ProcessStartMode.detached);
      } else if (Platform.isWindows) {
        await Process.start('rundll32', [
          'url.dll,FileProtocolHandler',
          _githubRepositoryUrl,
        ], mode: ProcessStartMode.detached);
      } else {
        await Process.start('xdg-open', [
          _githubRepositoryUrl,
        ], mode: ProcessStartMode.detached);
      }
    } on Object catch (error) {
      debugPrint('Unable to open GitHub repository: $error');
    }
  }

  Future<void> _showThirdPartyLicenses() async {
    await showNautermDialog<void>(
      context: context,
      builder: (_) => _ThirdPartyLicensesDialog(
        applicationVersion: _buildNumber.isEmpty || _buildNumber == '...'
            ? _currentVersion
            : '$_currentVersion ($_buildNumber)',
      ),
    );
  }

  @override
  void dispose() {
    _downloadCancellation?.cancel();
    if (_downloaded case final download? when !_handedToInstaller) {
      unawaited(_discardSafely(download));
    }
    _service?.close();
    super.dispose();
  }

  Future<void> _discardSafely(VerifiedDesktopUpdate download) async {
    try {
      await download.discard();
    } on Object catch (error, stackTrace) {
      NautermLog.warning(
        'update',
        'Unable to remove a staged update package.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final settingsState = context
        .findAncestorStateOfType<_SettingsPanelState>()!;
    return Scrollbar(
      controller: settingsState._contentScrollController,
      thumbVisibility: true,
      child: ListView(
        controller: settingsState._contentScrollController,
        padding: _settingsContentPadding(context),
        children: [
          Text(
            _aboutTitle(_applicationName),
            style: TextStyle(
              color: _text,
              fontSize: 20,
              height: 1.4,
              fontWeight: NautermFontWeights.semibold,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            tr(
              'settings.pages.about.description',
              fallback: 'Version, build, platform, licenses, and updates.',
            ),
            style: TextStyle(color: _mutedText, fontSize: 12),
          ),
          const SizedBox(height: 30),
          _SettingsSection(
            icon: LucideIcons.info,
            title: 'Application',
            localizationKey: 'common.label.application',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _settingsContentMaxWidth,
              ),
              child: Column(
                children: [
                  _SettingsRow(
                    title: 'common.label.version',
                    subtitle: 'settings.label.releaseChannelStable',
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        _currentVersion,
                        key: const ValueKey('settings-update-current-version'),
                        style: TextStyle(
                          color: _text,
                          fontSize: 14,
                          fontWeight: NautermFontWeights.medium,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _SettingsRow(
                    title: 'common.label.build',
                    subtitle: _packageName,
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        _buildNumber,
                        key: const ValueKey('settings-about-build-number'),
                        style: TextStyle(color: _text, fontSize: 13),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _SettingsRow(
                    title: 'common.label.platform',
                    subtitle: 'settings.label.currentPlatformArchitecture',
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        _platformName,
                        key: const ValueKey('settings-about-platform'),
                        style: TextStyle(color: _text, fontSize: 13),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _SettingsRow(
                    title: 'settings.label.repositoryUrl',
                    subtitle: _githubRepositoryUrl,
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: _SettingsOutlineButton(
                        key: const ValueKey('settings-about-github'),
                        label: 'settings.label.openGithub',
                        onTap: _openGithubRepository,
                      ),
                    ),
                  ),
                  if (release != null) ...[
                    const SizedBox(height: 18),
                    _SettingsRow(
                      title: 'settings.label.availableVersion',
                      subtitle: release.asset.name,
                      trailing: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          release.displayVersion,
                          style: TextStyle(color: _primary, fontSize: 14),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 30),
          _SettingsSection(
            icon: LucideIcons.scale,
            title: 'License',
            localizationKey: 'common.label.license',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _settingsContentMaxWidth,
              ),
              child: Column(
                children: [
                  _SettingsRow(
                    title: 'settings.label.sourceLicense',
                    subtitle: 'settings.about.license.help',
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        tr(
                          'settings.label.mitCommonsClause',
                          fallback: 'MIT + Commons Clause',
                        ),
                        style: TextStyle(color: _mutedText, fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _SettingsRow(
                    title: 'settings.label.thirdPartyLicenses',
                    subtitle: 'settings.about.licenses.description',
                    trailing: Align(
                      alignment: Alignment.centerRight,
                      child: _SettingsOutlineButton(
                        key: const ValueKey(
                          'settings-about-third-party-licenses',
                        ),
                        label: 'common.label.view',
                        onTap: _showThirdPartyLicenses,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 30),
          _SettingsSection(
            icon: LucideIcons.download,
            title: 'Update',
            localizationKey: 'common.action.update',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _settingsContentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_updateMode case final mode?) ...[
                    _SettingsRow(
                      title: 'Automatic Updates',
                      subtitle: switch (mode) {
                        DesktopUpdateMode.installOnQuit
                            when _sparkleConfigured == true =>
                          'settings.update.automatic.installOnQuit.description',
                        DesktopUpdateMode.installOnQuit ||
                        DesktopUpdateMode.download =>
                          'settings.update.automatic.download.description',
                        _ => 'settings.update.automatic.description',
                      },
                      labelLocalizationKey: 'settings.update.automatic.label',
                      trailing: IgnorePointer(
                        ignoring: _savingUpdateMode,
                        child: _SettingsSelect(
                          label: 'settings.update.automatic.label',
                          showLabel: false,
                          value:
                              mode == DesktopUpdateMode.installOnQuit &&
                                  _sparkleConfigured != true
                              ? DesktopUpdateMode.download.name
                              : mode.name,
                          values: DesktopUpdateMode.values
                              .where(
                                (mode) =>
                                    mode != DesktopUpdateMode.installOnQuit ||
                                    _sparkleConfigured == true,
                              )
                              .map((mode) => mode.name)
                              .toList(),
                          format: (value) =>
                              context.tr('settings.update.automatic.$value'),
                          onChanged: (value) => unawaited(
                            _saveUpdateMode(
                              DesktopUpdateMode.values.byName(value),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_usesSparkle) ...[
                    Text(
                      context.tr(
                        'settings.update.sparkle.managed',
                        fallback: 'Sparkle handles manual update checks.',
                      ),
                      style: TextStyle(color: _mutedText, fontSize: 12),
                    ),
                    if (_sparkleConfigured == false) ...[
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          'settings.update.sparkle.notConfigured',
                          fallback: 'This build does not include a Sparkle update feed and public key.',
                        ),
                        style: TextStyle(color: _mutedText, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 14),
                  ],
                  if (_progress != null ||
                      _state == _UpdateUiState.downloading) ...[
                    LinearProgressIndicator(
                      value: _progress,
                      minHeight: 4,
                      color: _primary,
                      backgroundColor: _softOutline,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_message != null) ...[
                    Text(
                      _message!,
                      key: const ValueKey('settings-update-status'),
                      style: TextStyle(
                        color: _messageIsError
                            ? const Color(0xffdc2626)
                            : _mutedText,
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (release != null && !release.canDownloadInApp) ...[
                    Text(
                      context.tr('settings.update.status.browserOnly'),
                      style: TextStyle(color: _mutedText, fontSize: 12),
                    ),
                    const SizedBox(height: 14),
                  ],
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (release != null) ...[
                        _SettingsOutlineButton(
                          label: 'settings.update.action.releaseDetails',
                          onTap: _busy
                              ? null
                              : () => _openUpdateLink(release.releaseUri),
                        ),
                        _SettingsOutlineButton(
                          label: 'settings.update.action.downloadInBrowser',
                          onTap: _busy
                              ? null
                              : () =>
                                    _openUpdateLink(release.asset.downloadUri),
                        ),
                      ],
                      if (_state == _UpdateUiState.downloading)
                        _SettingsOutlineButton(
                          label: 'settings.update.action.cancelDownload',
                          onTap: _downloadCancellation?.isCancelled == false
                              ? _cancelDownload
                              : null,
                        ),
                      if (_state == _UpdateUiState.ready)
                        _SettingsOutlineButton(
                          label: _handedToInstaller
                              ? 'common.action.dismiss'
                              : 'settings.update.action.discardDownload',
                          onTap: _busy ? null : _discardDownload,
                        ),
                      _SettingsOutlineButton(
                        key: const ValueKey('settings-update-action'),
                        onTap:
                            _busy ||
                                (_usesSparkle && _sparkleConfigured != true)
                            ? null
                            : switch (_state) {
                                _UpdateUiState.available
                                    when release?.canDownloadInApp == true =>
                                  _download,
                                _UpdateUiState.ready => _install,
                                _UpdateUiState.restartPending =>
                                  _restartAfterUpdate,
                                _ => _check,
                              },
                        leading: _busy
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                _state == _UpdateUiState.ready
                                    ? LucideIcons.packageOpen
                                    : _state == _UpdateUiState.restartPending
                                    ? LucideIcons.refreshCw
                                    : _state == _UpdateUiState.available &&
                                          release?.canDownloadInApp == true
                                    ? LucideIcons.download
                                    : LucideIcons.refreshCw,
                                size: 15,
                              ),
                        label: switch (_state) {
                          _UpdateUiState.checking => tr(
                            'settings.update.action.checking',
                            fallback: 'Checking for updates…',
                          ),
                          _UpdateUiState.downloading => tr(
                            'settings.update.action.downloading',
                            fallback: 'Downloading...',
                          ),
                          _UpdateUiState.installing => tr(
                            'settings.update.action.installing',
                            fallback: 'Installing...',
                          ),
                          _UpdateUiState.available
                              when release?.canDownloadInApp == true =>
                            tr(
                              'settings.update.action.download',
                              fallback: 'Download update',
                            ),
                          _UpdateUiState.ready
                              when release?.asset.kind ==
                                  DesktopUpdateAssetKind.windowsInstaller =>
                            tr(
                              'settings.update.action.openVerifiedPackage',
                              fallback: 'Open verified package',
                            ),
                          _UpdateUiState.ready => tr(
                            'settings.update.action.install',
                          ),
                          _UpdateUiState.restartPending => tr(
                            'settings.update.action.restart',
                            fallback: 'Restart {appName}',
                            args: {'appName': _applicationName},
                          ),
                          _ => tr(
                            'settings.update.action.check',
                            fallback: 'Check for updates',
                          ),
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (release != null && release.notes.trim().isNotEmpty) ...[
            const SizedBox(height: 30),
            _SettingsSection(
              icon: LucideIcons.scrollText,
              title: 'Release Notes',
              localizationKey: 'settings.label.releaseNotes',
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: _settingsContentMaxWidth,
                ),
                child: SelectableText(
                  release.notes.trim(),
                  maxLines: 12,
                  style: TextStyle(
                    color: _mutedText,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UpdateInstalledDialog extends StatelessWidget {
  const _UpdateInstalledDialog({
    required this.version,
    required this.packageInstalled,
    required this.applicationName,
  });

  final String version;
  final bool packageInstalled;
  final String applicationName;

  @override
  Widget build(BuildContext context) {
    return _SyncDialogFrame(
      icon: LucideIcons.circleCheck,
      title: packageInstalled
          ? 'settings.update.dialog.installed.title'
          : 'settings.update.dialog.ready.title',
      subtitle: packageInstalled
          ? 'settings.update.dialog.installed.subtitle'
          : 'settings.update.dialog.ready.subtitle',
      width: 430,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              packageInstalled
                  ? 'settings.update.dialog.installed.description'
                  : 'settings.update.dialog.ready.description',
              fallback: packageInstalled
                  ? '{appName} {version} was installed successfully. Restart now to use the new version.'
                  : '{appName} {version} is ready. Restart now to replace the current AppImage and launch the update.',
              args: {'appName': applicationName, 'version': version},
            ),
            style: TextStyle(color: _mutedText, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              _SettingsOutlineButton(
                label: tr('settings.update.action.later', fallback: 'Later'),
                onTap: () => Navigator.of(context).pop(false),
              ),
              _SettingsOutlineButton(
                key: const ValueKey('settings-update-restart-now'),
                label: tr(
                  'settings.update.action.restart',
                  fallback: 'Restart {appName}',
                  args: {'appName': applicationName},
                ),
                onTap: () => Navigator.of(context).pop(true),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String get _platformName {
  final name = switch (Platform.operatingSystem) {
    'macos' => 'macOS',
    'windows' => 'Windows',
    'linux' => 'Linux',
    final other => other,
  };
  final abi = Abi.current().toString();
  final architecture = switch (abi.substring(abi.indexOf('_') + 1)) {
    'arm64' => 'aarch64',
    'x64' => 'x86_64',
    final other => other,
  };
  return '$name · $architecture';
}

class _ThirdPartyLicenseRecord {
  _ThirdPartyLicenseRecord(this.body);

  final String body;
  final Set<String> packages = {};
}

class _ThirdPartyPackageRecord {
  _ThirdPartyPackageRecord(this.packageName);

  final String packageName;
  final List<_ThirdPartyLicenseRecord> licenses = [];
}

class _ThirdPartyLicensesDialog extends StatefulWidget {
  const _ThirdPartyLicensesDialog({required this.applicationVersion});

  final String applicationVersion;

  @override
  State<_ThirdPartyLicensesDialog> createState() =>
      _ThirdPartyLicensesDialogState();
}

class _ThirdPartyLicensesDialogState extends State<_ThirdPartyLicensesDialog> {
  final TextEditingController _searchController = TextEditingController();
  List<_ThirdPartyPackageRecord> _records = const [];
  String? _selectedPackage;
  String _query = '';
  bool _loading = true;

  List<_ThirdPartyPackageRecord> get _filteredRecords {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _records;
    return _records
        .where((record) => record.packageName.toLowerCase().contains(query))
        .toList(growable: false);
  }

  _ThirdPartyPackageRecord? get _selectedRecord {
    final records = _filteredRecords;
    if (records.isEmpty) return null;
    for (final record in records) {
      if (record.packageName == _selectedPackage) return record;
    }
    return records.first;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadLicenses());
  }

  Future<void> _loadLicenses() async {
    final grouped = <String, _ThirdPartyLicenseRecord>{};
    await for (final entry in LicenseRegistry.licenses) {
      final body = entry.paragraphs
          .map((paragraph) => paragraph.text.trim())
          .where((text) => text.isNotEmpty)
          .join('\n\n');
      if (body.isEmpty) continue;
      final record = grouped.putIfAbsent(
        body,
        () => _ThirdPartyLicenseRecord(body),
      );
      record.packages.addAll(
        entry.packages
            .map((package) => package.trim())
            .where((package) => package.isNotEmpty),
      );
    }
    final packages = <String, _ThirdPartyPackageRecord>{};
    for (final license in grouped.values) {
      for (final packageName in license.packages) {
        packages
            .putIfAbsent(
              packageName,
              () => _ThirdPartyPackageRecord(packageName),
            )
            .licenses
            .add(license);
      }
    }
    final records = packages.values.toList()
      ..sort(
        (left, right) => left.packageName.toLowerCase().compareTo(
          right.packageName.toLowerCase(),
        ),
      );
    if (!mounted) return;
    setState(() {
      _records = records;
      _selectedPackage = records.firstOrNull?.packageName;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final width = math.min(viewport.width - 48, 840.0);
    final height = math.min(viewport.height - 48, 680.0);
    final filteredRecords = _filteredRecords;
    final selectedRecord = _selectedRecord;
    return Dialog(
      key: const ValueKey('third-party-license-browser'),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _softOutline),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: _settingsDark ? 0.38 : 0.14,
                ),
                blurRadius: 24,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: _buildSearchField(),
                ),
                Divider(height: 1, color: _softOutline),
                Expanded(
                  child: _loading
                      ? Center(
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: context.tr(
                                'settings.about.licenses.loading',
                              ),
                            ),
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: math.min(235, width * 0.34),
                              child: _buildPackageList(filteredRecords),
                            ),
                            VerticalDivider(width: 1, color: _softOutline),
                            Expanded(child: _buildLicenseBody(selectedRecord)),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 10, 8, 9),
      decoration: BoxDecoration(
        color: _surfaceContainer,
        border: Border(bottom: BorderSide(color: _softOutline)),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _primary.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(LucideIcons.scale, size: 14, color: _primary),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(
                    'settings.label.thirdPartyLicenses',
                    fallback: 'Third-party licenses',
                  ),
                  style: TextStyle(
                    color: _text,
                    fontSize: 14,
                    fontWeight: NautermFontWeights.semibold,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  tr('Nauterm ${widget.applicationVersion}'),
                  style: TextStyle(color: _mutedText, fontSize: 10),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('common.action.close', fallback: 'Close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(LucideIcons.x, size: 15),
            color: _mutedText,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              hoverColor: _softOutline,
              highlightColor: _softOutline,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return SizedBox(
      height: 32,
      child: TextField(
        key: const ValueKey('third-party-license-search'),
        controller: _searchController,
        autofocus: true,
        onChanged: (value) => setState(() {
          _query = value;
          _selectedPackage = null;
        }),
        style: TextStyle(color: _text, fontSize: 12),
        cursorColor: _primary,
        decoration: InputDecoration(
          hintText: tr(
            'settings.search.packages.hint',
            fallback: 'Search packages…',
          ),
          hintStyle: TextStyle(color: _faintText, fontSize: 12),
          prefixIcon: Icon(LucideIcons.search, size: 15, color: _faintText),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: 32,
          ),
          isDense: true,
          filled: true,
          fillColor: _surfaceContainer,
          contentPadding: const EdgeInsets.fromLTRB(0, 8, 10, 8),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: BorderSide(color: _softOutline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(7),
            borderSide: BorderSide(color: _primary),
          ),
        ),
      ),
    );
  }

  Widget _buildPackageList(List<_ThirdPartyPackageRecord> records) {
    if (records.isEmpty) {
      return Center(
        child: Text(
          tr(
            'settings.about.licenses.noMatches',
            fallback: 'No matching packages.',
          ),
          style: TextStyle(color: _mutedText, fontSize: 12),
        ),
      );
    }
    final selectedPackage = _selectedRecord?.packageName;
    return ListView.builder(
      key: const ValueKey('third-party-license-package-list'),
      padding: const EdgeInsets.all(8),
      itemCount: records.length,
      itemBuilder: (context, index) {
        final record = records[index];
        final selected = record.packageName == selectedPackage;
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            color: selected
                ? _primary.withValues(alpha: 0.09)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            child: InkWell(
              key: ValueKey('third-party-license-${record.packageName}'),
              borderRadius: BorderRadius.circular(7),
              onTap: () => setState(() {
                _selectedPackage = record.packageName;
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        record.packageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? _primary : _text,
                          fontSize: 12,
                          fontWeight: selected
                              ? NautermFontWeights.semibold
                              : NautermFontWeights.regular,
                        ),
                      ),
                    ),
                    if (record.licenses.length > 1)
                      Text(
                        tr('${record.licenses.length}'),
                        style: TextStyle(color: _faintText, fontSize: 10),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLicenseBody(_ThirdPartyPackageRecord? record) {
    if (record == null) {
      return Center(
        child: Text(
          tr(
            'settings.about.licenses.selectPrompt',
            fallback: 'Select a package to view its licenses.',
          ),
          style: TextStyle(color: _mutedText, fontSize: 12),
        ),
      );
    }
    return Column(
      key: const ValueKey('third-party-license-detail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
          child: Text(
            record.packageName,
            style: TextStyle(
              color: _text,
              fontSize: 14,
              fontWeight: NautermFontWeights.semibold,
            ),
          ),
        ),
        if (record.licenses.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Text(
              tr('${record.licenses.length} license notices'),
              style: TextStyle(color: _mutedText, fontSize: 11, height: 1.35),
            ),
          ),
        Divider(height: 1, color: _softOutline),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(18),
            itemCount: record.licenses.length,
            separatorBuilder: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Divider(height: 1, color: _softOutline),
            ),
            itemBuilder: (context, index) {
              return Semantics(
                label: context.tr('settings.about.licenses.text.label'),
                child: SelectableText(
                  record.licenses[index].body,
                  style: TextStyle(
                    color: _mutedText,
                    fontFamily: 'monospace',
                    fontSize: 11,
                    height: 1.5,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
