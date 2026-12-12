import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../app/nauterm_log.dart';

const String defaultUpdateRepository = String.fromEnvironment(
  'NAUTERM_UPDATE_REPOSITORY',
);

final _flutterReleaseTag = RegExp(
  r'^(?:flutter-)?v((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))$',
);

enum DesktopUpdatePlatform { macos, windows, linux }

enum DesktopUpdateArchitecture { x86_64, arm64 }

enum DesktopUpdateAssetKind {
  macosDiskImage,
  macosAppArchive,
  windowsInstaller,
  deb,
  rpm,
  appImage,
}

enum DesktopUpdateInstallDisposition {
  installerLaunched,
  restartRequired,
  relaunchOnQuit,
}

typedef DesktopUpdateProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

Future<void> launchUnixExecutableAfterQuit(String executable) async {
  await Process.start('sh', [
    '-c',
    r'''
while kill -0 "$1" 2>/dev/null; do sleep 0.1; done
exec "$2"
''',
    'nauterm-relaunch',
    pid.toString(),
    executable,
  ], mode: ProcessStartMode.detached);
}

class DesktopUpdateTarget {
  const DesktopUpdateTarget({
    required this.platform,
    required this.architecture,
    this.linuxPackagePreference,
    this.sparkle = false,
  });

  final DesktopUpdatePlatform platform;
  final DesktopUpdateArchitecture architecture;
  final DesktopUpdateAssetKind? linuxPackagePreference;

  final bool sparkle;

  static DesktopUpdateTarget current({bool sparkle = false}) {
    final platform = switch (Platform.operatingSystem) {
      'macos' => DesktopUpdatePlatform.macos,
      'windows' => DesktopUpdatePlatform.windows,
      'linux' => DesktopUpdatePlatform.linux,
      final value => throw UnsupportedError(
        'Application updates are not supported on $value.',
      ),
    };
    final architecture = switch (Abi.current()) {
      Abi.macosArm64 => DesktopUpdateArchitecture.arm64,
      Abi.macosX64 => DesktopUpdateArchitecture.x86_64,
      Abi.linuxArm64 => DesktopUpdateArchitecture.arm64,
      Abi.windowsArm64 => DesktopUpdateArchitecture.arm64,
      Abi.windowsX64 || Abi.linuxX64 => DesktopUpdateArchitecture.x86_64,
      final abi => throw UnsupportedError(
        'Application updates are not supported on $abi.',
      ),
    };
    return DesktopUpdateTarget(
      platform: platform,
      sparkle: sparkle,
      architecture: architecture,
      linuxPackagePreference: platform == DesktopUpdatePlatform.linux
          ? _detectLinuxPackagePreference()
          : null,
    );
  }

  static DesktopUpdateAssetKind _detectLinuxPackagePreference() {
    if ((Platform.environment['APPIMAGE'] ?? '').isNotEmpty) {
      return DesktopUpdateAssetKind.appImage;
    }
    try {
      final osRelease = File('/etc/os-release')
          .readAsStringSync()
          .toLowerCase();
      if (osRelease.contains('id=ubuntu') ||
          osRelease.contains('id=debian') ||
          osRelease.contains('id=linuxmint') ||
          osRelease.contains('id_like=debian') ||
          osRelease.contains('id_like="debian')) {
        return DesktopUpdateAssetKind.deb;
      }
      if (osRelease.contains('id=fedora') ||
          osRelease.contains('id=rhel') ||
          osRelease.contains('id_like=fedora') ||
          osRelease.contains('id_like="fedora')) {
        return DesktopUpdateAssetKind.rpm;
      }
    } on FileSystemException {
      // AppImage is the portable fallback when distro metadata is unavailable.
    }
    return DesktopUpdateAssetKind.appImage;
  }
}

class DesktopUpdateAsset {
  const DesktopUpdateAsset({
    required this.name,
    required this.downloadUri,
    required this.size,
    required this.kind,
    this.sha256,
  });

  final String name;
  final Uri downloadUri;
  final int size;
  final DesktopUpdateAssetKind kind;
  final String? sha256;
}

class DesktopUpdateRelease {
  const DesktopUpdateRelease({
    required this.version,
    required this.title,
    required this.notes,
    required this.releaseUri,
    required this.asset,
    required this.checksumsUri,
    this.buildNumber,
  });

  final String version;
  final int? buildNumber;
  final String title;
  final String notes;
  final Uri releaseUri;
  final DesktopUpdateAsset asset;
  final Uri? checksumsUri;

  bool get canDownloadInApp => asset.sha256 != null || checksumsUri != null;

  String get identifier =>
      buildNumber == null ? version : '$version+$buildNumber';

  String get displayVersion =>
      buildNumber == null ? version : '$version ($buildNumber)';

  bool isNewerThan(String otherVersion, int? otherBuild) =>
      _isNewerUpdate(version, buildNumber, otherVersion, otherBuild);
}

class DesktopUpdateCheck {
  const DesktopUpdateCheck({
    required this.currentVersion,
    required this.release,
  });

  final String currentVersion;
  final DesktopUpdateRelease? release;
  bool get updateAvailable => release != null;
}

class DesktopUpdateException implements Exception {
  const DesktopUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum DesktopUpdateDownloadStage { checkingChecksums, downloading, verifying }

class DesktopUpdateDownloadCancelled implements Exception {
  const DesktopUpdateDownloadCancelled();
}

class DesktopUpdateCancellation {
  final _signal = Completer<void>();

  bool get isCancelled => _signal.isCompleted;

  void cancel() {
    if (!isCancelled) _signal.complete();
  }

  void _check() {
    if (isCancelled) throw const DesktopUpdateDownloadCancelled();
  }
}

class VerifiedDesktopUpdate {
  const VerifiedDesktopUpdate._(this.file, this._directory, this._checksum);

  final File file;
  final Directory _directory;
  final String _checksum;

  Future<void> discard() async {
    if (await _directory.exists()) await _directory.delete(recursive: true);
  }
}

class DesktopUpdateService {
  DesktopUpdateService({
    http.Client? client,
    this.repository = defaultUpdateRepository,
    DesktopUpdateTarget? target,
    DesktopUpdateProcessRunner? processRunner,
    Directory? stagingRoot,
  }) : _client = client ?? http.Client(),
       target = target ?? DesktopUpdateTarget.current(),
       _processRunner = processRunner ?? _runProcess,
       _stagingRoot = stagingRoot ?? Directory.systemTemp;

  final http.Client _client;
  final DesktopUpdateProcessRunner _processRunner;
  final Directory _stagingRoot;
  final String repository;
  final DesktopUpdateTarget target;
  static const Duration _requestTimeout = Duration(seconds: 20);
  static const Duration _downloadIdleTimeout = Duration(seconds: 30);
  static const int _maximumChannelBytes = 512 * 1024;
  static const int _maximumChecksumsBytes = 512 * 1024;
  static const int _maximumPackageBytes = 4 * 1024 * 1024 * 1024;

  Future<DesktopUpdateCheck> check(
    String currentVersion, {
    int? currentBuild,
  }) async {
    final operation = NautermLog.begin(
      'update',
      'Check for updates',
      fields: {
        'platform': target.platform.name,
        'architecture': target.architecture.name,
        'current_version': currentVersion,
        'current_build': ?currentBuild,
      },
    );
    try {
      final result = await _check(currentVersion, currentBuild);
      operation.succeed(
        fields: {
          'update_available': result.updateAvailable,
          if (result.release case final release?) ...{
            'latest_version': release.version,
            'latest_build': ?release.buildNumber,
          },
        },
      );
      return result;
    } on Object catch (error, stackTrace) {
      operation.fail(error, stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<DesktopUpdateCheck> _check(
    String currentVersion,
    int? currentBuild,
  ) async {
    if (repository.trim().isEmpty) {
      throw const DesktopUpdateException(
        'Application updates are not configured. Build with '
        '--dart-define=NAUTERM_UPDATE_REPOSITORY=owner/repository.',
      );
    }
    final channel = await _client
        .get(
          Uri.https(
            'raw.githubusercontent.com',
            '/$repository/nauterm-update-feeds/flutter/latest.json',
          ),
        )
        .timeout(_requestTimeout);

    String? tag;
    int? buildNumber;
    if (channel.statusCode != 404) {
      if (channel.statusCode != 200) {
        throw DesktopUpdateException(
          'Unable to read the Flutter update channel (HTTP ${channel.statusCode}).',
        );
      }
      if (channel.bodyBytes.length > _maximumChannelBytes) {
        throw const DesktopUpdateException(
          'The Flutter update channel is too large.',
        );
      }
      final pointer = _decodeUpdateObject(channel.bodyBytes);
      final channelTag = pointer['tag'];
      final version = pointer['version'];
      final build = pointer['build'];
      if (channelTag is! String ||
          version is! String ||
          _flutterReleaseTag.firstMatch(channelTag)?.group(1) != version ||
          (build != null && (build is! int || build < 1 || build > 65535))) {
        throw const DesktopUpdateException(
          'The Flutter update channel is invalid.',
        );
      }
      buildNumber = build as int?;
      if (!_isNewerUpdate(version, buildNumber, currentVersion, currentBuild)) {
        return DesktopUpdateCheck(
          currentVersion: currentVersion,
          release: null,
        );
      }
      if (pointer.containsKey('packages')) {
        return DesktopUpdateCheck(
          currentVersion: currentVersion,
          release: _releaseFromChannel(
            pointer,
            channelTag,
            version,
            buildNumber,
          ),
        );
      }
      tag = channelTag;
    }

    final response = await _client
        .get(
          Uri.https(
            'api.github.com',
            '/repos/$repository/releases/${tag == null ? 'latest' : 'tags/$tag'}',
          ),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            'User-Agent': 'Nauterm-Desktop-Updater',
          },
        )
        .timeout(_requestTimeout);
    if (response.statusCode != 200) {
      throw DesktopUpdateException(
        'Unable to check for updates (HTTP ${response.statusCode}).',
      );
    }

    final release = parseGitHubRelease(
      _decodeUpdateObject(response.bodyBytes),
      target,
      expectedTag: tag,
      buildNumber: buildNumber,
    );
    if (release == null || !release.isNewerThan(currentVersion, currentBuild)) {
      return DesktopUpdateCheck(currentVersion: currentVersion, release: null);
    }
    return DesktopUpdateCheck(currentVersion: currentVersion, release: release);
  }

  DesktopUpdateRelease? _releaseFromChannel(
    Map<String, dynamic> channel,
    String tag,
    String version,
    int? buildNumber,
  ) {
    final packages = channel['packages'];
    final notes = channel['release_notes'];
    final releaseUri = Uri.https(
      'github.com',
      '/$repository/releases/tag/$tag',
    );
    if (packages is! List ||
        packages.isEmpty ||
        packages.length > 256 ||
        channel['release_url'] != releaseUri.toString() ||
        notes is! String) {
      throw const DesktopUpdateException(
        'The Flutter update manifest is invalid.',
      );
    }
    final assets =
        <String, ({Uri uri, int size, String sha256, String format})>{};
    final digestPattern = RegExp(r'^[a-fA-F0-9]{64}$');
    for (final package in packages) {
      if (package is! Map<String, dynamic>) {
        throw const DesktopUpdateException(
          'The Flutter update package is invalid.',
        );
      }
      if (package['platform'] != target.platform.name ||
          package['arch'] != target.architecture.name) {
        continue;
      }
      final name = package['name'];
      final size = package['size'];
      final sha256 = package['sha256'];
      final format = package['format'];
      if (name is! String ||
          !_validUpdatePackageName(name) ||
          assets.containsKey(name) ||
          size is! int ||
          size < 1 ||
          size > _maximumPackageBytes ||
          sha256 is! String ||
          !digestPattern.hasMatch(sha256) ||
          format is! String) {
        throw const DesktopUpdateException(
          'The Flutter update package is invalid.',
        );
      }
      final uri = Uri.https(
        'github.com',
        '/$repository/releases/download/$tag/$name',
      );
      if (package['url'] != uri.toString()) {
        throw const DesktopUpdateException(
          'The Flutter update package URL is invalid.',
        );
      }
      assets[name] = (
        uri: uri,
        size: size,
        sha256: sha256.toLowerCase(),
        format: format,
      );
    }
    final match = selectUpdateAsset(
      [
        for (final entry in assets.entries)
          (name: entry.key, uri: entry.value.uri, size: entry.value.size),
      ],
      target,
      version,
    );
    if (match == null) return null;
    final (selected, kind) = match;
    final asset = assets[selected.name]!;
    final format = switch (kind) {
      DesktopUpdateAssetKind.macosDiskImage => 'dmg',
      DesktopUpdateAssetKind.macosAppArchive => 'app_zip',
      DesktopUpdateAssetKind.windowsInstaller => 'exe',
      DesktopUpdateAssetKind.appImage => 'appimage',
      DesktopUpdateAssetKind.deb => 'deb',
      DesktopUpdateAssetKind.rpm => 'rpm',
    };
    if (asset.format != format) {
      throw const DesktopUpdateException(
        'The Flutter update package format is invalid.',
      );
    }
    return DesktopUpdateRelease(
      version: version,
      buildNumber: buildNumber,
      title: tag,
      notes: notes,
      releaseUri: releaseUri,
      asset: DesktopUpdateAsset(
        name: selected.name,
        downloadUri: asset.uri,
        size: asset.size,
        kind: kind,
        sha256: asset.sha256,
      ),
      checksumsUri: null,
    );
  }

  Future<VerifiedDesktopUpdate> download(
    DesktopUpdateRelease release, {
    DesktopUpdateCancellation? cancellation,
    void Function(DesktopUpdateDownloadStage stage)? onStage,
    void Function(int received, int total)? onProgress,
  }) async {
    final token = cancellation ?? DesktopUpdateCancellation();
    final operation = NautermLog.begin(
      'update',
      'Download update',
      fields: {
        'version': release.version,
        'asset_kind': release.asset.kind.name,
      },
    );
    try {
      final download = await _download(release, token, onStage, onProgress);
      operation.succeed();
      return download;
    } on Object catch (error, stackTrace) {
      if (token.isCancelled) {
        operation.warn(fields: {'status': 'cancelled'});
        throw const DesktopUpdateDownloadCancelled();
      }
      operation.fail(error, stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<VerifiedDesktopUpdate> _download(
    DesktopUpdateRelease release,
    DesktopUpdateCancellation token,
    void Function(DesktopUpdateDownloadStage stage)? onStage,
    void Function(int received, int total)? onProgress,
  ) async {
    final asset = release.asset;
    token._check();
    if (!_validUpdatePackageName(asset.name)) {
      throw const DesktopUpdateException('Invalid update package name.');
    }
    final publishedDigest = asset.sha256;
    final expected =
        publishedDigest ?? await _legacyChecksum(release, token, onStage);

    final directory = await _stagingRoot.createTemp('nauterm-update-');
    final file = File(
      '${directory.path}${Platform.pathSeparator}${asset.name}',
    );
    final download = VerifiedDesktopUpdate._(file, directory, expected);
    try {
      onStage?.call(DesktopUpdateDownloadStage.downloading);
      final actual = await _withDownloadResponse(asset.downloadUri, token, (
        response,
      ) async {
        if (response.statusCode != 200) {
          throw DesktopUpdateException(
            'Unable to download the update (HTTP ${response.statusCode}).',
          );
        }

        final contentLength = response.contentLength;
        final total = publishedDigest != null
            ? asset.size
            : contentLength ?? asset.size;
        if (publishedDigest != null &&
            contentLength != null &&
            contentLength != total) {
          throw const DesktopUpdateException(
            'The release asset changed. Check for updates again.',
          );
        }
        if (total > _maximumPackageBytes) {
          throw const DesktopUpdateException(
            'The update package exceeds the download limit.',
          );
        }
        final output = await file.open(mode: FileMode.write);
        final digestSink = _DigestSink();
        final hashSink = sha256.startChunkedConversion(digestSink);
        var received = 0;
        try {
          await for (final chunk in response.stream.timeout(
            _downloadIdleTimeout,
          )) {
            token._check();
            received += chunk.length;
            if (received > _maximumPackageBytes) {
              throw const DesktopUpdateException(
                'The update package exceeds the download limit.',
              );
            }
            if (publishedDigest != null && received > total) {
              throw const DesktopUpdateException(
                'The release asset changed. Check for updates again.',
              );
            }
            await output.writeFrom(chunk);
            hashSink.add(chunk);
            onProgress?.call(received, total);
          }
          if (received == 0) {
            throw const DesktopUpdateException('The update package is empty.');
          }
          if (publishedDigest != null && received != total) {
            throw const DesktopUpdateException(
              'The update package download is incomplete.',
            );
          }
          await output.flush();
        } finally {
          hashSink.close();
          await output.close();
        }
        onStage?.call(DesktopUpdateDownloadStage.verifying);
        return digestSink.value.toString();
      });
      token._check();
      if (actual != expected) {
        throw const DesktopUpdateException(
          'The downloaded update failed SHA-256 verification.',
        );
      }
      return download;
    } on Object {
      await download.discard();
      rethrow;
    }
  }

  Future<String> _legacyChecksum(
    DesktopUpdateRelease release,
    DesktopUpdateCancellation token,
    void Function(DesktopUpdateDownloadStage stage)? onStage,
  ) async {
    final uri = release.checksumsUri;
    if (uri == null) {
      throw const DesktopUpdateException(
        'This release has no SHA-256 checksum manifest.',
      );
    }
    onStage?.call(DesktopUpdateDownloadStage.checkingChecksums);
    final checksums = await _loadChecksums(uri, token);
    final expected = checksums[release.asset.name]?.toLowerCase();
    if (expected == null) {
      throw DesktopUpdateException(
        'The release does not contain a checksum for ${release.asset.name}.',
      );
    }
    return expected;
  }

  Future<T> _withDownloadResponse<T>(
    Uri uri,
    DesktopUpdateCancellation token,
    Future<T> Function(http.StreamedResponse response) consume,
  ) async {
    token._check();
    final finished = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: Future.any([token._signal.future, finished.future]),
    )..headers['User-Agent'] = 'Nauterm-Desktop-Updater';
    try {
      final response = await _client.send(request).timeout(_requestTimeout);
      token._check();
      return await consume(response);
    } finally {
      finished.complete();
    }
  }

  Future<void> openInBrowser(Uri uri) async {
    if (!_isUpdateWebUri(uri)) {
      throw const DesktopUpdateException('The update link is invalid.');
    }
    final (executable, arguments) = switch (target.platform) {
      DesktopUpdatePlatform.macos => ('open', [uri.toString()]),
      DesktopUpdatePlatform.windows => (
        'rundll32',
        ['url.dll,FileProtocolHandler', uri.toString()],
      ),
      DesktopUpdatePlatform.linux => ('xdg-open', [uri.toString()]),
    };
    final result = await _processRunner(executable, arguments);
    if (result.exitCode != 0) {
      throw DesktopUpdateException(
        'Could not open the browser (exit code ${result.exitCode}).',
      );
    }
  }

  Future<DesktopUpdateInstallDisposition> installVerified(
    VerifiedDesktopUpdate download,
    DesktopUpdateAssetKind kind,
  ) async {
    final checksum = await sha256.bind(download.file.openRead()).first;
    if (checksum.toString() != download._checksum) {
      throw const DesktopUpdateException(
        'The downloaded update failed SHA-256 verification.',
      );
    }
    return launchInstaller(download.file, kind);
  }

  Future<DesktopUpdateInstallDisposition> launchInstaller(
    File file,
    DesktopUpdateAssetKind kind,
  ) async {
    final operation = NautermLog.begin(
      'update',
      'Launch update installer',
      fields: {'asset_kind': kind.name},
    );
    try {
      final disposition = await _launchInstaller(file, kind);
      operation.succeed();
      return disposition;
    } on Object catch (error, stackTrace) {
      operation.fail(error, stackTrace: stackTrace);
      rethrow;
    }
  }

  Future<DesktopUpdateInstallDisposition> _launchInstaller(
    File file,
    DesktopUpdateAssetKind kind,
  ) async {
    switch (kind) {
      case DesktopUpdateAssetKind.macosAppArchive:
        throw const DesktopUpdateException('This archive requires Sparkle.');
      case DesktopUpdateAssetKind.macosDiskImage:
        final result = await _processRunner('/usr/bin/open', [file.path]);
        _requireSuccessfulInstallation(result);
        return DesktopUpdateInstallDisposition.installerLaunched;
      case DesktopUpdateAssetKind.windowsInstaller:
        await Process.start(
          file.path,
          const [],
          mode: ProcessStartMode.detached,
        );
        return DesktopUpdateInstallDisposition.installerLaunched;
      case DesktopUpdateAssetKind.deb:
        final result = await _processRunner('pkexec', [
          'dpkg',
          '-i',
          file.path,
        ]);
        _requireSuccessfulInstallation(result);
        return DesktopUpdateInstallDisposition.restartRequired;
      case DesktopUpdateAssetKind.rpm:
        final result = await _processRunner('pkexec', ['rpm', '-U', file.path]);
        _requireSuccessfulInstallation(result);
        return DesktopUpdateInstallDisposition.restartRequired;
      case DesktopUpdateAssetKind.appImage:
        final appImage = await _prepareAppImage(file);
        final currentAppImage = Platform.environment['APPIMAGE'];
        if (currentAppImage != null && currentAppImage.isNotEmpty) {
          final helperDirectory = await Directory.systemTemp.createTemp(
            'nauterm-appimage-update-',
          );
          final extractedDirectory = appImage.path == file.path
              ? ''
              : appImage.parent.path;
          final helper = File('${helperDirectory.path}/install.sh');
          await helper.writeAsString('''#!/bin/sh
pid="\$1"
download="\$2"
current="\$3"
helper="\$4"
helper_dir="\$5"
extracted_dir="\$6"
while kill -0 "\$pid" 2>/dev/null; do sleep 1; done
chmod +x "\$download"
if mv -f "\$download" "\$current"; then
  "\$current" >/dev/null 2>&1 &
else
  "\$download" >/dev/null 2>&1 &
fi
[ -n "\$extracted_dir" ] && rmdir "\$extracted_dir" 2>/dev/null || true
rm -f "\$helper"
rmdir "\$helper_dir"
''');
          await Process.start('sh', [
            helper.path,
            pid.toString(),
            appImage.path,
            currentAppImage,
            helper.path,
            helperDirectory.path,
            extractedDirectory,
          ], mode: ProcessStartMode.detached);
          return DesktopUpdateInstallDisposition.relaunchOnQuit;
        }
        await launchUnixExecutableAfterQuit(appImage.path);
        return DesktopUpdateInstallDisposition.relaunchOnQuit;
    }
  }

  static Future<ProcessResult> _runProcess(
    String executable,
    List<String> arguments,
  ) {
    return Process.run(executable, arguments);
  }

  static void _requireSuccessfulInstallation(ProcessResult result) {
    if (result.exitCode == 0) return;
    throw DesktopUpdateException(
      'The package installer failed (exit code ${result.exitCode}).',
    );
  }

  static Future<File> _prepareAppImage(File downloadedFile) async {
    if (!downloadedFile.path.toLowerCase().endsWith('.appimage.tar.gz')) {
      await _makeExecutable(downloadedFile);
      return downloadedFile;
    }

    final listing = await Process.run('tar', ['-tzf', downloadedFile.path]);
    if (listing.exitCode != 0) {
      throw const DesktopUpdateException(
        'Unable to inspect the AppImage archive.',
      );
    }
    final entries = (listing.stdout as String)
        .split('\n')
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList();
    if (entries.length != 1 ||
        entries.single.contains('/') ||
        entries.single.contains(r'\') ||
        !entries.single.toLowerCase().endsWith('.appimage')) {
      throw const DesktopUpdateException(
        'The AppImage archive has an unexpected layout.',
      );
    }

    final directory = await Directory.systemTemp.createTemp(
      'nauterm-appimage-',
    );
    final extraction = await Process.run('tar', [
      '-xzf',
      downloadedFile.path,
      '-C',
      directory.path,
      entries.single,
    ]);
    if (extraction.exitCode != 0) {
      await directory.delete(recursive: true);
      throw const DesktopUpdateException(
        'Unable to extract the AppImage archive.',
      );
    }
    final appImage = File('${directory.path}/${entries.single}');
    if (!await appImage.exists()) {
      await directory.delete(recursive: true);
      throw const DesktopUpdateException(
        'The AppImage archive did not contain the expected application.',
      );
    }
    await _makeExecutable(appImage);
    return appImage;
  }

  static Future<void> _makeExecutable(File file) async {
    final result = await Process.run('chmod', ['0755', file.path]);
    if (result.exitCode != 0) {
      throw const DesktopUpdateException(
        'Unable to make the AppImage executable.',
      );
    }
  }

  Future<Map<String, String>> _loadChecksums(
    Uri uri,
    DesktopUpdateCancellation token,
  ) => _withDownloadResponse(uri, token, (response) async {
    if (response.statusCode != 200) {
      throw DesktopUpdateException(
        'Unable to verify the update (HTTP ${response.statusCode}).',
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_downloadIdleTimeout)) {
      token._check();
      if (bytes.length + chunk.length > _maximumChecksumsBytes) {
        throw const DesktopUpdateException(
          'The checksum file exceeds the download limit.',
        );
      }
      bytes.add(chunk);
    }
    return parseSha256Sums(utf8.decode(bytes.takeBytes()));
  });

  void close() => _client.close();
}

bool _validUpdatePackageName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains(RegExp(r'[:/\\\x00]'));

bool _isUpdateWebUri(Uri uri) =>
    uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty;

Map<String, dynamic> _decodeUpdateObject(List<int> bytes) {
  try {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is Map<String, dynamic>) return json;
  } on FormatException {
    // Report a consistent error for invalid UTF-8 or JSON.
  }
  throw const DesktopUpdateException('The update response is invalid.');
}

DesktopUpdateRelease? parseGitHubRelease(
  Map<String, dynamic> json,
  DesktopUpdateTarget target, {
  String? expectedTag,
  int? buildNumber,
}) {
  final tag = json['tag_name'];
  if (tag is! String || tag.isEmpty) {
    throw const DesktopUpdateException('The release response is incomplete.');
  }
  final version = _flutterReleaseTag.firstMatch(tag)?.group(1);
  if (version == null || json['draft'] == true || json['prerelease'] == true) {
    if (expectedTag == null) return null;
    throw const DesktopUpdateException(
      'The Flutter update channel must point to a stable release.',
    );
  }
  if (expectedTag != null && tag != expectedTag) {
    throw const DesktopUpdateException(
      'The release tag does not match the Flutter update channel.',
    );
  }

  final releaseUrl = Uri.tryParse(json['html_url'] as String? ?? '');
  final rawAssets = json['assets'];
  if (releaseUrl == null ||
      !_isUpdateWebUri(releaseUrl) ||
      rawAssets is! List) {
    throw const DesktopUpdateException('The release response is incomplete.');
  }

  final assets = rawAssets
      .whereType<Map>()
      .map((raw) {
        final map = Map<String, dynamic>.from(raw);
        return (
          name: map['name'] as String? ?? '',
          uri: Uri.tryParse(map['browser_download_url'] as String? ?? ''),
          size: map['size'] as int? ?? 0,
        );
      })
      .where(
        (asset) =>
            asset.name.isNotEmpty &&
            asset.uri != null &&
            _isUpdateWebUri(asset.uri!),
      )
      .toList();

  final checksum = assets
      .where((asset) => asset.name == 'SHA256SUMS.txt')
      .firstOrNull;
  final match = selectUpdateAsset(assets, target, version);
  if (match == null) {
    if (expectedTag == null) return null;
    throw const DesktopUpdateException(
      'No Flutter update package is available for this platform and architecture.',
    );
  }
  return DesktopUpdateRelease(
    version: version,
    buildNumber: buildNumber,
    title: (json['name'] as String?)?.trim().isNotEmpty == true
        ? (json['name'] as String).trim()
        : tag,
    notes: json['body'] as String? ?? '',
    releaseUri: releaseUrl,
    asset: DesktopUpdateAsset(
      name: match.$1.name,
      downloadUri: match.$1.uri!,
      size: match.$1.size,
      kind: match.$2,
    ),
    checksumsUri: checksum?.uri,
  );
}

(({String name, Uri? uri, int size}), DesktopUpdateAssetKind)?
selectUpdateAsset(
  List<({String name, Uri? uri, int size})> assets,
  DesktopUpdateTarget target,
  String version,
) {
  final escapedVersion = RegExp.escape(version);
  final primaryArch = target.architecture.name;
  final macArch = target.architecture == DesktopUpdateArchitecture.arm64
      ? '(?:arm64|aarch64)'
      : primaryArch;
  final linuxArch = target.architecture == DesktopUpdateArchitecture.arm64
      ? '(?:arm64|aarch64)'
      : '(?:x86_64|amd64)';
  const build = '(?:-[0-9]{1,5})?';

  final candidates = switch (target.platform) {
    DesktopUpdatePlatform.macos => [
      if (target.sparkle)
        (
          'Nauterm-$escapedVersion-macos-$macArch\\.app\\.zip',
          DesktopUpdateAssetKind.macosAppArchive,
        ),
      (
        'Nauterm-$escapedVersion-macos-$macArch\\.dmg',
        DesktopUpdateAssetKind.macosDiskImage,
      ),
    ],
    DesktopUpdatePlatform.windows => [
      (
        'Nauterm-$escapedVersion-windows-$primaryArch-setup\\.exe',
        DesktopUpdateAssetKind.windowsInstaller,
      ),
    ],
    DesktopUpdatePlatform.linux => [
      (
        'Nauterm-$escapedVersion-linux-$linuxArch\\.AppImage\\.tar\\.gz',
        DesktopUpdateAssetKind.appImage,
      ),
      (
        'Nauterm-$escapedVersion-linux-$linuxArch\\.AppImage',
        DesktopUpdateAssetKind.appImage,
      ),
      (
        'nauterm_$escapedVersion${build}_(?:linux-)?$linuxArch\\.deb',
        DesktopUpdateAssetKind.deb,
      ),
      (
        'nauterm-$escapedVersion$build\\.(?:linux-)?$linuxArch\\.rpm',
        DesktopUpdateAssetKind.rpm,
      ),
    ],
  };
  final preference = target.linuxPackagePreference;
  final ordered = [
    ...candidates.where((candidate) => candidate.$2 == preference),
    ...candidates.where((candidate) => candidate.$2 != preference),
  ];
  for (final (pattern, kind) in ordered) {
    final match = RegExp('^$pattern\$', caseSensitive: false);
    for (final asset in assets) {
      if (match.hasMatch(asset.name)) return (asset, kind);
    }
  }
  return null;
}

Map<String, String> parseSha256Sums(String contents) {
  final result = <String, String>{};
  for (final line in const LineSplitter().convert(contents)) {
    final match = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$')
        .firstMatch(line.trim());
    if (match != null) result[match.group(2)!] = match.group(1)!;
  }
  return result;
}

bool _isNewerUpdate(
  String version,
  int? build,
  String currentVersion,
  int? currentBuild,
) {
  final order = compareVersions(version, currentVersion);
  if (order != 0) return order > 0;
  return build != null && currentBuild != null && build > currentBuild;
}

int compareVersions(String left, String right) {
  final a = _versionParts(left);
  final b = _versionParts(right);
  final length = a.length > b.length ? a.length : b.length;
  for (var index = 0; index < length; index++) {
    final av = index < a.length ? a[index] : 0;
    final bv = index < b.length ? b[index] : 0;
    if (av != bv) return av.compareTo(bv);
  }
  return 0;
}

List<int> _versionParts(String value) {
  final normalized = value
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first;
  final core = normalized.split('-').first;
  final parts = core.split('.').map(int.tryParse).toList();
  if (parts.isEmpty || parts.any((part) => part == null)) {
    throw DesktopUpdateException('Invalid application version: $value');
  }
  return parts.cast<int>();
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
