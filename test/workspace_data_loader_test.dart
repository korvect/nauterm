import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/ai/ai_config.dart';
import 'package:nauterm/app/nauterm_app.dart';
import 'package:nauterm/app/nauterm_localizations.dart';
import 'package:nauterm/data/ai_provider_store.dart';
import 'package:nauterm/data/nauterm_config_store.dart';
import 'package:nauterm/data/nauterm_data_store.dart';
import 'package:nauterm/data/nauterm_paths.dart';
import 'package:nauterm/data/workspace_data_loader.dart';
import 'package:nauterm/terminal/terminal_recording_config.dart';
import 'package:nauterm/workspace/nauterm_workspace.dart';
import 'package:nauterm/workspace/workspace_state_store.dart';

void main() {
  _PresentedTestBinding();

  test(
    'workspace worker returns decrypted records, files and retention results',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-workspace-load-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = NautermPaths(
        configDirectory: directory,
        dataDirectory: directory,
      );
      final store = NautermDataStore.openPath(paths.databasePath);
      store.initEncryption();
      final groupId = store.saveGroup(const HostGroup(name: 'Production'));
      final remoteId = store.saveHost(
        HostEntry(
          name: 'Remote host',
          type: NautermHostType.remote,
          host: 'example.test',
          password: 'stored-password',
          telnetEnabled: true,
          telnetPassword: 'stored-telnet-password',
          environmentVariables: const [
            HostEnvironmentVariable(variable: 'TERM', value: 'xterm'),
          ],
          groupId: groupId,
          config: const {
            'icon': 'cisco',
            'ssh': {'compatibility_mode': true},
          },
        ),
      );
      final serialId = store.saveHost(
        const HostEntry(
          name: 'Serial host',
          type: NautermHostType.serial,
          serialPort: '/dev/cu.test-console',
          serialBaudRate: 115200,
        ),
      );
      store.saveSftpFavoritePath(
        SftpFavoritePathEntry(
          scope: SftpFavoriteScope.remote,
          hostId: remoteId,
          path: '/srv/data',
        ),
      );
      store.saveKey(
        const KeyEntry(
          name: 'Saved key',
          privateKey: 'private key',
          passphrase: 'key passphrase',
        ),
      );
      store.saveAiProvider(
        const AiProviderEntry(
          name: 'Provider',
          protocol: 'openai',
          baseUrl: 'https://example.test',
          model: 'model',
          apiKey: 'provider-secret',
          config: {},
          active: true,
        ),
      );
      final old = DateTime.now().toUtc().subtract(const Duration(days: 10));
      store.saveTerminalLog(
        TerminalLogEntry(
          id: '01979f62-8548-7000-8000-000000000401',
          title: 'Expired log',
          captureFile: '',
          startedAt: old,
          endedAt: old,
        ),
      );
      store.dispose();
      await paths.knownHostsFile.writeAsString('example.test ssh-ed25519 test');
      await paths.shellHistoryFile.writeAsString('1700000000000;pwd\n');

      final data = await loadNautermWorkspaceData(
        paths,
        const NautermRecordingConfig(retentionDays: 1),
      );
      expect(data.groups.single.name, 'Production');
      expect(data.hosts, hasLength(2));
      final remote = data.hosts.singleWhere(
        (host) => host.type == NautermHostType.remote,
      );
      expect(remote.password, isNull);
      expect(remote.config['icon'], 'cisco');
      final details = await loadNautermHostDetails(
        paths.databasePath,
        remote.id!,
      );
      expect(details?.uuid, remote.uuid);
      expect(details?.password, 'stored-password');
      expect(details?.telnetPassword, 'stored-telnet-password');
      expect(details?.environmentVariables.single.toJson(), {
        'variable': 'TERM',
        'value': 'xterm',
      });
      expect(details?.config, remote.config);
      final favorites = await loadNautermRemoteSftpFavorites(
        paths.databasePath,
        remoteId,
      );
      expect(favorites.map((favorite) => favorite.path), ['/srv/data']);
      expect(
        await loadNautermRemoteSftpFavorites(paths.databasePath, serialId),
        isEmpty,
      );
      expect(data.keys.single.name, 'Saved key');
      expect(data.keys.single.privateKey, isNull);
      expect(data.keys.single.passphrase, isNull);
      expect(data.aiProviders.single.apiKey, 'provider-secret');
      expect(data.knownHostsText, contains('ssh-ed25519'));
      expect(data.shellHistory.single.command, 'pwd');
      expect(data.deletedLogIds, {'01979f62-8548-7000-8000-000000000401'});
      expect(data.terminalLogs, isEmpty);

      final reopened = NautermDataStore.openPath(paths.databasePath);
      addTearDown(reopened.dispose);
      expect(reopened.listHosts(), hasLength(2));
      expect(reopened.getHost(remote.id!)!.password, 'stored-password');
      expect(reopened.getKey(data.keys.single.id!)!.privateKey, 'private key');
      expect(
        reopened.getKey(data.keys.single.id!)!.passphrase,
        'key passphrase',
      );
      expect(reopened.listTerminalLogs(), isEmpty);
    },
  );

  test(
    'provider catalog loads asynchronously and seeds the UI cache',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-provider-load-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = NautermPaths(
        configDirectory: directory,
        dataDirectory: directory,
      );
      final store = NautermDataStore.openPath(paths.databasePath);
      store.initEncryption();
      store.saveAiProvider(
        const AiProviderEntry(
          name: 'Background provider',
          protocol: 'openai',
          baseUrl: 'https://example.test',
          model: 'model',
          apiKey: 'secret',
          config: {},
          active: true,
        ),
      );
      store.dispose();
      final providers = AiProviderStore(paths);
      final catalog = await providers.loadCatalogAsync(
        const AiAssistantConfig(),
      );
      expect(catalog.active.config.apiKey, 'secret');
      await paths.databaseFile.rename('${paths.databasePath}.backup');
      expect(providers.listProviders().single.name, 'Background provider');
      expect(
        (await providers.loadCatalogAsync(const AiAssistantConfig()))
            .active
            .config
            .apiKey,
        'secret',
      );
      expect(await paths.databaseFile.exists(), isFalse);
    },
  );

  test('unreadable shell history does not block loading hosts', () async {
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-workspace-history-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    final store = NautermDataStore.openPath(paths.databasePath);
    try {
      store.initEncryption();
      store.saveHost(
        const HostEntry(
          name: 'Host',
          type: NautermHostType.remote,
          host: 'example.test',
        ),
      );
    } finally {
      store.dispose();
    }
    await paths.shellHistoryFile.writeAsBytes([0xff]);

    final workspace = await loadNautermWorkspaceData(
      paths,
      const NautermRecordingConfig(),
    );
    expect(workspace.hosts.single.host, 'example.test');
    expect(workspace.shellHistory, isEmpty);
  });

  testWidgets(
    'Groups and Hosts animate until the background data is available',
    (tester) async {
      final result = Completer<NautermWorkspaceData>();
      var loading = false;
      final controller = NautermWorkspaceController(
        dataLoader: (_, _) {
          loading = true;
          return result.future;
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        NautermApp(onOpenSettings: () {}, workspaceController: controller),
      );
      await tester.pump(const Duration(milliseconds: 150));
      final wait = Stopwatch()..start();
      while (!loading && wait.elapsed < const Duration(seconds: 5)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(loading, isTrue);
      final indicators = find.byType(CircularProgressIndicator);
      expect(indicators, findsNWidgets(2));
      CustomPainter painterAt(int index) => tester
          .widget<CustomPaint>(
            find.descendant(
              of: indicators.at(index),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!;
      final groupsBefore = painterAt(0);
      final hostsBefore = painterAt(1);
      await tester.pump(const Duration(milliseconds: 200));
      expect(painterAt(0).shouldRepaint(groupsBefore), isTrue);
      expect(painterAt(1).shouldRepaint(hostsBefore), isTrue);
      expect(result.isCompleted, isFalse);

      result.complete(
        const NautermWorkspaceData(
          groups: [HostGroup(id: 1, name: 'Loaded group')],
          hosts: [
            HostEntry(
              id: 2,
              name: 'Loaded host',
              type: NautermHostType.remote,
              host: 'example.test',
            ),
          ],
        ),
      );
      await tester.pump();
      expect(find.text('Loaded group'), findsOneWidget);
      expect(find.text('Loaded host'), findsOneWidget);
      expect(indicators, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Logs can retry a failed initial load', (tester) async {
    final requests = <Completer<NautermWorkspaceData>>[];
    final controller = NautermWorkspaceController(
      dataLoader: (_, _) {
        final request = Completer<NautermWorkspaceData>();
        requests.add(request);
        return request.future;
      },
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('Logs'));
    await tester.pump(const Duration(milliseconds: 200));
    await _pumpUntil(tester, () => requests.length == 1);
    expect(find.text('Loading logs…'), findsOneWidget);
    expect(find.text('No terminal sessions recorded yet.'), findsNothing);

    requests.single.completeError(
      StateError('Log store temporarily unavailable'),
    );
    final retry = find.text('Retry loading logs');
    await _pumpUntil(tester, () => retry.evaluate().isNotEmpty);
    expect(
      find.text('Bad state: Log store temporarily unavailable'),
      findsOneWidget,
    );
    await tester.tap(retry);
    await _pumpUntil(tester, () => requests.length == 2);
    expect(find.text('Loading logs…'), findsOneWidget);

    requests.last.complete(
      NautermWorkspaceData(
        terminalLogs: [
          TerminalLogEntry(
            id: '01979f62-8548-7000-8000-000000000402',
            title: 'Recovered log',
            captureFile: '',
            startedAt: DateTime.utc(2026, 11, 26),
          ),
        ],
      ),
    );
    final recovered = find.byKey(
      const ValueKey('01979f62-8548-7000-8000-000000000402'),
    );
    await _pumpUntil(tester, () => recovered.evaluate().isNotEmpty);
    expect(retry, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'local data key failure blocks the workspace and can retry on macOS',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-key-dialog-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = NautermPaths(
        configDirectory: directory,
        dataDirectory: directory,
      );
      File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
      final requests = <Completer<NautermWorkspaceData>>[];
      final controller = NautermWorkspaceController(
        dataPaths: paths,
        dataLoader: (_, _) {
          final request = Completer<NautermWorkspaceData>();
          requests.add(request);
          return request.future;
        },
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      });
      var ready = false;
      unawaited(controller.initialDataReady.then((_) => ready = true));

      await tester.pumpWidget(
        NautermApp(onOpenSettings: () {}, workspaceController: controller),
      );
      await tester.pump(const Duration(milliseconds: 150));
      await _pumpUntil(tester, () => requests.length == 1);
      requests.single.completeError(const NautermLocalDataKeyUnavailable());
      final dialog = find.text('Unable to unlock local data');
      await _pumpUntil(tester, () => dialog.evaluate().isNotEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.tapAt(const Offset(12, 100));
      await tester.pump();
      expect(dialog, findsOneWidget);
      expect(find.text('Quit'), findsOneWidget);
      expect(find.text('Restart'), findsOneWidget);
      expect(ready, isFalse);

      final retry = find.text('Retry');
      if (Platform.isMacOS) {
        await tester.tap(retry);
        await _pumpUntil(tester, () => requests.length == 2);
        requests.last.completeError(const NautermLocalDataKeyUnavailable());
        await tester.pump();
        expect(dialog, findsOneWidget);
        expect(ready, isFalse);

        await tester.tap(retry);
        await _pumpUntil(tester, () => requests.length == 3);
        requests.last.complete(const NautermWorkspaceData());
        await _pumpUntil(tester, () => ready);
        expect(dialog, findsNothing);
      } else {
        expect(retry, findsNothing);
      }
    },
  );

  testWidgets('a locked data directory shows the workspace and startup alert', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('nauterm-data-lock-');
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    var loadCount = 0;
    final controller = NautermWorkspaceController(
      dataPaths: paths,
      dataDirectoryUnavailable: true,
      dataLoader: (_, _) async {
        loadCount++;
        return const NautermWorkspaceData();
      },
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      directory.deleteSync(recursive: true);
    });

    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    final alert = find.text('Unable to access local data');
    await _pumpUntil(tester, () => alert.evaluate().isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    expect(alert, findsOneWidget);
    expect(find.text('Quit'), findsOneWidget);
    expect(find.text('Restart'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(loadCount, 0);
    expect(directory.listSync(), isEmpty);
  });

  testWidgets('host chaining prepends SSH hosts and only applies on Save', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = NautermWorkspaceController(
      dataLoader: (_, _) async => const NautermWorkspaceData(
        hosts: [
          HostEntry(
            id: 1,
            uuid: 'one',
            name: 'Gateway',
            host: 'gateway.test',
            type: NautermHostType.remote,
            sshEnabled: true,
          ),
          HostEntry(
            id: 2,
            uuid: 'two',
            name: 'Middle',
            host: 'middle.test',
            type: NautermHostType.remote,
            sshEnabled: true,
          ),
          HostEntry(
            id: 3,
            uuid: 'three',
            name: 'Telnet only',
            host: 'telnet.test',
            type: NautermHostType.remote,
            sshEnabled: false,
            telnetEnabled: true,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(tester, () => find.text('Gateway').evaluate().isNotEmpty);
    Future<void> tap(Finder item) async {
      await Scrollable.ensureVisible(tester.element(item), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap(find.text('New host'));
    await tap(find.byKey(const ValueKey('protocol-show-more')).first);
    final entry = find.byKey(const ValueKey('host-chain-field'));
    await tap(entry);
    final editor = find.byKey(const ValueKey('host-chain-editor'));
    Finder inEditor(String text) =>
        find.descendant(of: editor, matching: find.text(text));
    expect(inEditor('Edit Chain'), findsOneWidget);
    for (final name in ['Middle', 'Gateway']) {
      await tap(inEditor('Add host'));
      expect(inEditor('Telnet only'), findsNothing);
      await tap(inEditor(name));
    }
    expect(
      tester.getTopLeft(inEditor('Gateway')).dy,
      lessThan(tester.getTopLeft(inEditor('Middle')).dy),
    );
    // Without a custom or detected OS icon, chain cards use the same
    // initial avatars as the workspace, regardless of the host icon mode.
    expect(inEditor('G'), findsOneWidget);
    expect(inEditor('M'), findsOneWidget);
    await tap(inEditor('Save'));
    expect(find.text('Gateway → Middle'), findsOneWidget);
    await tap(entry);
    await tap(inEditor('Clear'));
    await tap(find.byTooltip('Back').last);
    expect(find.text('Gateway → Middle'), findsOneWidget);
    await tap(entry);
    await tap(inEditor('Clear'));
    await tap(inEditor('Save'));
    expect(find.text('Host Chaining'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('loaded empty logs keep the table header and empty body', (
    tester,
  ) async {
    final controller = NautermWorkspaceController(
      dataLoader: (_, _) async => const NautermWorkspaceData(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await tester.tap(find.text('Logs'));
    final empty = find.text('No terminal sessions recorded yet.');
    await _pumpUntil(tester, () => empty.evaluate().isNotEmpty);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('logs-table-body')),
        matching: empty,
      ),
      findsOneWidget,
    );
    for (final label in const ['Date', 'User', 'Host', 'Actions']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('loaded empty known hosts follow the selected language', (
    tester,
  ) async {
    final previousLanguage = appLanguage;
    final previousLocalizations = NautermLocalizations.current;
    await tester.runAsync(
      () => NautermLocalizations.load(const Locale('zh', 'CN')),
    );
    setAppLanguage(AppLanguage.english);
    addTearDown(() {
      setAppLanguage(previousLanguage);
      NautermLocalizations.current = previousLocalizations;
    });
    final controller = NautermWorkspaceController(
      dataLoader: (_, _) async => const NautermWorkspaceData(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await tester.tap(find.text('Known Hosts'));
    await _pumpUntil(
      tester,
      () => find.text('No known hosts yet.').evaluate().isNotEmpty,
    );

    setAppLanguage(AppLanguage.simplifiedChinese);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('暂无已知主机。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new group can create and select a root parent group', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-workspace-group-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
    final controller = NautermWorkspaceController(
      dataPaths: paths,
      dataLoader: (_, _) async => const NautermWorkspaceData(),
    );
    addTearDown(controller.dispose);
    var ready = false;
    unawaited(controller.initialDataReady.then((_) => ready = true));
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(tester, () => ready);

    Finder field(String label) => find.descendant(
      of: find.ancestor(
        of: find.text(label),
        matching: find.byType(InputDecorator),
      ),
      matching: find.byType(TextField),
    );

    await tester.tap(find.byTooltip('New host actions'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('New group'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(field('Name *'), 'Child group');

    final parentField = field('Parent group');
    await tester.tap(parentField);
    await tester.enterText(parentField, 'Root parent');
    await tester.pump();
    await tester.tap(find.text('Create group Root parent'));
    await tester.pump();
    expect(parentField, findsNothing);
    expect(
      tester.widget<TextField>(field('Name *')).controller!.text,
      'Root parent',
    );

    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(
      tester.widget<TextField>(field('Name *')).controller!.text,
      'Child group',
    );
    expect(
      tester.widget<TextField>(parentField).controller!.text,
      'Root parent',
    );
    expect(
      find.byKey(const ValueKey('workspace-select-menu:Parent group')),
      findsNothing,
    );
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpWidget(const SizedBox.shrink());

    final store = NautermDataStore.openPath(paths.databasePath);
    addTearDown(store.dispose);
    final groups = store.listGroups();
    final parent = groups.singleWhere((group) => group.name == 'Root parent');
    final child = groups.singleWhere((group) => group.name == 'Child group');
    expect(parent.parentId, isNull);
    expect(child.parentId, parent.id);
  });

  testWidgets('empty groups and packages retain localized breadcrumbs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousLanguage = appLanguage;
    final previousLocalizations = NautermLocalizations.current;
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-scoped-empty-',
    );
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
    final controller = NautermWorkspaceController(
      dataPaths: paths,
      dataLoader: (_, _) async => const NautermWorkspaceData(
        groups: [HostGroup(id: 41, name: 'Empty group fixture')],
        snippetPackages: [
          SnippetPackageEntry(id: 42, name: 'Empty package fixture'),
        ],
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      directory.deleteSync(recursive: true);
      setAppLanguage(previousLanguage);
      NautermLocalizations.current = previousLocalizations;
    });
    var ready = false;
    unawaited(controller.initialDataReady.then((_) => ready = true));
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(tester, () => ready);
    await tester.runAsync(
      () => NautermLocalizations.load(const Locale('zh', 'CN')),
    );
    setAppLanguage(AppLanguage.simplifiedChinese);
    await tester.pumpAndSettle();

    final group = find.byKey(const ValueKey('workspace-item-card:group:41'));
    expect(
      find.descendant(of: group, matching: find.text('0 个主机')),
      findsOneWidget,
    );
    await tester.tap(group);
    await tester.pump();
    await tester.tap(group);
    await tester.pump();
    expect(find.text('暂无主机'), findsOneWidget);
    expect(find.text('添加主机以保存连接信息，并快速打开远程会话。'), findsOneWidget);
    expect(find.text('主机'), findsWidgets);

    await tester.tap(find.text('代码片段'));
    await tester.pumpAndSettle();
    final package = find.byKey(
      const ValueKey('workspace-item-card:snippet-package:42'),
    );
    await tester.tap(package);
    await tester.pump();
    expect(package, findsOneWidget);
    expect(find.text('暂无代码片段'), findsNothing);
    await tester.tap(package);
    await tester.pump();
    expect(package, findsNothing);
    expect(find.text('暂无代码片段'), findsOneWidget);
    expect(find.text('将常用命令保存为代码片段，以便在每个终端中使用。'), findsOneWidget);
    expect(find.text('代码片段'), findsNWidgets(2));
  });

  testWidgets('saved serial host cards show only the protocol label', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-serial-card-',
    );
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
    final controller = NautermWorkspaceController(
      dataPaths: paths,
      dataLoader: (_, _) async => const NautermWorkspaceData(
        hosts: [
          HostEntry(
            id: 43,
            name: 'Serial host fixture',
            type: NautermHostType.serial,
            serialPort: '/dev/cu.fixture-console',
            serialBaudRate: 115200,
          ),
        ],
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      directory.deleteSync(recursive: true);
    });
    var ready = false;
    unawaited(controller.initialDataReady.then((_) => ready = true));
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(tester, () => ready);

    final card = find.byKey(const ValueKey('workspace-item-card:host:43'));
    expect(
      find.descendant(of: card, matching: find.text('serial')),
      findsOneWidget,
    );
  });

  testWidgets('localized host search hints use working filter syntax', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final previousLanguage = appLanguage;
    final previousLocalizations = NautermLocalizations.current;
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-host-search-',
    );
    final paths = NautermPaths(
      configDirectory: directory,
      dataDirectory: directory,
    );
    File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
    addTearDown(() => directory.deleteSync(recursive: true));
    final controller = NautermWorkspaceController(
      dataPaths: paths,
      dataLoader: (_, _) async => const NautermWorkspaceData(
        groups: [HostGroup(id: 21, name: 'Production')],
        tags: [TagEntry(id: 31, uuid: 'test-tag', name: 'Linux')],
        hosts: [
          HostEntry(
            id: 41,
            name: 'Search target',
            type: NautermHostType.remote,
            host: 'example.com',
            username: 'user',
            groupId: 21,
            tagUuids: ['test-tag'],
          ),
          HostEntry(
            id: 42,
            name: 'Other search target',
            type: NautermHostType.remote,
            host: 'example.net',
          ),
        ],
      ),
    );
    addTearDown(() {
      controller.dispose();
      setAppLanguage(previousLanguage);
      NautermLocalizations.current = previousLocalizations;
    });
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(
      tester,
      () => find.text('Search target').evaluate().isNotEmpty,
    );
    final hostSearch = find.descendant(
      of: find.byKey(const ValueKey('host-search-input')),
      matching: find.byType(TextField),
    );
    for (final (language, prefix, conjunction) in const [
      (AppLanguage.spanish, 'Buscar por', 'o'),
      (AppLanguage.spanishSpain, 'Buscar por', 'o'),
      (AppLanguage.latinAmericanSpanish, 'Buscar por', 'o'),
      (AppLanguage.esperanto, 'Serĉu laŭ', 'aŭ'),
    ]) {
      final localizations = await tester.runAsync(
        () => NautermLocalizations.load(language.locale!),
      );
      setAppLanguage(language);
      await tester.pump();
      await tester.enterText(hostSearch, '');
      await tester.pump();
      expect(
        find.text(
          language == AppLanguage.esperanto ? '1 gastiganto' : '1 equipo',
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(hostSearch).decoration!.hintText,
        '$prefix host:, group:, username:, tag: $conjunction user@example.com',
      );
      await tester.enterText(
        hostSearch,
        'host:example.com group:Production username:user tag:Linux',
      );
      await tester.pump();
      expect(find.text('Search target'), findsOneWidget);
      expect(find.text('Other search target'), findsNothing);

      await tester.tap(
        find.byTooltip(localizations!.tr('common.label.quickConnect')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final quickSearch = find.descendant(
        of: find.byKey(const ValueKey('quick-connect-direct-row')),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(quickSearch).decoration!.hintText,
        '$prefix host:, group:, tag: $conjunction user@example.com',
      );
      expect(find.text('Other search target'), findsOneWidget);
      await tester.enterText(
        quickSearch,
        'host:example.com group:Production tag:Linux',
      );
      await tester.pump();
      expect(find.text('Other search target'), findsNothing);
      await tester.enterText(quickSearch, 'user@example.com');
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == 'user@example.com',
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'opening history owned by a hidden workspace returns to its live chat',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-workspace-chat-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = NautermPaths(
        configDirectory: directory,
        dataDirectory: directory,
      );
      File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
      final store = NautermDataStore.openPath(paths.databasePath);
      store.initEncryption();
      store.saveAiConversation(
        const AiConversationEntry(
          title: 'Shared example',
          scope: 'workspace',
          messages: [
            AiMessageEntry(role: 'user', content: 'hello', sequence: 0),
          ],
        ),
      );
      store.dispose();
      final controller = NautermWorkspaceController(
        dataPaths: paths,
        dataLoader: (_, _) async => const NautermWorkspaceData(),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      });
      var ready = false;
      unawaited(controller.initialDataReady.then((_) => ready = true));
      await tester.pumpWidget(
        NautermApp(onOpenSettings: () {}, workspaceController: controller),
      );
      await _pumpUntil(tester, () => ready);
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await tap(find.text('Default').first);
      await tap(find.byTooltip('Show AI Assistant'));
      await tap(find.byTooltip('Conversation history'));
      await tap(find.text('Shared example'));
      final composer = find.byKey(const ValueKey('ai-assistant-composer'));
      await tester.enterText(composer, 'Only in Default');
      await tap(find.byTooltip('Hide AI Assistant'));
      await tap(find.text('New workspace'));
      await tap(
        find
            .descendant(
              of: find.byType(GridView),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tap(find.byTooltip('Show AI Assistant'));
      await tap(find.byTooltip('Conversation history'));
      expect(find.byTooltip('Delete conversation'), findsNothing);
      await tap(find.text('Open in Default'));
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Only in Default',
      );
    },
  );

  testWidgets(
    'approved assistant edits stay in the current unsaved host draft',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = Directory.systemTemp.createTempSync(
        'nauterm-assistant-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final paths = NautermPaths(
        configDirectory: directory,
        dataDirectory: directory,
      );
      File(nautermLinuxDefaultConfigAsset).copySync(paths.configFile.path);
      final store = NautermDataStore.openPath(paths.databasePath);
      store.initEncryption();
      final id = store.saveKey(
        const KeyEntry(
          name: 'Test key',
          privateKey: 'dummy-private',
          passphrase: 'dummy-passphrase',
        ),
      );
      final savedKey = store.getKey(id)!;
      final hostId = store.saveHost(
        const HostEntry(
          name: 'Existing',
          type: NautermHostType.remote,
          host: 'example.test',
          port: 22,
          password: 'dummy-password',
          telnetPassword: 'dummy-telnet',
          environmentVariables: [
            HostEnvironmentVariable(variable: 'TOKEN', value: 'dummy-env'),
          ],
        ),
      );
      final savedHost = store.getHost(hostId)!;
      store.dispose();
      final controller = NautermWorkspaceController(
        dataPaths: paths,
        dataLoader: (_, _) async => NautermWorkspaceData(
          keys: [savedKey],
          hosts: [savedHost],
          terminalLogs: [
            TerminalLogEntry(
              id: 'log-1',
              title: 'Example',
              captureFile: 'dummy-capture',
              startedAt: DateTime(2026),
              endedAt: DateTime(2026, 2),
            ),
          ],
          groups: const [
            HostGroup(id: 1, name: 'Dev'),
            HostGroup(id: 2, name: 'dev'),
          ],
          knownHostsText: 'node.test ssh-ed25519 dummy-host-key',
        ),
      );
      addTearDown(controller.dispose);
      var ready = false;
      unawaited(controller.initialDataReady.then((_) => ready = true));
      await tester.pumpWidget(
        NautermApp(onOpenSettings: () {}, workspaceController: controller),
      );
      await _pumpUntil(tester, () => ready);
      final registry = controller.debugWorkspaceCapabilities;
      Future<Map> invoke(
        String name, [
        Map<String, String> fields = const {},
      ]) async {
        final args = {'explanation': 'Test requested edits', ...fields};
        final handler = registry.action(name, args)!;
        return await handler(args, () => false) as Map;
      }

      await invoke('open_workspace_editor', {
        'resource': 'host',
        'resource_id': 'new',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final draft = await invoke('read_workspace_draft');
      expect(draft['resource'], 'host');
      expect(draft['fields'], isNot(contains('password')));
      final patch = {
        'draft_token': draft['draft_token'] as String,
        'name': 'Draft name',
        'address': 'example.test',
      };
      final change = await invoke('update_workspace_draft', patch);
      expect(change['saved'], false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('example.test'), findsOneWidget);
      expect(find.byTooltip('Undo AI changes'), findsOneWidget);
      await expectLater(
        invoke('update_workspace_draft', patch),
        throwsStateError,
      );
      final updated = await invoke('read_workspace_draft');
      final nameField = find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == 'Draft name',
      );
      await tester.enterText(nameField, 'My manual edit');
      await tester.pump();
      await expectLater(
        invoke('update_workspace_draft', {
          ...patch,
          'draft_token': updated['draft_token'] as String,
        }),
        throwsStateError,
      );
      await tester.tap(find.byTooltip('Undo AI changes'));
      await tester.pump();
      final undone = await invoke('read_workspace_draft');
      expect(undone['fields']['name'], 'My manual edit');
      expect(undone['fields']['address'], draft['fields']['address']);
      final saved = await invoke('search_workspace', {'resource': 'host'});
      expect(saved['items'], hasLength(1));
      expect(saved.toString(), isNot(contains('dummy-')));
      final logs = await invoke('search_workspace', {'resource': 'log'});
      expect(logs['items'].single['id'], 'log-1');
      expect(logs.toString(), isNot(contains('dummy-')));
      Future<Map> open(Map<String, String> values) async {
        final task = invoke('open_workspace_editor', values);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        return task;
      }

      await expectLater(
        invoke('open_workspace_editor', {
          'resource': 'group',
          'resource_name': 'dev',
          'name': 'Wrong',
        }),
        throwsStateError,
      );
      expect(
        registry.validate('open_workspace_editor', {
          'resource': 'identity',
          'resource_id': 'new',
          'password': 'secret',
          'explanation': 'Invalid',
        }),
        isNull,
      );
      var edited = false;
      final changing = invoke('open_workspace_editor', {
        'resource': 'host',
        'resource_name': 'existing',
        'port': '2022',
      }).whenComplete(() => edited = true);
      await _pumpUntil(tester, () => edited);
      expect((await changing)['saved'], false);
      await tester.pump(const Duration(milliseconds: 400));
      final hostDraft = await invoke('read_workspace_draft');
      expect(hostDraft['fields']['port'], '2022');
      expect(hostDraft.toString(), isNot(contains('dummy-')));
      expect(
        (await invoke('search_workspace', {
          'resource': 'host',
        }))['items'].single['port'],
        22,
      );
      final key = await open({
        'resource': 'key',
        'resource_name': 'Test key',
        'name': 'Renamed',
      });
      expect(key['saved'], false);
      final renamed = await invoke('read_workspace_draft');
      expect(renamed['fields'], {'name': 'Renamed'});
      expect(
        (await invoke('search_workspace', {'resource': 'key'})).toString(),
        isNot(contains('dummy-')),
      );
      final identity = await open({
        'resource': 'identity',
        'resource_id': 'new',
        'name': 'Operator',
        'username': 'ops',
        'key_id': id.toString(),
      });
      expect(identity['saved'], false);
      expect((await invoke('read_workspace_draft'))['fields'], {
        'name': 'Operator',
        'username': 'ops',
        'key_id': id.toString(),
      });
      await open({
        'resource': 'proxy',
        'resource_id': 'new',
        'name': 'Local proxy',
        'address': 'localhost',
        'proxy_type': 'http',
        'port': '8123',
      });
      final proxy = await invoke('read_workspace_draft');
      expect(proxy['fields']['port'], '8123');
      expect(proxy['fields'], isNot(contains('password')));
      final records = await invoke('search_workspace', {
        'resource': 'known_host',
      });
      expect(records.toString(), isNot(contains('dummy-host-key')));
      await invoke('manage_workspace_record', {
        'resource': 'known_host',
        'resource_id': records['items'].single['id'] as String,
        'action': 'details',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('node.test'), findsOneWidget);
      await open({
        'resource': 'snippet',
        'resource_id': 'new',
        'description': 'Example',
        'script': 'echo ok',
      });
      expect(
        (await invoke('read_workspace_draft'))['fields']['script'],
        'echo ok',
      );
      await open({
        'resource': 'port_forward',
        'resource_id': 'new',
        'forward_type': 'remote',
        'bind_port': '9090',
      });
      expect(
        (await invoke('read_workspace_draft'))['fields']['forward_type'],
        'remote',
      );
      final guarded = expectLater(
        invoke('open_workspace_editor', {
          'resource': 'host',
          'resource_id': 'new',
          'name': 'Overwrite',
        }),
        throwsStateError,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await guarded;
      expect(
        (await invoke('read_workspace_draft'))['fields']['name'],
        'My manual edit',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('workspace toolbar searches can focus and show empty results', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = Directory.systemTemp.createTempSync(
      'nauterm-workspace-search-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final controller = NautermWorkspaceController(
      workspaceStateStore: WorkspaceStateStore(
        NautermPaths(configDirectory: directory, dataDirectory: directory),
      ),
      dataLoader: (_, _) async => const NautermWorkspaceData(),
    );
    addTearDown(controller.dispose);
    var ready = false;
    unawaited(controller.initialDataReady.then((_) => ready = true));
    await tester.pumpWidget(
      NautermApp(onOpenSettings: () {}, workspaceController: controller),
    );
    await _pumpUntil(tester, () => ready);

    const pages = {
      'Keychain': 'No keychain items found.',
      'Proxies': 'No matching proxies',
      'Port Forwarding': 'No matching forwarding rules',
      'Snippets': 'No snippets found.',
      'Known Hosts': 'No matching known hosts.',
    };
    final field = find.byKey(const ValueKey('workspace-toolbar-search-field'));
    for (final MapEntry(key: page, value: emptyTitle) in pages.entries) {
      final tooltip = find.byTooltip(page);
      await tester.tap(
        tooltip.evaluate().isNotEmpty ? tooltip : find.text(page),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await tester.pump();
      final search = tester.widget<TextField>(field);
      expect(
        search.focusNode?.hasFocus,
        isTrue,
        reason: '$page search did not receive focus.',
      );
      expect(search.style?.fontWeight, FontWeight.w400);
      expect(search.decoration?.hintStyle?.fontWeight, FontWeight.w400);
      await tester.enterText(field, 'missing-test-result');
      await tester.pump();
      expect(find.text(emptyTitle), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  final wait = Stopwatch()..start();
  while (!condition() && wait.elapsed < const Duration(seconds: 5)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

class _PresentedTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  Future<void> get waitUntilFirstFrameRasterized => Future<void>.value();
}
