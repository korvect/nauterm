import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/update/desktop_update.dart';

void main() {
  group('compareVersions', () {
    test('compares numeric components instead of lexical text', () {
      expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('v2.0.0', '1.99.99'), greaterThan(0));
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.2.3+8', '1.2.3+2'), 0);
    });
  });

  test('parses GNU and binary SHA-256 manifest lines', () {
    const first =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const second =
        'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
    final values = parseSha256Sums(
      '$first  Nauterm-1.0.0-macos-arm64.dmg\n$second *Nauterm-1.0.0-windows-x86_64-setup.exe\n',
    );
    expect(values['Nauterm-1.0.0-macos-arm64.dmg'], first);
    expect(values['Nauterm-1.0.0-windows-x86_64-setup.exe'], second);
  });

  group('selectUpdateAsset', () {
    final assets = [
      _asset('Nauterm-1.0.0-windows-x86_64.zip'),
      _asset('Nauterm-1.0.0-windows-x86_64-setup.exe'),
      _asset('Nauterm-1.0.0-linux-x86_64.AppImage.tar.gz'),
      _asset('nauterm_1.0.0-1_amd64.deb'),
      _asset('nauterm-1.0.0-1.x86_64.rpm'),
    ];

    test('selects the Windows installer and never the zip', () {
      final match = selectUpdateAsset(
        assets,
        const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.windows,
          architecture: DesktopUpdateArchitecture.x86_64,
        ),
        '1.0.0',
      );
      expect(match?.$1.name, 'Nauterm-1.0.0-windows-x86_64-setup.exe');
      expect(match?.$2, DesktopUpdateAssetKind.windowsInstaller);
    });

    test('selects the macOS disk image for application downloads', () {
      final match = selectUpdateAsset(
        [
          _asset('Nauterm-1.0.0-macos-arm64.dmg'),
          _asset('Nauterm-1.0.0-macos-arm64.app.zip'),
        ],
        const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.macos,
          architecture: DesktopUpdateArchitecture.arm64,
        ),
        '1.0.0',
      );
      expect(match?.$1.name, 'Nauterm-1.0.0-macos-arm64.dmg');
      expect(match?.$2, DesktopUpdateAssetKind.macosDiskImage);
    });

    test('honors Debian and RPM Linux package preferences', () {
      for (final (preference, expectedName) in [
        (DesktopUpdateAssetKind.deb, 'nauterm_1.0.0-1_amd64.deb'),
        (DesktopUpdateAssetKind.rpm, 'nauterm-1.0.0-1.x86_64.rpm'),
        (
          DesktopUpdateAssetKind.appImage,
          'Nauterm-1.0.0-linux-x86_64.AppImage.tar.gz',
        ),
      ]) {
        final match = selectUpdateAsset(
          assets,
          DesktopUpdateTarget(
            platform: DesktopUpdatePlatform.linux,
            architecture: DesktopUpdateArchitecture.x86_64,
            linuxPackagePreference: preference,
          ),
          '1.0.0',
        );
        expect(match?.$1.name, expectedName);
        expect(match?.$2, preference);
      }
    });

    test('requires the Flutter product, exact version and target', () {
      final match = selectUpdateAsset(
        [
          _asset('nauterm-rs_0.4.2-3_linux-x86_64.deb'),
          _asset('nauterm_0.4.2-3_linux-x86_64.deb.backup'),
          _asset('nauterm_0.4.20-3_linux-x86_64.deb'),
          _asset('nauterm_0.4.2-3_linux-arm64.deb'),
          _asset('nauterm_0.4.2-3_linux-x86_64.deb'),
        ],
        const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.linux,
          architecture: DesktopUpdateArchitecture.x86_64,
          linuxPackagePreference: DesktopUpdateAssetKind.deb,
        ),
        '0.4.2',
      );
      expect(match?.$1.name, 'nauterm_0.4.2-3_linux-x86_64.deb');
    });
  });

  group('Flutter update channel', () {
    for (final tag in ['flutter-v0.4.2', 'v0.4.2']) {
      test('discovers $tag from the Flutter channel', () async {
        final requests = <Uri>[];
        final service = _updateService((request) async {
          requests.add(request.url);
          if (request.url == _flutterChannel) {
            return _jsonResponse({'tag': tag, 'version': '0.4.2'});
          }
          return _releaseResponse(tag, [
            'Nauterm-RS-0.4.2-windows-x86_64-setup.exe',
            _flutterWindowsPackage,
          ]);
        });

        final update = await service.check('0.4.1');
        expect(update.release?.version, '0.4.2');
        expect(update.release?.asset.name, _flutterWindowsPackage);
        expect(requests, [_flutterChannel, _tagUrl(tag)]);
      });
    }

    test(
      'compares version first and build second when both builds are known',
      () async {
        const tag = 'v0.4.2';
        for (final (version, installedBuild, releaseBuild, available) in [
          ('0.4.2', 1, 98, true),
          ('0.4.2', 98, 98, false),
          ('0.4.2', 99, 98, false),
          ('0.4.3', 1, 98, false),
          ('0.4.1', 98, 1, true),
          ('0.4.2', 1, null, false),
          ('0.4.2', null, 98, false),
          ('0.4.1', 98, null, true),
        ]) {
          final requests = <Uri>[];
          final service = _updateService((request) async {
            requests.add(request.url);
            if (request.url == _flutterChannel) {
              return _jsonResponse({
                'tag': tag,
                'version': '0.4.2',
                'build': ?releaseBuild,
              });
            }
            return _releaseResponse(tag, [_flutterWindowsPackage]);
          });

          final update = await service.check(
            version,
            currentBuild: installedBuild,
          );
          expect(update.updateAvailable, available);
          expect(update.release?.buildNumber, available ? releaseBuild : null);
          expect(requests, [_flutterChannel, if (available) _tagUrl(tag)]);
        }
      },
    );

    test('rejects invalid update channel build numbers', () async {
      for (final build in [0, -1, 65536, 1.5, '98']) {
        final service = _updateService((request) async {
          expect(request.url, _flutterChannel);
          return _jsonResponse({
            'tag': 'v0.4.2',
            'version': '0.4.2',
            'build': build,
          });
        });
        await expectLater(
          service.check('0.4.2', currentBuild: 1),
          throwsA(isA<DesktopUpdateException>()),
        );
      }
    });

    test('static manifests select and verify a package without the API or checksum file', () async {
      final requests = <Uri>[];
      final url = Uri.https(
        'github.com',
        '/korvect/nauterm/releases/download/v0.4.2/$_flutterWindowsPackage',
      );
      final manifest = _staticManifest(url);
      var corrupt = false;
      final service = _updateService((request) async {
        requests.add(request.url);
        if (request.url == _flutterChannel) return _jsonResponse(manifest);
        expect(request.url, url);
        return http.Response.bytes(
          corrupt ? List<int>.filled(_package.length, 42) : _package,
          200,
        );
      });

      final result = await service.check('0.4.2', currentBuild: 1);
      final release = result.release!;
      expect(release.notes, 'Release notes from the manifest');
      expect(release.buildNumber, 98);
      expect(release.canDownloadInApp, isTrue);
      expect(release.checksumsUri, isNull);
      final download = await service.download(release);
      addTearDown(download.discard);
      expect(await download.file.readAsBytes(), _package);
      expect(requests, [_flutterChannel, url]);

      corrupt = true;
      await expectLater(
        service.download(release),
        throwsA(
          isA<DesktopUpdateException>().having(
            (error) => error.message,
            'message',
            contains('SHA-256 verification'),
          ),
        ),
      );
      expect(requests, [_flutterChannel, url, url]);
    });

    test(
      'rejects static package URLs outside the configured release',
      () async {
        final service = _updateService((request) async {
          expect(request.url, _flutterChannel);
          return _jsonResponse(
            _staticManifest(Uri.https('example.com', '/installer')),
          );
        });
        await expectLater(
          service.check('0.4.1'),
          throwsA(isA<DesktopUpdateException>()),
        );
      },
    );

    test('falls back to legacy releases when the channel is missing', () async {
      final service = _updateService((request) async {
        if (request.url == _flutterChannel) return http.Response('', 404);
        expect(request.url, _latestRelease);
        return _releaseResponse('v0.4.2', [_flutterWindowsPackage]);
      });
      final update = await service.check('0.4.1');
      expect(update.release?.asset.name, _flutterWindowsPackage);
    });

    test('ignores Rust-only assets in the legacy latest release', () async {
      final service = _updateService((request) async {
        if (request.url == _flutterChannel) return http.Response('', 404);
        expect(request.url, _latestRelease);
        return _releaseResponse('v0.4.2', [
          'Nauterm-RS-0.4.2-windows-x86_64-setup.exe',
        ]);
      });
      expect((await service.check('0.4.1')).updateAvailable, isFalse);
    });

    test('rejects a channel manifest that points to a Rust release', () async {
      final service = _updateService((request) async {
        expect(request.url, _flutterChannel);
        return _jsonResponse({'tag': 'rs-v0.4.2', 'version': '0.4.2'});
      });
      await expectLater(
        service.check('0.4.1'),
        throwsA(isA<DesktopUpdateException>()),
      );
    });

    test(
      'rejects a release tag that differs from the channel manifest',
      () async {
        final service = _updateService((request) async {
          if (request.url == _flutterChannel) {
            return _jsonResponse({'tag': 'flutter-v0.4.2', 'version': '0.4.2'});
          }
          expect(request.url, _tagUrl('flutter-v0.4.2'));
          return _releaseResponse('v0.4.2', [_flutterWindowsPackage]);
        });
        await expectLater(
          service.check('0.4.1'),
          throwsA(isA<DesktopUpdateException>()),
        );
      },
    );
  });

  test('update check requires a configured repository', () async {
    final service = DesktopUpdateService(
      client: MockClient((_) async => http.Response('{}', 500)),
      repository: '',
      target: const DesktopUpdateTarget(
        platform: DesktopUpdatePlatform.windows,
        architecture: DesktopUpdateArchitecture.x86_64,
      ),
    );

    await expectLater(
      service.check('1.0.0'),
      throwsA(
        isA<DesktopUpdateException>().having(
          (error) => error.message,
          'message',
          contains('NAUTERM_UPDATE_REPOSITORY'),
        ),
      ),
    );
    service.close();
  });

  test('cancelling a stalled checksum request stops the download', () async {
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-update-test-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final release = _release();
    final cancellation = DesktopUpdateCancellation();
    final requesting = Completer<void>();
    final service = DesktopUpdateService(
      stagingRoot: directory,
      client: MockClient.streaming((request, _) async {
        expect(request.url, release.checksumsUri);
        requesting.complete();
        await (request as http.Abortable).abortTrigger;
        throw http.RequestAbortedException(request.url);
      }),
    );
    addTearDown(service.close);

    final download = service.download(release, cancellation: cancellation);
    final stopped = expectLater(
      download,
      throwsA(isA<DesktopUpdateDownloadCancelled>()),
    );
    await requesting.future;
    cancellation.cancel();
    await stopped;
    expect(directory.listSync(), isEmpty);
  });

  test('cancelled and invalid update downloads remove staged files', () async {
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-update-test-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final release = _release();
    final cancellation = DesktopUpdateCancellation();
    final received = Completer<void>();
    final body = StreamController<List<int>>();
    final service = DesktopUpdateService(
      stagingRoot: directory,
      client: MockClient.streaming((request, _) async {
        if (request.url == release.checksumsUri) {
          return http.StreamedResponse(Stream.value(_manifest(release)), 200);
        }
        if (cancellation.isCancelled) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('different bytes')),
            200,
          );
        }
        unawaited(
          (request as http.Abortable).abortTrigger!.then((_) {
            body.addError(http.RequestAbortedException(request.url));
            return body.close();
          }),
        );
        body.add(utf8.encode('partial'));
        return http.StreamedResponse(body.stream, 200);
      }),
    );
    addTearDown(service.close);

    final download = service.download(
      release,
      cancellation: cancellation,
      onProgress: (_, _) => received.complete(),
    );
    final stopped = expectLater(
      download,
      throwsA(isA<DesktopUpdateDownloadCancelled>()),
    );
    await received.future;
    expect(directory.listSync(), hasLength(1));
    cancellation.cancel();
    await stopped;
    expect(directory.listSync(), isEmpty);

    await expectLater(
      service.download(release),
      throwsA(isA<DesktopUpdateException>()),
    );
    expect(directory.listSync(), isEmpty);
  });

  test(
    'verified updates can be discarded and modified packages are refused',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-update-test-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final release = _release();
      final stages = <DesktopUpdateDownloadStage>[];
      final service = DesktopUpdateService(
        stagingRoot: directory,
        client: MockClient(
          (request) async => http.Response.bytes(
            request.url == release.checksumsUri ? _manifest(release) : _package,
            200,
          ),
        ),
        processRunner: (_, _) =>
            throw StateError('The installer must not run.'),
      );
      addTearDown(service.close);

      final download = await service.download(release, onStage: stages.add);
      expect(stages, DesktopUpdateDownloadStage.values);
      expect(download.file.readAsBytesSync(), _package);
      await download.file.writeAsString('modified');
      await expectLater(
        service.installVerified(download, DesktopUpdateAssetKind.deb),
        throwsA(isA<DesktopUpdateException>()),
      );
      await download.discard();
      expect(directory.listSync(), isEmpty);
    },
  );

  test(
    'Linux package installation waits for the installer to finish',
    () async {
      final completed = Completer<ProcessResult>();
      String? executable;
      List<String>? arguments;
      final service = DesktopUpdateService(
        repository: 'korvect/nauterm',
        target: const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.linux,
          architecture: DesktopUpdateArchitecture.x86_64,
        ),
        processRunner: (value, values) {
          executable = value;
          arguments = values;
          return completed.future;
        },
      );

      var finished = false;
      final installation = service
          .launchInstaller(File('/tmp/nauterm.deb'), DesktopUpdateAssetKind.deb)
          .then((value) {
            finished = true;
            return value;
          });
      await Future<void>.delayed(Duration.zero);

      expect(finished, isFalse);
      expect(executable, 'pkexec');
      expect(arguments, ['dpkg', '-i', '/tmp/nauterm.deb']);

      completed.complete(ProcessResult(1, 0, '', ''));
      expect(
        await installation,
        DesktopUpdateInstallDisposition.restartRequired,
      );
      service.close();
    },
  );

  test('Linux package installation reports a failed installer', () async {
    final service = DesktopUpdateService(
      repository: 'korvect/nauterm',
      target: const DesktopUpdateTarget(
        platform: DesktopUpdatePlatform.linux,
        architecture: DesktopUpdateArchitecture.x86_64,
      ),
      processRunner: (_, _) async => ProcessResult(1, 1, '', 'failed'),
    );

    await expectLater(
      service.launchInstaller(
        File('/tmp/nauterm.rpm'),
        DesktopUpdateAssetKind.rpm,
      ),
      throwsA(
        isA<DesktopUpdateException>().having(
          (error) => error.message,
          'message',
          contains('exit code 1'),
        ),
      ),
    );
    service.close();
  });
}

final _flutterChannel = Uri.parse(
  'https://raw.githubusercontent.com/korvect/nauterm/nauterm-update-feeds/flutter/latest.json',
);
final _latestRelease = Uri.parse(
  'https://api.github.com/repos/korvect/nauterm/releases/latest',
);
const _flutterWindowsPackage = 'Nauterm-0.4.2-windows-x86_64-setup.exe';

Uri _tagUrl(String tag) => Uri.parse(
  'https://api.github.com/repos/korvect/nauterm/releases/tags/$tag',
);

DesktopUpdateService _updateService(MockClientHandler respond) {
  final service = DesktopUpdateService(
    repository: 'korvect/nauterm',
    target: const DesktopUpdateTarget(
      platform: DesktopUpdatePlatform.windows,
      architecture: DesktopUpdateArchitecture.x86_64,
    ),
    client: MockClient(respond),
  );
  addTearDown(service.close);
  return service;
}

http.Response _jsonResponse(Map<String, Object> payload) =>
    http.Response.bytes(utf8.encode(jsonEncode(payload)), 200);

http.Response _releaseResponse(String tag, List<String> names) => _jsonResponse(
  {
    'tag_name': tag,
    'html_url': 'https://github.com/korvect/nauterm/releases/tag/$tag',
    'assets': [
      for (final name in names)
        {
          'name': name,
          'browser_download_url':
              'https://github.com/korvect/nauterm/releases/download/$tag/$name',
          'size': 100,
        },
    ],
  },
);

({String name, Uri? uri, int size}) _asset(String name) =>
    (name: name, uri: Uri.parse('https://example.com/$name'), size: 100);

final _package = utf8.encode('synthetic package bytes');

Map<String, Object> _staticManifest(Uri url) => {
  'tag': 'v0.4.2',
  'version': '0.4.2',
  'build': 98,
  'release_url': 'https://github.com/korvect/nauterm/releases/tag/v0.4.2',
  'release_notes': 'Release notes from the manifest',
  'packages': [
    {
      'platform': 'windows',
      'arch': 'x86_64',
      'format': 'exe',
      'name': _flutterWindowsPackage,
      'url': url.toString(),
      'size': _package.length,
      'sha256': sha256.convert(_package).toString(),
    },
    {
      'platform': 'windows',
      'arch': 'arm64',
      'format': 'exe',
      'name': 'Nauterm-0.4.2-windows-arm64-setup.exe',
      'url': 'https://github.com/korvect/nauterm/releases/download/v0.4.2/Nauterm-0.4.2-windows-arm64-setup.exe',
      'size': _package.length,
      'sha256': sha256.convert(_package).toString(),
    },
  ],
};

DesktopUpdateRelease _release() => DesktopUpdateRelease(
  version: '2.0.0',
  title: 'Nauterm 2.0.0',
  notes: 'Example release',
  releaseUri: Uri.parse('https://example.com/releases/2.0.0'),
  asset: DesktopUpdateAsset(
    name: 'nauterm_2.0.0_amd64.deb',
    downloadUri: Uri.parse('https://example.com/package'),
    size: _package.length,
    kind: DesktopUpdateAssetKind.deb,
  ),
  checksumsUri: Uri.parse('https://example.com/SHA256SUMS.txt'),
);

List<int> _manifest(DesktopUpdateRelease release) =>
    utf8.encode('${sha256.convert(_package)}  ${release.asset.name}\n');
