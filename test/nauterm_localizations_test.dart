import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialApp, MaterialLocalizations;
import 'package:nauterm/app/nauterm_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('supports all application locales', () {
    expect(NautermLocalizations.supportedLocales, const [
      Locale('en'),
      Locale('zh', 'CN'),
      Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
      Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'HK',
      ),
      Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'MO',
      ),
      Locale('es'),
      Locale('es', 'ES'),
      Locale('es', '419'),
      Locale('eo'),
    ]);
  });

  test('system Spanish selects the corresponding catalog', () {
    for (final (requested, expected) in const [
      (Locale('es'), Locale('es')),
      (Locale('es', 'ES'), Locale('es', 'ES')),
      (Locale('es', 'MX'), Locale('es', '419')),
      (Locale('es', 'AR'), Locale('es', '419')),
      (Locale('es', '419'), Locale('es', '419')),
      (Locale('eo', '001'), Locale('eo')),
    ]) {
      expect(
        NautermLocalizations.resolveLocales([
          requested,
        ], NautermLocalizations.supportedLocales),
        expected,
      );
    }
  });

  test('Spanish and Esperanto catalogs cover the shared message keys', () async {
    Future<Map<String, dynamic>> catalog(String name) async =>
        jsonDecode(await rootBundle.loadString('assets/i18n/$name.json'))
            as Map<String, dynamic>;

    final english = await catalog('en');
    final spanish = await catalog('es');
    final esperanto = await catalog('eo');
    for (final language in [spanish, esperanto]) {
      expect(language.keys.where((key) => key != '_patterns'), english.keys);
    }
    for (final name in ['es_ES', 'es_419']) {
      final overrides = await catalog(name);
      expect(overrides, isNotEmpty);
      for (final key in overrides.keys.where((key) => key != '_patterns')) {
        expect(spanish, contains(key));
        expect(overrides[key], isNot(spanish[key]));
      }
    }

    final base = await NautermLocalizations.load(const Locale('es'));
    final spain = await NautermLocalizations.load(const Locale('es', 'ES'));
    final latinAmerica = await NautermLocalizations.load(
      const Locale('es', '419'),
    );
    expect(base.tr('common.label.settings'), 'Configuración');
    expect(spain.tr('common.label.settings'), 'Ajustes');
    expect(spain.tr('common.label.addAndContinue'), 'Añadir y continuar');
    expect(
      latinAmerica.tr('common.label.addAndContinue'),
      'Agregar y continuar',
    );
    expect(
      latinAmerica.tr('common.label.verificationCode'),
      'Código de verificación',
    );
    expect(AppLanguage.spanish.displayName(latinAmerica), 'Español');
    expect(AppLanguage.spanishSpain.displayName(base), 'Español (España)');
    expect(
      AppLanguage.latinAmericanSpanish.displayName(spain),
      'Español (Latinoamérica)',
    );
    expect(AppLanguage.esperanto.displayName(spain), 'Esperanto');

    const original =
        'Settings were saved, but a running terminal could not apply them: error';
    expect(
      base.tr(original),
      'Se guardó la configuración, pero un terminal en ejecución no pudo aplicarla: error',
    );
    expect(
      spain.tr(original),
      'Los ajustes se guardaron, pero un terminal en ejecución no pudo aplicarlos: error',
    );
    expect(
      latinAmerica.tr(original),
      'Se guardó la configuración, pero una terminal en ejecución no pudo aplicarla: error',
    );
    expect(spain.tr('Terminal theme: Nysa'), 'Tema del terminal: Nysa');
    expect(
      latinAmerica.tr('Terminal theme: Nysa'),
      'Tema de la terminal: Nysa',
    );
  });

  test('Spanish and Esperanto preserve message arguments and import counts', () async {
    final argument = RegExp(r'\{\w+\}|\$\d+');
    Iterable<String> arguments(String message) =>
        argument.allMatches(message).map((match) => match[0]!);

    final english = await NautermLocalizations.load(const Locale('en'));
    for (final locale in const [
      Locale('es'),
      Locale('es', 'ES'),
      Locale('es', '419'),
      Locale('eo'),
    ]) {
      final translations = await NautermLocalizations.load(locale);
      for (final entry in english.messages.entries) {
        // Date formats may use numeric months and 24-hour time.
        if (entry.key == 'sftp.format.modifiedDateTime' ||
            entry.key == 'workspace.logs.date.label') {
          continue;
        }
        expect(
          arguments(translations.messages[entry.key]!),
          unorderedEquals(arguments(entry.value)),
          reason: '${locale.toLanguageTag()} ${entry.key}',
        );
      }
      const imports =
          'Imported 12 Hosts and 34 keys. 56 duplicate Hosts skipped; 78 keys reused. /tmp/import.csv';
      const sync = 'Gist · revision 12 · imported 34 · 56 records.';
      for (final source in [imports, sync]) {
        final translated = translations.tr(source);
        expect(translated, isNot(source));
        final numbers = RegExp(r'\d+');
        expect(
          numbers.allMatches(translated).map((match) => match[0]),
          numbers.allMatches(source).map((match) => match[0]),
          reason: '${locale.toLanguageTag()} $translated',
        );
      }
      expect(translations.tr(imports), contains('/tmp/import.csv'));
    }
  });

  testWidgets('Esperanto loads app messages and Material editing labels', (
    tester,
  ) async {
    await tester.runAsync(() => NautermLocalizations.load(const Locale('eo')));
    String? connect;
    String? copy;
    String? cupertinoCopy;
    await tester.pumpWidget(
      MaterialApp(
        locale: AppLanguage.esperanto.locale,
        supportedLocales: NautermLocalizations.supportedLocales,
        localizationsDelegates: NautermLocalizations.delegates,
        home: Builder(
          builder: (context) {
            connect = context.tr('common.action.connect');
            copy = MaterialLocalizations.of(context).copyButtonLabel;
            cupertinoCopy = CupertinoLocalizations.of(context).copyButtonLabel;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(connect, 'Konekti');
    expect(copy, 'Kopii');
    expect(cupertinoCopy, 'Kopii');
  });

  test('translated instructions preserve technical syntax', () async {
    const instructions = {
      'settings.terminal.wordBoundaries.description': [r'\t', r'\\'],
      'settings.terminal.ligatures.description': ['->', '=>', '!='],
      'settings.sync.s3.customEndpoint.description': ['HTTP', 'HTTPS'],
      'workspace.import.source.putty.description': ['.reg'],
      'workspace.keys.import.certificateFilenameRequired': ['-cert.pub'],
      'terminal.composer.send.hint': ['Shift+Enter'],
    };
    for (final locale in [
      const Locale('es'),
      const Locale('es', 'ES'),
      const Locale('es', '419'),
      const Locale('eo'),
    ]) {
      final localizations = await NautermLocalizations.load(locale);
      for (final entry in instructions.entries) {
        for (final syntax in entry.value) {
          expect(
            localizations.tr(entry.key),
            contains(syntax),
            reason: '${locale.toLanguageTag()} ${entry.key}',
          );
        }
      }
    }
  });

  test('English delegate loads namespaced messages used by the UI', () async {
    final previousLanguage = appLanguage;
    addTearDown(() => setAppLanguage(previousLanguage));

    setAppLanguage(AppLanguage.english);
    final english = await NautermLocalizations.delegate.load(
      const Locale('en'),
    );

    expect(english.tr('settings.label.syncKey'), 'Sync Key');
    expect(
      english.tr('workspace.label.newHost', fallback: 'New Host'),
      'New Host',
    );
    expect(
      english.tr('settings.sync.key.localAvailable.label'),
      'Sync DEK available locally',
    );
    expect(
      tr('settings.label.masterKeyIsNotStored'),
      'Master Key is not stored',
    );
  });

  test(
    'translates known strings and falls back to English source text',
    () async {
      final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
      final english = await NautermLocalizations.load(const Locale('en'));

      expect(chinese.tr('General Settings'), '常规设置');
      expect(
        chinese.tr(
          'settings.pages.general.title',
          fallback: 'General Settings',
        ),
        '常规设置',
      );
      expect(
        chinese.tr(
          'settings.general.applicationTheme.light',
          fallback: 'Light',
        ),
        '浅色',
      );
      expect(
        chinese.tr(
          'workspace.host.protocol.portLabel',
          args: const {'protocol': 'SSH', 'port': 22},
        ),
        'SSH 使用 22 端口',
      );
      expect(
        chinese.tr(
          'settings.terminal.padding.description',
          fallback: 'Inner spacing around terminal content. Enter 1 to 4 comma-separated values.',
        ),
        '终端内容四周的内边距。可输入 1 至 4 个以逗号分隔的值。',
      );
      expect(
        chinese.tr('missing.namespaced.key', fallback: 'Readable fallback'),
        'Readable fallback',
      );
      expect(
        chinese.tr('Connecting to user@example.com...'),
        '正在连接到 user@example.com…',
      );
      expect(
        chinese.tr('Delete "server" from known hosts?'),
        '从已知主机中删除“server”？',
      );
      expect(
        chinese.tr('Save connection history on this device.'),
        '在本机保存连接历史。',
      );
      expect(
        chinese.tr('Encrypt and save terminal output for later replay.'),
        '加密保存终端输出，以便稍后回放。',
      );
      expect(
        chinese.tr(
          'workspace.contextMenu.host.openInWorkspace',
          args: const {'workspace': 'Production'},
        ),
        '在 Production 工作区中打开',
      );
      expect(
        chinese.tr('workspace.contextMenu.host.connectionMethods'),
        '连接方式',
      );
      expect(chinese.tr('common.action.run'), '运行');
      expect(chinese.tr('workspace.action.duplicate'), '创建副本');
      expect(chinese.tr('workspace.label.duplicateGroup'), '创建分组副本');
      expect(chinese.tr('workspace.host.protocol.remove'), '移除协议');
      expect(chinese.tr('workspace.host.protocol.showMore'), '显示更多');
      expect(chinese.tr('workspace.label.clearSelection'), '清除选择');
      expect(chinese.tr('workspace.label.generateKey'), '生成密钥');
      expect(chinese.tr('workspace.label.newHost'), '新建主机');
      expect(chinese.tr('workspace.label.newKey'), '新建密钥');
      expect(chinese.tr('common.label.privateKey'), '私钥');
      expect(chinese.tr('common.label.remote'), '远程');
      expect(chinese.tr('workspace.import.title'), '导入到 Vaults');
      expect(chinese.tr('workspace.keys.import.fromFile'), '从密钥文件导入');
      expect(chinese.tr('workspace.keys.field.type'), '密钥类型');
      expect(
        chinese.tr('workspace.keys.validation.privateKeyRequired'),
        '请输入私钥。',
      );
      expect(chinese.tr('workspace.portForward.field.localPort'), '本地端口号');
      expect(chinese.tr('workspace.proxy.validation.hostRequired'), '请输入代理主机。');
      expect(chinese.tr('terminal.action.showComposer'), '显示命令编辑器');
      expect(chinese.tr('terminal.action.hideComposer'), '隐藏命令编辑器');
      expect(chinese.tr('settings.update.action.check'), '检查更新');
      expect(chinese.tr('settings.ai.provider.maxTokens.label'), '最大 Token 数');
      expect(chinese.tr('settings.sync.status.upToDate'), '已是最新');
      expect(chinese.tr('settings.sync.provider.status.connected'), '已连接');
      expect(chinese.tr('settings.sync.provider.status.ready'), '就绪');
      expect(chinese.tr('common.label.showAll'), '显示全部');
      expect(chinese.tr('common.label.showLess'), '收起');
      expect(chinese.tr('common.label.home'), '主目录');
      expect(chinese.tr('workspace.credentials.keyOrCertificate'), '密钥或证书');
      expect(chinese.tr('sftp.action.newFolder'), '新建文件夹');
      expect(chinese.tr('sftp.action.download'), '下载');
      expect(chinese.tr('sftp.action.upload'), '上传…');
      expect(chinese.tr('sftp.action.moveTo'), '移动到…');
      expect(chinese.tr('sftp.action.copyTo'), '复制到…');
      expect(chinese.tr('sftp.action.withSudo'), '使用 sudo…');
      expect(chinese.tr('sftp.tooltip.favoriteCurrentPath'), '收藏当前路径');
      expect(chinese.tr('sftp.label.clearTasks'), '清除任务');
      expect(chinese.tr('sftp.sudo.explicit.dialog.title'), '使用 sudo 认证');
      expect(chinese.tr('sftp.sudo.permissionDenied.dialog.title'), '权限不足');
      expect(
        chinese.tr('sftp.sudo.permissionDenied.action.retry'),
        '使用 sudo 重试',
      );
      expect(
        chinese.tr(
          'settings.sync.status.viaProvider',
          args: const {'provider': 'S3'},
        ),
        '通过服务商 S3',
      );
      expect(chinese.tr('settings.sync.mergeStrategy.smartMerge'), '智能合并');
      expect(chinese.tr('settings.sync.mergeStrategy.label'), '合并策略');
      expect(chinese.tr('settings.sync.automatic.unit'), '分钟');
      expect(
        chinese.tr('settings.search.noMatches', args: const {'query': 'SSH'}),
        '没有与“SSH”匹配的设置。',
      );
      expect(chinese.tr('settings.search.singleResult'), '1 个结果');
      expect(
        chinese.tr('settings.search.resultCount', args: const {'count': 3}),
        '3 个结果',
      );
      expect(
        chinese.tr('settings.sync.key.localAvailable.label'),
        '同步数据密钥（DEK）已在本机保存',
      );
      expect(
        chinese.tr('settings.sync.key.localAvailable.description'),
        '此设备无需再次询问主密钥即可同步。',
      );
      expect(
        chinese.tr('settings.sync.key.masterKeyNotStored.description'),
        '主密钥仅用于保护随机生成的同步数据密钥（DEK），不会保存在设备上。',
      );
      expect(
        chinese.tr('settings.shortcuts.action.newLocalTerminal'),
        '新建本地终端',
      );
      expect(chinese.tr('workspace.terminalTools.mode.systemInfo'), '系统信息');
      expect(chinese.tr('workspace.sort.newestFirst'), '从新到旧');
      expect(
        chinese.tr('workspace.tooltip.sort', args: const {'order': '从新到旧'}),
        '排序：从新到旧',
      );
      expect(chinese.tr('No hosts yet'), '暂无主机');
      expect(chinese.tr('Saving…'), '正在保存…');
      expect(
        chinese.tr('Untranslated future text'),
        'Untranslated future text',
      );
      expect(english.tr('General Settings'), 'General Settings');
    },
  );

  test('language config values round trip', () {
    for (final language in AppLanguage.values) {
      expect(AppLanguage.fromString(language.configValue), language);
    }
  });

  test(
    'application messages use the default name without changing values',
    () async {
      final english = await NautermLocalizations.load(const Locale('en'));
      final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
      expect(
        english.tr(
          'settings.general.defaultUrlHandler.isDefault',
          args: {'scheme': 'SSH'},
        ),
        'Nauterm is the default application for SSH.',
      );
      expect(
        chinese.tr('workspace.restore.unexpectedExit.title'),
        'Nauterm 意外关闭',
      );
      expect(
        english.tr(
          'update.startup.downloading',
          fallback: 'Downloading {appName} {version}...',
          args: {'version': '0.3.13'},
        ),
        'Downloading Nauterm 0.3.13...',
      );
      expect(
        english.tr(
          'settings.sync.error.oauthClientRequired',
          args: {'provider': 'Local {appName}'},
        ),
        'Local {appName} authorization requires a Nauterm OAuth client ID before sign-in can be enabled.',
      );
      expect(chinese.tr('Diagnostic {appName}'), 'Diagnostic {appName}');
    },
  );

  test(
    'About and Sparkle use the same keys for both application names',
    () async {
      final english = await NautermLocalizations.load(const Locale('en'));
      final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
      for (final appName in ['Nauterm', 'Nauterm RS']) {
        expect(
          english.tr('settings.pages.about.title', args: {'appName': appName}),
          'About $appName',
        );
        expect(
          chinese.tr('settings.pages.about.title', args: {'appName': appName}),
          '关于 $appName',
        );
      }
      expect(
        english.tr('settings.update.sparkle.managed'),
        'Sparkle handles manual update checks.',
      );
      expect(
        chinese.tr('settings.update.sparkle.notConfigured'),
        isNot('settings.update.sparkle.notConfigured'),
      );
    },
  );

  test(
    'English and Chinese resource files contain the same message keys',
    () async {
      final english = jsonDecode(
        await rootBundle.loadString('assets/i18n/en.json'),
      ) as Map<String, dynamic>;
      final chinese = jsonDecode(
        await rootBundle.loadString('assets/i18n/zh_CN.json'),
      ) as Map<String, dynamic>;
      final englishKeys = english.keys
          .where((key) => key != '_patterns')
          .toList(growable: false);
      final chineseKeys = chinese.keys
          .where((key) => key != '_patterns')
          .toList(growable: false);

      expect(chineseKeys, englishKeys);
      expect(english.length, greaterThan(650));
      final namespacedKey = RegExp(r'^[a-z][A-Za-z0-9]*(\.[A-Za-z0-9]+)+$');
      expect(
        english.keys.where((key) => !namespacedKey.hasMatch(key)),
        isEmpty,
      );
      expect(
        english.keys
            .expand((key) => key.split('.'))
            .where((segment) => segment.length > 36),
        isEmpty,
      );
      expect(
        english.keys.where((key) => key.startsWith('settings.description.')),
        isEmpty,
      );
      expect(
        english.keys.where((key) => RegExp(r'[a-f0-9]{8}$').hasMatch(key)),
        isEmpty,
      );
      final settingLabelsByValue = <Object?, List<String>>{};
      for (final entry in english.entries) {
        if (entry.key.startsWith('settings.') &&
            !entry.key.startsWith('settings.label.')) {
          settingLabelsByValue
              .putIfAbsent(entry.value, () => <String>[])
              .add(entry.key);
        }
      }
      expect(
        english.entries.where(
          (entry) =>
              entry.key.startsWith('settings.label.') &&
              settingLabelsByValue.containsKey(entry.value),
        ),
        isEmpty,
      );
      expect(
        english.entries.where(
          (entry) => const {
            'VS Code',
            'https://s3.example.com',
            'github_pat_...',
            'sel',
          }.contains(entry.value),
        ),
        isEmpty,
      );
      final sortedKeys = [...englishKeys]..sort(_compareLocalizationKeys);
      expect(englishKeys, sortedKeys);
      if (chinese.containsKey('_patterns')) {
        expect(chinese.keys.last, '_patterns');
      }
    },
  );

  test(
    'Traditional Chinese catalogs override the shared base catalog',
    () async {
      final english = jsonDecode(
        await rootBundle.loadString('assets/i18n/en.json'),
      ) as Map<String, dynamic>;
      final base = jsonDecode(
        await rootBundle.loadString('assets/i18n/zh_Hant.json'),
      ) as Map<String, dynamic>;

      expect(
        base.keys.where((key) => key != '_patterns').toList(growable: false),
        english.keys.where((key) => key != '_patterns').toList(growable: false),
      );
      expect(base.keys.last, '_patterns');
      final basePatterns = {
        for (final pattern in base['_patterns'] as List<dynamic>)
          (pattern as Map<String, dynamic>)['pattern'] as String,
      };

      for (final region in ['TW', 'HK_MO']) {
        final overrides = jsonDecode(
          await rootBundle.loadString('assets/i18n/zh_Hant_$region.json'),
        ) as Map<String, dynamic>;
        final overrideKeys = overrides.keys
            .where((key) => key != '_patterns')
            .toList(growable: false);

        expect(overrides.keys.last, '_patterns');
        expect(overrideKeys, isNotEmpty);
        expect(overrideKeys.where((key) => !base.containsKey(key)), isEmpty);
        expect(
          overrideKeys.where((key) => base[key] == overrides[key]),
          isEmpty,
        );
        expect(
          (overrides['_patterns'] as List<dynamic>)
              .map((pattern) => (pattern as Map<String, dynamic>)['pattern'])
              .where((pattern) => !basePatterns.contains(pattern)),
          isEmpty,
        );
      }
    },
  );

  test('Traditional Chinese regions fall back to the shared base', () async {
    final base = await NautermLocalizations.load(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    final taiwan = await NautermLocalizations.load(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
    );
    final hongKong = await NautermLocalizations.load(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'HK',
      ),
    );
    final macau = await NautermLocalizations.load(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'MO',
      ),
    );

    expect(hongKong.locale.countryCode, 'HK');
    expect(macau.locale.countryCode, 'MO');
    expect(NautermLocalizations.cached(hongKong.locale), same(hongKong));
    expect(NautermLocalizations.cached(macau.locale), same(macau));

    expect(base.tr('common.label.privateKey'), '私鑰');
    expect(taiwan.tr('common.label.privateKey'), '私鑰');
    expect(hongKong.tr('common.label.privateKey'), '私鑰');
    expect(macau.tr('common.label.privateKey'), '私鑰');

    expect(base.tr('settings.label.forgetMasterKey'), '忘記主密鑰');
    expect(taiwan.tr('settings.label.forgetMasterKey'), '忘記主金鑰');
    expect(hongKong.tr('settings.label.forgetMasterKey'), '忘記主密鑰');

    expect(base.tr('workspace.label.connectWithSftp'), '使用 SFTP 連線');
    expect(taiwan.tr('workspace.label.connectWithSftp'), '使用 SFTP 連線');
    expect(hongKong.tr('workspace.label.connectWithSftp'), '使用 SFTP 連綫');
    expect(macau.tr('workspace.label.connectWithSftp'), '使用 SFTP 連綫');

    const cleanupFailure =
        'Proxy reference cleanup failed: boom. Open Proxies and retry.';
    expect(base.tr(cleanupFailure), '代理引用清理失敗：boom。請開啟代理頁面後重試。');
    expect(hongKong.tr(cleanupFailure), '代理引用清理失敗：boom。請開啓代理頁面後重試。');
    expect(macau.tr(cleanupFailure), hongKong.tr(cleanupFailure));
  });

  test('missing Traditional Chinese messages use the English catalog', () {
    final localizations = NautermLocalizations.parse(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      '{"test.localized": "繁體中文"}',
      englishJson: '''
        {"test.localized": "English", "test.missing": "Open {name} in {appName}"}
      ''',
    );

    expect(localizations.tr('test.localized'), '繁體中文');
    expect(
      localizations.tr('test.missing', args: const {'name': 'settings'}),
      'Open settings in Nauterm',
    );
  });

  test('regional pattern translations keep the base rule order', () {
    final localizations = NautermLocalizations.parse(
      const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
        countryCode: 'TW',
      ),
      r'''
        {"_patterns": [{"pattern": "^Open (.+)$", "replacement": "地區：{1}"}]}
      ''',
      fallbackJsons: const [
        r'''
          {"_patterns": [
            {"pattern": "^Open Settings$", "replacement": "開啟設定"},
            {"pattern": "^Open (.+)$", "replacement": "基礎：{1}"}
          ]}
        ''',
      ],
    );

    expect(localizations.tr('Open Settings'), '開啟設定');
    expect(localizations.tr('Open Terminal'), '地區：Terminal');
  });

  test('export and bulk deletion use the shared bilingual messages', () async {
    final english = await NautermLocalizations.load(const Locale('en'));
    final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
    expect(english.tr('workspace.action.exportCsv'), 'Export CSV…');
    expect(chinese.tr('workspace.action.exportCsv'), '导出 CSV…');
    expect(chinese.tr('workspace.label.exportToFile'), '导出到文件');
    for (final (kind, label) in [
      ('Hosts', '主机'),
      ('Keys', '密钥'),
      ('Identities', '身份'),
    ]) {
      final key = 'workspace.dialog.delete$kind';
      expect(english.tr(key), 'Delete $kind?');
      expect(chinese.tr(key), '删除$label？');
      expect(
        chinese.tr('$key.description', args: {'count': 3}),
        '删除 3 个$label？此操作无法撤销。',
      );
    }
    expect(
      chinese.tr(
        'workspace.keys.export.filesSuccess',
        args: {'count': 2, 'path': '/tmp/Key & Cert'},
      ),
      '已将 2 个密钥文件导出到 /tmp/Key & Cert。',
    );
  });

  test('known hosts import uses shared action and result messages', () async {
    final english = await NautermLocalizations.load(const Locale('en'));
    final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
    expect(english.tr('common.action.import'), 'Import');
    expect(chinese.tr('common.action.import'), '导入');
    expect(
      english.tr('workspace.knownHosts.import.successOne'),
      'Imported 1 known host.',
    );
    expect(
      english.tr('workspace.knownHosts.import.success', args: {'count': 2}),
      'Imported 2 known hosts.',
    );
    expect(
      chinese.tr('workspace.knownHosts.import.success', args: {'count': 2}),
      '已导入 2 个已知主机。',
    );
    expect(
      chinese.tr(
        'workspace.knownHosts.import.failure',
        args: {'error': chinese.tr('workspace.knownHosts.import.fileRequired')},
      ),
      '导入已知主机失败：请选择普通 known_hosts 文件。',
    );
  });

  test('language names use autonyms in every interface language', () async {
    final english = await NautermLocalizations.load(const Locale('en'));
    final chinese = await NautermLocalizations.load(const Locale('zh', 'CN'));
    final traditional = await NautermLocalizations.load(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );

    expect(AppLanguage.english.displayName(english), 'English');
    expect(AppLanguage.english.displayName(chinese), 'English');
    expect(AppLanguage.simplifiedChinese.displayName(english), '简体中文');
    expect(AppLanguage.simplifiedChinese.displayName(chinese), '简体中文');
    expect(AppLanguage.traditionalChinese.displayName(english), '繁體中文');
    expect(AppLanguage.traditionalChinese.displayName(traditional), '繁體中文');
    expect(AppLanguage.traditionalChineseTW.displayName(english), '繁體中文（台灣）');
    expect(AppLanguage.traditionalChineseHK.displayName(english), '繁體中文（香港）');
    expect(AppLanguage.traditionalChineseMO.displayName(english), '繁體中文（澳門）');
    expect(AppLanguage.system.displayName(english), 'System Default');
    expect(AppLanguage.system.displayName(chinese), '跟随系统');
    expect(AppLanguage.system.displayName(traditional), '跟隨系統');
  });
}

const _localizationRoleOrder = <String>[
  'label',
  'title',
  'description',
  'help',
  'summary',
  'hint',
  'prompt',
  'empty',
  'success',
  'warning',
];

const _localizationCategorySegments = <String>{
  'action',
  'description',
  'dialog',
  'example',
  'label',
};

int _compareLocalizationKeys(String left, String right) {
  final leftSegments = left.split('.');
  final rightSegments = right.split('.');
  final leftLeaf = leftSegments.removeLast();
  final rightLeaf = rightSegments.removeLast();
  final parentComparison = leftSegments
      .join('.')
      .compareTo(rightSegments.join('.'));
  if (parentComparison != 0) return parentComparison;
  if (leftSegments.isNotEmpty &&
      _localizationCategorySegments.contains(leftSegments.last)) {
    return leftLeaf.compareTo(rightLeaf);
  }
  final leftRole = _localizationRoleOrder.indexOf(leftLeaf);
  final rightRole = _localizationRoleOrder.indexOf(rightLeaf);
  final leftRank = leftRole < 0 ? _localizationRoleOrder.length : leftRole;
  final rightRank = rightRole < 0 ? _localizationRoleOrder.length : rightRole;
  final rankComparison = leftRank.compareTo(rightRank);
  return rankComparison != 0 ? rankComparison : leftLeaf.compareTo(rightLeaf);
}
