import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nauterm/data/nauterm_config.dart';
import 'package:nauterm/update/desktop_update.dart';
import 'package:nauterm/update/startup_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  test('startup update check presents a newer release', () async {
    StartupUpdateNotice? notice;
    final coordinator = _coordinator(
      showNotice: (value) => notice = value,
      loadSkippedVersion: () async => null,
    );

    await coordinator.checkAtStartup();

    expect(notice?.version, '0.2.0');
    expect(notice?.phase, StartupUpdatePhase.available);
    coordinator.close();
  });

  test('startup update check does not present a skipped release', () async {
    StartupUpdateNotice? notice;
    final coordinator = _coordinator(
      showNotice: (value) => notice = value,
      loadSkippedVersion: () async => '0.2.0',
    );

    await coordinator.checkAtStartup();

    expect(notice, isNull);
    coordinator.close();
  });

  test(
    'skip persists the available version and dismisses the notice',
    () async {
      StartupUpdateNotice? notice;
      String? skippedVersion;
      final coordinator = _coordinator(
        showNotice: (value) => notice = value,
        loadSkippedVersion: () async => null,
        saveSkippedVersion: (version) async => skippedVersion = version,
      );
      await coordinator.checkAtStartup();

      await coordinator.skip();

      expect(skippedVersion, '0.2.0');
      expect(notice, isNull);
      coordinator.close();
    },
  );
  test(
    'skipping a build still allows later builds of the same version',
    () async {
      StartupUpdateNotice? notice;
      String? skipped;
      final first = _coordinator(
        showNotice: (value) => notice = value,
        loadSkippedVersion: () async => skipped,
        saveSkippedVersion: (version) async => skipped = version,
        installedVersion: '0.2.0',
        releaseBuild: 98,
      );
      addTearDown(first.close);
      await first.checkAtStartup();
      expect(notice?.version, '0.2.0 (98)');
      await first.skip();
      expect(notice, isNull);
      expect(skipped, '0.2.0+98');

      final second = _coordinator(
        showNotice: (value) => notice = value,
        loadSkippedVersion: () async => skipped,
        installedVersion: '0.2.0',
        releaseBuild: 99,
      );
      addTearDown(second.close);
      await second.checkAtStartup();
      expect(notice?.version, '0.2.0 (99)');
    },
  );

  test('manual mode performs no startup check', () async {
    var requests = 0;
    final coordinator = _coordinator(
      showNotice: (_) => fail('Manual mode published an update'),
      loadSkippedVersion: () async => null,
      onRequest: () => requests++,
    );
    addTearDown(coordinator.close);
    await coordinator.checkAtStartup(mode: DesktopUpdateMode.manual);
    expect(requests, 0);
  });

  test(
    'automatic download reports bytes and waits for an explicit handoff',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nauterm-update-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ready = Completer<void>();
      final progress = <double>[];
      var installerCalls = 0;
      const package = 'Nauterm-0.2.0-macos-arm64.dmg';
      const content = [1, 2, 3, 4];
      final service = DesktopUpdateService(
        repository: 'korvect/nauterm',
        target: const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.macos,
          architecture: DesktopUpdateArchitecture.arm64,
        ),
        stagingRoot: directory,
        processRunner: (executable, arguments) async {
          expect(executable, '/usr/bin/open');
          expect(arguments.single, endsWith(package));
          installerCalls++;
          return ProcessResult(1, 0, '', '');
        },
        client: MockClient.streaming((request, _) async {
          if (request.url.host == 'raw.githubusercontent.com') {
            return http.StreamedResponse(const Stream.empty(), 404);
          }
          if (request.url.path.endsWith('/$package')) {
            return http.StreamedResponse(
              Stream.fromIterable([
                content.take(2).toList(),
                content.skip(2).toList(),
              ]),
              200,
              contentLength: content.length,
            );
          }
          final body = request.url.path.endsWith('/SHA256SUMS.txt')
              ? '${sha256.convert(content)}  $package\n'
              : jsonEncode({
                  'tag_name': 'v0.2.0',
                  'html_url': 'https://example.com/releases/0.2.0',
                  'assets': [
                    {
                      'name': package,
                      'browser_download_url': 'https://example.com/$package',
                      'size': content.length,
                    },
                    {
                      'name': 'SHA256SUMS.txt',
                      'browser_download_url':
                          'https://example.com/SHA256SUMS.txt',
                      'size': 100,
                    },
                  ],
                });
          return http.StreamedResponse(Stream.value(utf8.encode(body)), 200);
        }),
      );
      StartupUpdatePhase? phase;
      final coordinator = _coordinator(
        showNotice: (notice) {
          phase = notice?.phase;
          if (notice?.progress case final value?) progress.add(value);
          if (phase == StartupUpdatePhase.ready) ready.complete();
        },
        loadSkippedVersion: () async => null,
        serviceOverride: service,
      );
      addTearDown(coordinator.close);

      await coordinator.checkAtStartup(mode: DesktopUpdateMode.download);
      await ready.future.timeout(const Duration(seconds: 5));

      expect(progress, [0, 0.5, 1]);
      expect(installerCalls, 0);
      expect(phase, StartupUpdatePhase.ready);
      await coordinator.update();
      expect(installerCalls, 1);
      expect(phase, StartupUpdatePhase.installerLaunched);
    },
  );
}

StartupUpdateCoordinator _coordinator({
  required StartupUpdateNoticeSink showNotice,
  required SkippedUpdateVersionLoader loadSkippedVersion,
  SkippedUpdateVersionSaver? saveSkippedVersion,
  VoidCallback? onRequest,
  DesktopUpdateService? serviceOverride,
  String installedVersion = '0.1.0',
  int? releaseBuild,
}) {
  final service =
      serviceOverride ??
      DesktopUpdateService(
        repository: 'korvect/nauterm',
        target: const DesktopUpdateTarget(
          platform: DesktopUpdatePlatform.windows,
          architecture: DesktopUpdateArchitecture.x86_64,
        ),
        client: MockClient((request) async {
          onRequest?.call();
          if (request.url.host == 'raw.githubusercontent.com') {
            if (releaseBuild == null) return http.Response('', 404);
            return http.Response(
              jsonEncode({
                'tag': 'v0.2.0',
                'version': '0.2.0',
                'build': releaseBuild,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.2.0',
              'name': 'Nauterm 0.2.0',
              'body': 'Release notes',
              'html_url': 'https://example.com/releases/0.2.0',
              'assets': [
                {
                  'name': 'Nauterm-0.2.0-windows-x86_64-setup.exe',
                  'browser_download_url': 'https://example.com/nauterm.exe',
                  'size': 100,
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'browser_download_url': 'https://example.com/SHA256SUMS.txt',
                  'size': 100,
                },
              ],
            }),
            200,
          );
        }),
      );
  return StartupUpdateCoordinator(
    showNotice: showNotice,
    loadSkippedVersion: loadSkippedVersion,
    saveSkippedVersion: saveSkippedVersion ?? (_) async {},
    restart: (_) async {},
    service: service,
    loadPackageInfo: () async => PackageInfo(
      appName: 'Nauterm',
      packageName: 'com.korvect.nauterm',
      version: installedVersion,
      buildNumber: '1',
    ),
  );
}
