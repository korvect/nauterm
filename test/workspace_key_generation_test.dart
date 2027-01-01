import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/data/nauterm_data_store.dart';
import 'package:nauterm/workspace/nauterm_workspace.dart';

import 'support/ssh_key_metadata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.korvect.nauterm/file_drop'),
          (_) async => null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.korvect.nauterm/file_drop'),
          null,
        );
  });

  for (final relatedCredential in [false, true]) {
    for (final importFile in [false, true]) {
      testWidgets(
        'encrypted key creation saves passphrase, related=$relatedCredential, import=$importFile',
        (tester) async {
          final saved = Completer<KeyEntry>();
          await _pumpNewKeyEditor(tester, relatedCredential, saved);
          expect(find.text('Passphrase'), findsNothing);
          final privateKey = openSshHeader('aes256-ctr');
          if (importFile) {
            if (relatedCredential) {
              await tester.tap(find.text('Import'));
              await tester.pump();
            }
            await _importKeyFile(tester, privateKey);
          } else {
            await tester.enterText(_privateKeyField(), privateKey);
            await tester.pump();
            await tester.pumpAndSettle();
            expect(
              tester.widget<TextField>(_privateKeyField()).focusNode!.hasFocus,
              isTrue,
            );
          }
          final passphrase = _passphraseField();
          expect(passphrase, findsOneWidget);
          expect(tester.widget<TextField>(passphrase).obscureText, isTrue);
          expect(find.text('Security'), findsNothing);
          expect(
            tester.getTopLeft(find.text('Name')).dy,
            lessThan(tester.getTopLeft(find.text('Passphrase')).dy),
          );
          expect(
            tester.getTopLeft(find.text('Passphrase')).dy,
            lessThan(tester.getTopLeft(find.text('Private key *')).dy),
          );
          await tester.enterText(passphrase, '  imported passphrase  ');
          await tester.tap(find.text('Save'));
          await tester.pump();
          expect(saved.isCompleted, isTrue);
          final key = await saved.future;
          expect(key.privateKey, privateKey);
          expect(key.passphrase, '  imported passphrase  ');
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
    for (final savePassphrase in [false, true]) {
      testWidgets(
        'generated key respects Save passphrase, related=$relatedCredential, save=$savePassphrase',
        (tester) async {
          final saved = Completer<KeyEntry>();
          await _pumpGenerator(tester, relatedCredential, saved);
          await tester.enterText(_passphraseField(), '  key passphrase  ');
          await tester.pump();
          if (!savePassphrase) {
            await tester.tap(find.text('Save passphrase'));
            await tester.pump();
          }
          final key = await _generateAndSave(tester, saved);
          await tester.pump();
          expect(key.privateKey, contains('BEGIN OPENSSH PRIVATE KEY'));
          expect(key.publicKey, startsWith('ssh-ed25519 '));
          expect(
            key.passphrase,
            savePassphrase ? '  key passphrase  ' : isNull,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
    testWidgets(
      'generated key name follows type until manually changed, related=$relatedCredential',
      (tester) async {
        await _pumpGenerator(tester, relatedCredential, Completer<KeyEntry>());
        final name = _nameField();

        expect(tester.widget<TextField>(name).controller!.text, 'ED25519 key');
        await tester.tap(name);
        await tester.pump();
        await tester.tap(find.text('RSA'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(name).controller!.text, 'RSA key');
        await tester.tap(find.text('ECDSA'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(name).controller!.text, 'ECDSA key');
        await tester.tap(find.text('MLDSA44-ED25519'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(name).controller!.text,
          'MLDSA44-ED25519 key',
        );
        await tester.tap(find.text('MLDSA87-P384'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(name).controller!.text,
          'MLDSA87-P384 key',
        );

        await tester.enterText(name, 'Personal key');
        await tester.tap(find.text('RSA'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(name).controller!.text, 'Personal key');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      'hybrid key type has an animated second row, related=$relatedCredential',
      (tester) async {
        await _pumpGenerator(tester, relatedCredential, Completer<KeyEntry>());
        await tester.tap(find.text('ECDSA'));
        await tester.pumpAndSettle();

        final hybrid = find.text('MLDSA44-ED25519');
        final hybridP384 = find.text('MLDSA87-P384');
        final indicator = find.descendant(
          of: find.byKey(const ValueKey('generate-key-type-segments')),
          matching: find.byKey(
            const ValueKey('generate-key-segment-indicator'),
          ),
        );
        final firstRow = tester.getCenter(find.text('ECDSA')).dy;
        expect(tester.getCenter(find.text('ED25519')).dy, firstRow);
        expect(tester.getCenter(find.text('RSA')).dy, firstRow);
        expect(tester.getCenter(hybrid).dy, greaterThan(firstRow));
        expect(hybridP384, findsOneWidget);
        expect(tester.getCenter(hybridP384).dy, tester.getCenter(hybrid).dy);

        final start = tester.getRect(indicator);
        await tester.tap(hybrid);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 75));
        final moving = tester.getRect(indicator);
        await tester.pumpAndSettle();
        final end = tester.getRect(indicator);

        expect(moving.top, greaterThan(start.top));
        expect(moving.top, lessThan(end.top));
        expect(moving.width, greaterThan(start.width));
        expect(moving.width, lessThan(end.width));
        expect(end.center.dy, closeTo(tester.getCenter(hybrid).dy, 1));
        expect(find.text('Elliptic curve size (bits)'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
    testWidgets(
      'private key controls follow passphrase presence, related=$relatedCredential',
      (tester) async {
        final saved = Completer<KeyEntry>();
        await _pumpGenerator(tester, relatedCredential, saved);
        final savePassphrase = find.text('Save passphrase');
        final toggleOn = find.byKey(
          const ValueKey('workspace-toggle-thumb:Save passphrase:on'),
        );
        expect(find.text('Cipher'), findsNothing);
        expect(find.text('Rounds'), findsNothing);
        await tester.tap(savePassphrase);
        await tester.pump();
        expect(toggleOn, findsNothing);

        await tester.enterText(_passphraseField(), '  key passphrase  ');
        await tester.pump();
        expect(toggleOn, findsOneWidget);
        for (final cipher in ['AES-256', 'AES-128', '3DES', 'DES']) {
          expect(find.text(cipher), findsOneWidget);
        }
        expect(find.text('100'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Rounds')).dy,
          lessThan(tester.getTopLeft(savePassphrase).dy),
        );

        await tester.enterText(_passphraseField(), '');
        await tester.pump();
        expect(find.text('Cipher'), findsNothing);
        expect(find.text('Rounds'), findsNothing);
        expect(toggleOn, findsNothing);
        await tester.tap(find.text('Save passphrase'));
        await tester.pump();
        expect(toggleOn, findsNothing);
        final key = await _generateAndSave(tester, saved);
        await tester.pump();
        expect(key.passphrase, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('segment hover leaves both divider directions visible', (
    tester,
  ) async {
    await _pumpGenerator(tester, false, Completer<KeyEntry>());
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    final control = find.byKey(const ValueKey('generate-key-type-segments'));
    final bounds = tester.getRect(control);
    final cellBoundary = bounds.left + 1 + (bounds.width - 2) / 3;
    for (final (label, divider, vertical) in [
      ('ED25519', cellBoundary, true),
      ('MLDSA44-ED25519', bounds.center.dy, false),
      ('MLDSA87-P384', bounds.center.dy, false),
    ]) {
      final option = find.descendant(of: control, matching: find.text(label));
      await mouse.moveTo(tester.getCenter(option));
      await tester.pumpAndSettle();
      final material = find
          .ancestor(of: option, matching: find.byType(Material))
          .first;
      expect(
        tester.widget<Material>(material).color,
        isNot(Colors.transparent),
      );
      final paintBounds = tester.getRect(material);
      if (vertical) {
        expect(paintBounds.right, closeTo(divider - 1, 0.1));
      } else {
        expect(paintBounds.top, closeTo(divider + 1, 0.1));
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rounds supports presets and validates custom values', (
    tester,
  ) async {
    final saved = Completer<KeyEntry>();
    await _pumpGenerator(tester, false, saved);
    await tester.enterText(_passphraseField(), '  key passphrase  ');
    await tester.pumpAndSettle();

    final rounds = find.descendant(
      of: find.ancestor(
        of: find.text('Rounds'),
        matching: find.byType(InputDecorator),
      ),
      matching: find.byType(TextField),
    );
    final options = find.byKey(
      const ValueKey('workspace-select-suffix:Rounds'),
    );
    await tester.tap(options);
    await tester.pumpAndSettle();
    for (final preset in ['16', '64', '100', '1000']) {
      expect(find.text(preset), findsWidgets);
    }
    await tester.tap(find.text('64'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(rounds).controller!.text, '64');

    for (final invalid in ['15', '2001']) {
      await tester.enterText(rounds, invalid);
      await tester.tap(find.text('Generate & save'));
      await tester.pumpAndSettle();
      expect(find.text('Rounds must be between 16 and 2000.'), findsOneWidget);
      expect(saved.isCompleted, isFalse);
    }
    await tester.enterText(rounds, '2000');
    await _generateAndSave(tester, saved);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new encrypted key can be saved without a passphrase', (
    tester,
  ) async {
    final saved = Completer<KeyEntry>();
    await _pumpNewKeyEditor(tester, false, saved);
    await tester.enterText(_privateKeyField(), openSshHeader('aes256-ctr'));
    await tester.pump();
    expect(_passphraseField(), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect((await saved.future).passphrase, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('detected passphrase field animates its layout in and out', (
    tester,
  ) async {
    final saved = Completer<KeyEntry>();
    await _pumpNewKeyEditor(tester, false, saved);
    await tester.enterText(_privateKeyField(), openSshHeader('none'));
    await tester.pumpAndSettle();

    final animation = find.byKey(const ValueKey('key-passphrase-animation'));
    final privateKeyLabel = find.text('Private key *');
    final initialHeight = tester.getSize(animation).height;
    final initialPrivateKeyTop = tester.getTopLeft(privateKeyLabel).dy;
    expect(initialHeight, 0);

    await tester.enterText(_privateKeyField(), openSshHeader('aes256-ctr'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final expandingHeight = tester.getSize(animation).height;
    final expandingPrivateKeyTop = tester.getTopLeft(privateKeyLabel).dy;
    expect(expandingHeight, greaterThan(0));
    expect(expandingPrivateKeyTop, greaterThan(initialPrivateKeyTop));
    expect(find.text('Passphrase'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 120));
    final expandedHeight = tester.getSize(animation).height;
    expect(expandedHeight, greaterThan(expandingHeight));

    await tester.enterText(_privateKeyField(), openSshHeader('none'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final collapsingHeight = tester.getSize(animation).height;
    expect(find.text('Passphrase'), findsNothing);
    expect(collapsingHeight, greaterThan(0));
    expect(collapsingHeight, lessThan(expandedHeight));

    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getSize(animation).height, 0);
    expect(tester.getTopLeft(privateKeyLabel).dy, initialPrivateKeyTop);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'replacing a new encrypted key with an unencrypted key hides its passphrase',
    (tester) async {
      final saved = Completer<KeyEntry>();
      await _pumpNewKeyEditor(tester, false, saved);
      await tester.enterText(_privateKeyField(), openSshHeader('aes256-ctr'));
      await tester.pump();
      await tester.enterText(_passphraseField(), 'stale passphrase');
      final privateKey = openSshHeader('none');
      await tester.enterText(_privateKeyField(), privateKey);
      await tester.pump();
      expect(find.text('Passphrase'), findsNothing);
      expect(
        tester.widget<TextField>(_privateKeyField()).focusNode!.hasFocus,
        isTrue,
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      final key = await saved.future;
      expect(key.privateKey, privateKey);
      expect(key.passphrase, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final passphrase in ['updated passphrase', '', '  exact spaces  ']) {
    testWidgets(
      'encrypted key passphrase can be edited or cleared: "$passphrase"',
      (tester) async {
        final saved = Completer<KeyEntry>();
        await _pumpKeyEditor(
          tester,
          saved,
          openSshHeader('aes256-ctr'),
          'old saved passphrase',
        );
        final field = _passphraseField();
        expect(
          tester.widget<TextField>(field).controller!.text,
          'old saved passphrase',
        );
        expect(tester.widget<TextField>(field).obscureText, isTrue);
        expect(find.text('Save passphrase'), findsNothing);
        expect(find.text('Security'), findsNothing);
        expect(
          tester.getTopLeft(find.text('Name')).dy,
          lessThan(tester.getTopLeft(find.text('Passphrase')).dy),
        );
        expect(
          tester.getTopLeft(find.text('Passphrase')).dy,
          lessThan(tester.getTopLeft(find.text('Private key *')).dy),
        );
        await tester.ensureVisible(field);
        await tester.enterText(field, passphrase);
        await tester.tap(find.text('Save'));
        await tester.pump();
        expect(saved.isCompleted, isTrue);
        expect(
          (await saved.future).passphrase,
          passphrase.isEmpty ? isNull : passphrase,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('encrypted key without a saved passphrase still offers editing', (
    tester,
  ) async {
    final saved = Completer<KeyEntry>();
    await _pumpKeyEditor(tester, saved, openSshHeader('aes256-ctr'), null);
    final field = _passphraseField();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.ensureVisible(field);
    await tester.enterText(field, 'new saved passphrase');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect((await saved.future).passphrase, 'new saved passphrase');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'unencrypted key hides the passphrase field and clears stale saved values',
    (tester) async {
      final saved = Completer<KeyEntry>();
      await _pumpKeyEditor(tester, saved, openSshHeader('none'), 'stale value');
      expect(find.text('Passphrase'), findsNothing);
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect((await saved.future).passphrase, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _pumpNewKeyEditor(
  WidgetTester tester,
  bool relatedCredential,
  Completer<KeyEntry> saved,
) async {
  await tester.binding.setSurfaceSize(const Size(500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: buildKeyEditorForTesting(
          relatedCredential: relatedCredential,
          onSave: (key) async => saved.complete(key),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _importKeyFile(WidgetTester tester, String privateKey) async {
  final directory = Directory.systemTemp.createTempSync('nauterm-key-import-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final file = File('${directory.path}/test-key')
    ..writeAsStringSync(privateKey);
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'com.korvect.nauterm/file_drop',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('filesDropped', {
        'paths': [file.path],
      }),
    ),
    null,
  );
  await tester.pump();
  for (
    var attempt = 0;
    _passphraseField().evaluate().isEmpty && attempt < 50;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(_passphraseField(), findsOneWidget);
  await tester.pumpAndSettle();
}

Finder _nameField() => find.descendant(
  of: find.ancestor(
    of: find.text('Name'),
    matching: find.byType(InputDecorator),
  ),
  matching: find.byType(TextField),
);

Finder _privateKeyField() => find.descendant(
  of: find.ancestor(
    of: find.text('Private key *'),
    matching: find.byType(InputDecorator),
  ),
  matching: find.byType(TextField),
);

Future<void> _pumpGenerator(
  WidgetTester tester,
  bool relatedCredential,
  Completer<KeyEntry> saved,
) async {
  await tester.binding.setSurfaceSize(const Size(500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: buildKeyEditorForTesting(
          generate: true,
          relatedCredential: relatedCredential,
          onSave: (key) async => saved.complete(key),
          generateKey: (passphrase) async {
            expect(passphrase, anyOf('', '  key passphrase  '));
            return (
              privateKey: '-----BEGIN OPENSSH PRIVATE KEY-----\ntest-key',
              publicKey: 'ssh-ed25519 test-key',
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  if (relatedCredential) {
    await tester.tap(find.text('Generate'));
    await tester.pump();
  }
  await tester.tap(find.text('ED25519'));
  await tester.pump();
  expect(find.text('Save passphrase'), findsOneWidget);
}

Finder _passphraseField() => find.descendant(
  of: find.ancestor(
    of: find.text('Passphrase'),
    matching: find.byType(InputDecorator),
  ),
  matching: find.byType(TextField),
);

Future<KeyEntry> _generateAndSave(
  WidgetTester tester,
  Completer<KeyEntry> saved,
) async {
  await tester.tap(find.text('Generate & save'));
  await tester.pump();
  expect(saved.isCompleted, isTrue);
  return saved.future;
}

Future<void> _pumpKeyEditor(
  WidgetTester tester,
  Completer<KeyEntry> saved,
  String privateKey,
  String? passphrase,
) async {
  await tester.binding.setSurfaceSize(const Size(500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: buildKeyEditorForTesting(
          initial: KeyEntry(
            id: 1,
            name: 'Existing key',
            privateKey: privateKey,
            passphrase: passphrase,
          ),
          onSave: (key) async => saved.complete(key),
        ),
      ),
    ),
  );
  await tester.pump();
}
