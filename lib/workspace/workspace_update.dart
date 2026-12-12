part of 'nauterm_workspace.dart';

extension _StartupUpdateActions on StartupUpdateNotice {
  bool get canRestartToUpdate =>
      phase == StartupUpdatePhase.installOnQuit ||
      ((phase == StartupUpdatePhase.ready ||
              phase == StartupUpdatePhase.installFailed) &&
          release.asset.kind == DesktopUpdateAssetKind.macosAppArchive);
}

extension _StartupUpdatePresentation on StartupUpdatePhase {
  String get statusKey => switch (this) {
    StartupUpdatePhase.available => 'settings.update.status.available',
    StartupUpdatePhase.preparing => 'settings.update.status.checkingChecksums',
    StartupUpdatePhase.verifying => 'settings.update.status.verifyingChecksum',
    StartupUpdatePhase.downloading => 'update.startup.downloading',
    StartupUpdatePhase.ready => 'settings.update.status.downloadVerified',
    StartupUpdatePhase.installOnQuit => 'update.startup.installOnQuit',
    StartupUpdatePhase.installing => 'settings.update.status.installing',
    StartupUpdatePhase.restartRequired =>
      'settings.update.status.readyToRestart',
    StartupUpdatePhase.installerLaunched =>
      'settings.update.status.installerLaunched',
    StartupUpdatePhase.downloadFailed => 'update.startup.downloadFailed',
    StartupUpdatePhase.installFailed => 'update.startup.error',
  };

  bool get transferring => switch (this) {
    StartupUpdatePhase.preparing ||
    StartupUpdatePhase.downloading ||
    StartupUpdatePhase.verifying => true,
    _ => false,
  };

  IconData get icon => switch (this) {
    StartupUpdatePhase.ready ||
    StartupUpdatePhase.installOnQuit ||
    StartupUpdatePhase.restartRequired ||
    StartupUpdatePhase.installerLaunched => LucideIcons.circleCheck,
    StartupUpdatePhase.downloadFailed ||
    StartupUpdatePhase.installFailed => LucideIcons.circleAlert,
    _ => LucideIcons.arrowDownToLine,
  };
}

extension _WorkspaceUpdate on _NautermWorkspaceState {
  Future<void> _showUpdateDetails() async {
    final notice = _updateNotice;
    if (notice == null || _updateDialogNotice != null) return;
    final details = ValueNotifier<StartupUpdateNotice?>(notice);
    _updateDialogNotice = details;
    try {
      await _showWorkspaceDialog<void>(
        builder: (_) => ValueListenableBuilder(
          valueListenable: details,
          builder: (_, value, _) =>
              _WorkspaceUpdateDialog(notice: value ?? notice),
        ),
      );
    } finally {
      _updateDialogNotice = null;
      details.dispose();
    }
  }
}

class _WorkspaceUpdateDialog extends StatelessWidget {
  const _WorkspaceUpdateDialog({required this.notice});
  final StartupUpdateNotice notice;

  @override
  Widget build(BuildContext context) {
    final release = notice.release;
    final phase = notice.phase;
    final action = switch (phase) {
      StartupUpdatePhase.available when release.canDownloadInApp =>
        'settings.update.action.download',
      StartupUpdatePhase.ready => switch (release.asset.kind) {
        DesktopUpdateAssetKind.macosAppArchive =>
          'update.startup.restartToUpdate',
        DesktopUpdateAssetKind.macosDiskImage ||
        DesktopUpdateAssetKind.windowsInstaller =>
          'settings.update.action.openVerifiedPackage',
        _ => 'settings.update.action.install',
      },
      StartupUpdatePhase.restartRequired => 'settings.update.action.restart',
      StartupUpdatePhase.installOnQuit => 'update.startup.restartToUpdate',
      StartupUpdatePhase.installFailed ||
      StartupUpdatePhase.downloadFailed => 'common.action.retry',
      _ => null,
    };
    return _WorkspaceDialogFrame(
      width: 510,
      title: Text(context.tr('update.startup.details')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'settings.update.status.available',
              args: {'version': release.displayVersion},
            ),
            style: const TextStyle(fontWeight: NautermFontWeights.medium),
          ),
          if (phase == StartupUpdatePhase.available &&
              !release.canDownloadInApp)
            Text(context.tr('settings.update.status.browserOnly')),
          if (phase != StartupUpdatePhase.available)
            Text(
              context.tr(
                phase.statusKey,
                args: {'version': release.displayVersion},
              ),
            ),
          if (phase.transferring) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: notice.progress, minHeight: 4),
          ],
          if (notice.error case final error?) ...[
            const SizedBox(height: 8),
            Text(error, style: TextStyle(color: _mutedText)),
          ],
          if (release.notes.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: SelectableText(
                  release.notes.trim(),
                  style: TextStyle(
                    color: _mutedText,
                    fontSize: NautermFontSizes.body,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      actions: [
        _WorkspaceButton(
          label: context.tr('settings.update.action.releaseDetails'),
          variant: _WorkspaceButtonVariant.text,
          onPressed: notice.onReleaseDetails,
        ),
        _WorkspaceButton(
          label: context.tr('common.action.close'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (phase == StartupUpdatePhase.available ||
            phase == StartupUpdatePhase.downloadFailed)
          _WorkspaceButton(
            label: context.tr('update.startup.action.skip'),
            variant: _WorkspaceButtonVariant.text,
            onPressed: () {
              notice.onSkip();
              Navigator.of(context).pop();
            },
          ),
        if (action != null)
          _WorkspaceButton(
            label: context.tr(action),
            type: _WorkspaceButtonType.primary,
            onPressed: () {
              if (notice.canRestartToUpdate) {
                Navigator.of(context).pop();
              }
              notice.onUpdate();
            },
          ),
      ],
    );
  }
}
