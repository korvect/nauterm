import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app/nauterm_log.dart';
import '../data/nauterm_config.dart';
import 'desktop_update.dart';

enum StartupUpdatePhase {
  available,
  preparing,
  downloading,
  verifying,
  ready,
  installing,
  restartRequired,
  installerLaunched,
  downloadFailed,
  installFailed,
}

@immutable
class StartupUpdateNotice {
  const StartupUpdateNotice({
    required this.release,
    required this.phase,
    required this.onUpdate,
    required this.onSkip,
    required this.onReleaseDetails,
    this.progress,
    this.error,
  });

  final DesktopUpdateRelease release;
  String get version => release.displayVersion;
  final StartupUpdatePhase phase;
  final double? progress;
  final String? error;
  final VoidCallback onUpdate;
  final VoidCallback onSkip;
  final VoidCallback onReleaseDetails;
}

typedef StartupUpdateNoticeSink = void Function(StartupUpdateNotice? notice);
typedef SkippedUpdateVersionLoader = Future<String?> Function();
typedef SkippedUpdateVersionSaver = Future<void> Function(String version);
typedef NautermUpdateRestarter = Future<void> Function(
  DesktopUpdateInstallDisposition disposition,
);

class StartupUpdateCoordinator {
  StartupUpdateCoordinator({
    required this._showNotice,
    required this._loadSkippedVersion,
    required this._saveSkippedVersion,
    required this._restart,
    this._service,
    Future<PackageInfo> Function()? loadPackageInfo,
  }) : _loadPackageInfo = loadPackageInfo ?? PackageInfo.fromPlatform;

  final StartupUpdateNoticeSink _showNotice;
  final SkippedUpdateVersionLoader _loadSkippedVersion;
  final SkippedUpdateVersionSaver _saveSkippedVersion;
  final NautermUpdateRestarter _restart;
  final Future<PackageInfo> Function() _loadPackageInfo;
  DesktopUpdateService? _service;
  DesktopUpdateRelease? _release;
  VerifiedDesktopUpdate? _download;
  DesktopUpdateCancellation? _downloadCancellation;
  DesktopUpdateInstallDisposition? _installDisposition;
  StartupUpdatePhase? _phase;
  DesktopUpdateMode _mode = DesktopUpdateMode.manual;
  Timer? _timer;
  bool _checking = false;
  bool _checkPending = false;
  bool _busy = false;
  bool _closed = false;

  Future<void> checkAtStartup({
    DesktopUpdateMode mode = DesktopUpdateMode.check,
  }) async {
    if (_closed || mode == _mode) return;
    _mode = mode;
    _timer?.cancel();
    _timer = null;
    if (mode == DesktopUpdateMode.manual) return;
    _timer = Timer.periodic(
      const Duration(days: 1),
      (_) => unawaited(_check()),
    );
    if (mode == DesktopUpdateMode.download &&
        _phase == StartupUpdatePhase.available &&
        _release?.canDownloadInApp == true) {
      unawaited(update());
    }
    await _check();
  }

  Future<void> _check() async {
    if (_closed || _mode == DesktopUpdateMode.manual) return;
    if (_checking || _busy) {
      _checkPending = true;
      return;
    }
    if (_installDisposition != null) return;
    _checking = true;
    try {
      final info = await _loadPackageInfo();
      if (_closed || _mode == DesktopUpdateMode.manual) return;
      final service = _service ??= DesktopUpdateService();
      final result = await service.check(
        info.version,
        currentBuild: int.tryParse(info.buildNumber),
      );
      final release = result.release;
      final currentRelease = _release;
      if (_closed ||
          _busy ||
          _mode == DesktopUpdateMode.manual ||
          release == null ||
          (currentRelease != null &&
              !release.isNewerThan(
                currentRelease.version,
                currentRelease.buildNumber,
              ))) {
        return;
      }
      final skippedVersion = await _loadSkippedVersion();
      if (_closed || _busy || _mode == DesktopUpdateMode.manual) return;
      if (skippedVersion == release.version ||
          skippedVersion == release.identifier) {
        return;
      }
      final previous = _download;
      _download = null;
      if (previous != null) unawaited(_discard(previous));
      _release = release;
      _emit(StartupUpdatePhase.available);
      if (_mode == DesktopUpdateMode.download && release.canDownloadInApp) {
        unawaited(update());
      }
    } on Object catch (error, stackTrace) {
      if (!_closed) {
        NautermLog.warning(
          'update',
          'Automatic update check failed.',
          error: error,
          stackTrace: stackTrace,
        );
      }
    } finally {
      _checking = false;
      _checkIfPending();
    }
  }

  void _checkIfPending() {
    if (_checking || _busy || !_checkPending) return;
    _checkPending = false;
    unawaited(_check());
  }

  Future<void> update() async {
    final release = _release;
    if (_closed || release == null || !release.canDownloadInApp || _busy) {
      return;
    }
    if (_phase == StartupUpdatePhase.installerLaunched) return;
    _busy = true;
    final installing = _download != null || _installDisposition != null;
    try {
      if (_installDisposition case final disposition?) {
        await _restart(disposition);
      } else if (_download case final download?) {
        _emit(StartupUpdatePhase.installing);
        final disposition = await _service!.installVerified(
          download,
          release.asset.kind,
        );
        _download = null;
        switch (disposition) {
          case DesktopUpdateInstallDisposition.installerLaunched:
            _emit(StartupUpdatePhase.installerLaunched);
          case DesktopUpdateInstallDisposition.restartRequired:
            unawaited(_discard(download));
            _installDisposition = disposition;
            _emit(StartupUpdatePhase.restartRequired);
          case DesktopUpdateInstallDisposition.relaunchOnQuit:
            _installDisposition = disposition;
            _emit(StartupUpdatePhase.restartRequired);
        }
      } else {
        final cancellation = DesktopUpdateCancellation();
        _downloadCancellation = cancellation;
        double? lastProgress = 0;
        final download = await _service!.download(
          release,
          cancellation: cancellation,
          onStage: (stage) {
            switch (stage) {
              case DesktopUpdateDownloadStage.checkingChecksums:
                _emit(StartupUpdatePhase.preparing);
              case DesktopUpdateDownloadStage.downloading:
                _emit(StartupUpdatePhase.downloading, progress: 0);
              case DesktopUpdateDownloadStage.verifying:
                _emit(StartupUpdatePhase.verifying);
            }
          },
          onProgress: (received, total) {
            final progress = total > 0
                ? (received / total).clamp(0.0, 1.0)
                : null;
            if (lastProgress == progress ||
                (progress != null &&
                    lastProgress != null &&
                    progress < 1 &&
                    progress - lastProgress! < 0.01)) {
              return;
            }
            lastProgress = progress;
            _emit(StartupUpdatePhase.downloading, progress: progress);
          },
        );
        if (_closed || cancellation.isCancelled) {
          unawaited(_discard(download));
          return;
        }
        _download = download;
        _emit(StartupUpdatePhase.ready);
      }
    } on DesktopUpdateDownloadCancelled {
      return;
    } on Object catch (error, stackTrace) {
      if (_closed) return;
      NautermLog.warning(
        'update',
        installing ? 'Update installation failed.' : 'Update download failed.',
        error: error,
        stackTrace: stackTrace,
      );
      _emit(
        installing
            ? StartupUpdatePhase.installFailed
            : StartupUpdatePhase.downloadFailed,
        error: error.toString(),
      );
    } finally {
      _downloadCancellation = null;
      _busy = false;
      if ((_closed ? _download : null) case final download?) {
        _download = null;
        unawaited(_discard(download));
      }
      _checkIfPending();
    }
  }

  Future<void> skip() async {
    final release = _release;
    if (_closed || release == null || _busy || _installDisposition != null) {
      return;
    }
    _busy = true;
    try {
      await _saveSkippedVersion(release.identifier);
      final download = _download;
      _download = null;
      _release = null;
      _phase = null;
      if (download != null) unawaited(_discard(download));
      if (!_closed) _showNotice(null);
    } on Object catch (error, stackTrace) {
      NautermLog.warning(
        'update',
        'Unable to save the skipped update version.',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _busy = false;
      _checkIfPending();
    }
  }

  Future<void> _discard(VerifiedDesktopUpdate download) async {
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

  Future<void> _openReleaseDetails(Uri uri) async {
    try {
      await _service?.openInBrowser(uri);
    } on Object catch (error, stackTrace) {
      NautermLog.warning(
        'update',
        'Unable to open release details.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _emit(StartupUpdatePhase phase, {double? progress, String? error}) {
    final release = _release;
    if (_closed || release == null) return;
    _phase = phase;
    _showNotice(
      StartupUpdateNotice(
        release: release,
        phase: phase,
        progress: progress,
        error: error,
        onUpdate: () => unawaited(update()),
        onSkip: () => unawaited(skip()),
        onReleaseDetails: () =>
            unawaited(_openReleaseDetails(release.releaseUri)),
      ),
    );
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _downloadCancellation?.cancel();
    _service?.close();
    if ((!_busy ? _download : null) case final download?) {
      _download = null;
      unawaited(_discard(download));
    }
  }
}
