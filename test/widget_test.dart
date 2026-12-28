import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/app/nauterm_localizations.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:nauterm/ai/ai_terminal_strip.dart';
import 'package:nauterm/app/nauterm_app.dart';
import 'package:nauterm/terminal/terminal_driver.dart';
import 'package:nauterm/terminal/terminal_config.dart';
import 'package:nauterm/terminal/terminal_controller.dart';
import 'package:nauterm/terminal/terminal_models.dart';
import 'package:nauterm/terminal/terminal_selection.dart';
import 'package:nauterm/terminal/terminal_theme.dart';
import 'package:nauterm/terminal/terminal_widget.dart';
import 'package:nauterm/ui/terminal_theme_preview.dart';
import 'package:nauterm/ui/nauterm_context_menu.dart';
import 'package:nauterm/window/native_windowing.dart';

void main() {
  setUp(() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.localeTestValue = const Locale('en');
    setAppLanguage(AppLanguage.english);
    NautermLocalizations.current = await NautermLocalizations.load(
      const Locale('en'),
    );
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearLocaleTestValue();
  });

  test(
    'mosh keeps prediction until a screen update arrives after confirmation',
    () {
      final driver = _ExitingTerminalDriver();
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();
      controller.sendInput('abc');
      expect(controller.moshPrediction, 'abc');

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshPredictionConfirmed,
          message: 'confirmed',
        ),
      );
      controller.poll();
      expect(controller.moshPrediction, 'abc');

      driver.currentSnapshot = _snapshotWithCursor(
        column: 3,
        row: 0,
        textCells: {(0, 0): 'a', (0, 1): 'b', (0, 2): 'c'},
      );
      driver.events.add(_moshScreenCommittedEvent(1));
      driver.changed = true;
      controller.poll();
      expect(controller.moshPrediction, isEmpty);

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshNetworkSwitching,
          message: 'switching',
        ),
      );
      controller.poll();
      expect(controller.moshNetworkState, MoshNetworkState.switching);

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshNetworkRestored,
          message: 'restored',
        ),
      );
      controller.poll();
      expect(controller.moshNetworkState, MoshNetworkState.restored);
      controller.dispose();
    },
  );

  test('mosh prediction requires exact committed screen content', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();
    controller.sendInput('abc');

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 1',
        stateNum: 1,
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'input confirmed',
        stateNum: 1,
      ),
    );
    driver.changed = true;
    controller.poll();
    expect(controller.moshPrediction, 'abc');

    driver.currentSnapshot = _snapshotWithCursor(
      column: 3,
      row: 0,
      textCells: {(0, 0): 'a', (0, 1): 'b', (0, 2): 'c'},
    );
    driver.events.add(_moshScreenCommittedEvent(42));
    driver.changed = true;
    controller.poll();

    expect(controller.moshPrediction, isEmpty);
    expect(controller.debugMoshCommittedScreenStateNum, 42);
    controller.dispose();
  });

  test(
    'mosh prediction stays pending when committed screen does not match',
    () {
      final driver = _ExitingTerminalDriver();
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();
      controller.sendInput('abc');
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshInputStateQueued,
          message: 'state 1',
          stateNum: 1,
        ),
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshPredictionConfirmed,
          message: 'input confirmed',
          stateNum: 1,
        ),
      );
      driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 0);
      driver.events.add(_moshScreenCommittedEvent(7));
      driver.changed = true;
      controller.poll();

      expect(controller.moshPrediction, isEmpty);
      controller.dispose();
    },
  );

  test('mosh prediction backspace requires cursor and cleared cell', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();
    controller.sendInput('a');
    controller.sendInput('');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 1',
        stateNum: 1,
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'input confirmed',
        stateNum: 1,
      ),
    );
    driver.currentSnapshot = _snapshotWithCursor(column: 0, row: 0);
    driver.events.add(_moshScreenCommittedEvent(8));
    driver.changed = true;
    controller.poll();

    expect(controller.moshPrediction, isEmpty);
    controller.dispose();
  });

  test('mosh prediction does not apply input ACK without screen commit', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();
    controller.sendInput('abc');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 1',
        stateNum: 1,
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'input confirmed',
        stateNum: 1,
      ),
    );
    driver.changed = true;
    controller.poll();

    expect(controller.moshPrediction, 'abc');
    controller.dispose();
  });

  test('old confirmation clears only the confirmed mosh prediction batch', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('abc');
    expect(controller.moshPrediction, 'abc');

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'confirmed',
      ),
    );
    controller.poll();
    expect(controller.moshPrediction, 'abc');

    driver.currentSnapshot = _snapshotWithCursor(
      column: 3,
      row: 0,
      textCells: {(0, 0): 'a', (0, 1): 'b', (0, 2): 'c'},
    );
    driver.events.add(_moshScreenCommittedEvent(9));
    driver.changed = true;
    controller.poll();

    controller.sendInput('d');
    expect(controller.moshPrediction, 'd');
    controller.dispose();
  });

  test('Mosh committed snapshot clears only batches through the acknowledged input state', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('abc');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 1',
        stateNum: 1,
      ),
    );
    controller.poll();
    controller.sendInput('def');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 2',
        stateNum: 2,
      ),
    );
    controller.poll();
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'state 1 confirmed',
        stateNum: 1,
      ),
    );
    driver.currentSnapshot = _snapshotWithCursor(
      column: 3,
      row: 0,
      textCells: {(0, 0): 'a', (0, 1): 'b', (0, 2): 'c'},
    );
    driver.events.add(_moshScreenCommittedEvent(10));
    driver.changed = true;
    controller.poll();

    expect(controller.moshPrediction, 'def');
    expect(controller.debugMoshPredictionBatches.single.inputStateNum, 2);
    controller.dispose();
  });

  test('rejected mosh input does not local-echo or create prediction', () {
    final driver = _BackpressuredTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();
    controller.sendInput('abc');

    expect(controller.moshPrediction, isEmpty);
    expect(
      controller.snapshot.cells.any((cell) => cell.text.contains('abc')),
      isFalse,
    );
    controller.dispose();
  });

  test('mosh prediction removes a whole grapheme on backspace', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('你e\u0301🙂');
    expect(controller.moshPrediction, '你e\u0301🙂');
    controller.sendInput('\b');
    expect(controller.moshPrediction, '你e\u0301');
    controller.sendInput('\b');
    expect(controller.moshPrediction, '你');
    controller.dispose();
  });

  test(
    'mosh prediction clears when the unconfirmed overlay exceeds its budget',
    () {
      final driver = _ExitingTerminalDriver();
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('a' * 300);
      expect(controller.moshPrediction, isEmpty);
      controller.dispose();
    },
  );

  test('Mosh input ACK without a committed screen snapshot retains every prediction batch', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('abc');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 1',
        stateNum: 1,
      ),
    );
    controller.poll();
    controller.sendInput('def');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshInputStateQueued,
        message: 'state 2',
        stateNum: 2,
      ),
    );
    controller.poll();
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'state 1 confirmed',
        stateNum: 1,
      ),
    );
    controller.poll();
    driver.changed = true;
    controller.poll();

    expect(controller.moshPrediction, 'abcdef');
    final batches = controller.debugMoshPredictionBatches;
    expect(batches, hasLength(2));
    expect(batches.first.inputAcked, isTrue);
    expect(batches.last.inputAcked, isFalse);
    controller.dispose();
  });

  test('mosh prediction pauses after unsupported control input until screen update', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('ab');
    expect(controller.moshPrediction, 'ab');

    controller.sendInput('\x03');
    expect(controller.moshPrediction, isEmpty);

    controller.sendInput('c');
    expect(controller.moshPrediction, isEmpty);

    driver.changed = true;
    controller.poll();

    controller.sendInput('d');
    expect(controller.moshPrediction, 'd');
    controller.dispose();
  });

  test(
    'mosh prediction batches capture cursor origin and strategy metadata',
    () {
      final driver = _ExitingTerminalDriver();
      driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 4);
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('ab');
      driver.currentSnapshot = _snapshotWithCursor(column: 5, row: 4);
      controller.sendInput('\b');

      final batches = controller.debugMoshPredictionBatches;
      expect(batches, hasLength(1));
      expect(batches.single.startColumn, 3);
      expect(batches.single.startRow, 4);
      expect(batches.single.strategy, MoshPredictionStrategy.text);
      expect(batches.single.text, 'a');
      controller.dispose();
    },
  );

  test('mosh prediction batches retain RTT at creation time', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 42',
        latencyMs: 42,
      ),
    );
    controller.poll();

    controller.sendInput('a');
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 90',
        latencyMs: 90,
      ),
    );
    controller.poll();
    controller.sendInput('b');

    final batches = controller.debugMoshPredictionBatches;
    expect(batches, hasLength(2));
    expect(batches.first.latencyMs, 42);
    expect(batches.last.latencyMs, 90);
    controller.dispose();
  });

  test(
    'later mosh prediction batches start at the predicted overlay cursor',
    () {
      final driver = _ExitingTerminalDriver();
      driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 4);
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('ab');
      controller.sendInput('d');

      final batches = controller.debugMoshPredictionBatches;
      expect(batches, hasLength(2));
      expect(batches.first.startColumn, 3);
      expect(batches.first.startRow, 4);
      expect(batches.first.text, 'ab');
      expect(batches.last.startColumn, 5);
      expect(batches.last.startRow, 4);
      expect(batches.last.text, 'd');
      controller.dispose();
    },
  );

  test('Mosh cursor at the next prediction batch origin does not discard that pending batch', () {
    final driver = _ExitingTerminalDriver();
    driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 4);
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('ab');
    controller.sendInput('cd');
    expect(controller.moshPrediction, 'abcd');

    driver.currentSnapshot = _snapshotWithCursor(column: 5, row: 4);
    controller.refreshSnapshot();

    expect(controller.moshPrediction, 'abcd');
    final batches = controller.debugMoshPredictionBatches;
    expect(batches, hasLength(2));
    expect(batches.first.text, 'ab');
    expect(batches.last.text, 'cd');
    controller.dispose();
  });

  test(
    'screen content mismatch invalidates only affected mosh prediction batches',
    () {
      final driver = _ExitingTerminalDriver();
      driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 4);
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('ab');
      controller.sendInput('cd');
      expect(controller.moshPrediction, 'abcd');

      driver.currentSnapshot = _snapshotWithCursor(
        column: 7,
        row: 4,
        textCells: const {(4, 5): 'X'},
      );
      controller.refreshSnapshot();

      expect(controller.moshPrediction, 'ab');
      final batches = controller.debugMoshPredictionBatches;
      expect(batches, hasLength(1));
      expect(batches.single.text, 'ab');
      expect(batches.single.startColumn, 3);
      expect(batches.single.startRow, 4);
      controller.dispose();
    },
  );

  test('screen content mismatch inside a batch invalidates that batch and later ones', () {
    final driver = _ExitingTerminalDriver();
    driver.currentSnapshot = _snapshotWithCursor(column: 3, row: 4);
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('ab');
    controller.sendInput('cd');
    expect(controller.moshPrediction, 'abcd');

    driver.currentSnapshot = _snapshotWithCursor(
      column: 7,
      row: 4,
      textCells: const {(4, 5): 'c', (4, 6): 'X'},
    );
    controller.refreshSnapshot();

    expect(controller.moshPrediction, 'ab');
    final batches = controller.debugMoshPredictionBatches;
    expect(batches, hasLength(1));
    expect(batches.single.text, 'ab');
    controller.dispose();
  });

  test('mosh prediction mode never disables local prediction overlay', () {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
      config: defaultTerminalConfig.copyWith(
        moshPredictionMode: TerminalMoshPredictionMode.never,
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    controller.poll();

    controller.sendInput('abc');
    expect(controller.moshPrediction, isEmpty);
    expect(controller.debugMoshPredictionBatches, isEmpty);
    controller.dispose();
  });

  test(
    'mosh prediction mode always keeps current prediction behavior enabled',
    () {
      final driver = _ExitingTerminalDriver();
      driver.currentSnapshot = _snapshotWithCursor(column: 2, row: 1);
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
        config: defaultTerminalConfig.copyWith(
          moshPredictionMode: TerminalMoshPredictionMode.always,
        ),
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('ab');
      expect(controller.moshPrediction, 'ab');
      final batches = controller.debugMoshPredictionBatches;
      expect(batches, hasLength(1));
      expect(batches.single.startColumn, 2);
      expect(batches.single.startRow, 1);
      controller.dispose();
    },
  );

  test(
    'mosh adaptive prediction pauses on low RTT and resumes on higher RTT',
    () {
      final driver = _ExitingTerminalDriver();
      final controller = TerminalController.mosh(
        host: 'example.test',
        port: 22,
        username: 'user',
        knownHostsPath: '/tmp/known-hosts',
        driver: driver,
      );
      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshEchoEnabled,
          message: 'echo enabled',
        ),
      );
      controller.poll();

      controller.sendInput('a');
      expect(controller.moshPrediction, 'a');

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshLatencyUpdated,
          message: 'latency 30',
          latencyMs: 30,
        ),
      );
      controller.poll();
      expect(controller.debugMoshLatencyMs, 30);

      controller.sendInput('b');
      expect(controller.moshPrediction, 'a');

      driver.events.add(
        const TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.moshLatencyUpdated,
          message: 'latency 90',
          latencyMs: 90,
        ),
      );
      controller.poll();
      expect(controller.debugMoshLatencyMs, 90);

      controller.sendInput('c');
      expect(controller.moshPrediction, 'ac');
      controller.dispose();
    },
  );

  test('mosh adaptive prediction can continue on a low RTT line after confirmed same-row history', () {
    final driver = _ExitingTerminalDriver();
    driver.currentSnapshot = _snapshotWithCursor(column: 0, row: 0);
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 90',
        latencyMs: 90,
      ),
    );
    controller.poll();

    controller.sendInput('a');
    expect(controller.moshPrediction, 'a');

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'confirmed',
      ),
    );
    driver.currentSnapshot = _snapshotWithCursor(
      column: 1,
      row: 0,
      textCells: {(0, 0): 'a'},
    );
    driver.events.add(_moshScreenCommittedEvent(11));
    driver.changed = true;
    controller.poll();
    expect(controller.moshPrediction, isEmpty);

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 30',
        latencyMs: 30,
      ),
    );
    controller.poll();

    controller.sendInput('b');
    expect(controller.moshPrediction, 'b');
    controller.dispose();
  });

  test('mosh adaptive low RTT confidence does not survive leaving the confirmed cursor position', () {
    final driver = _ExitingTerminalDriver();
    driver.currentSnapshot = _snapshotWithCursor(column: 0, row: 0);
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshEchoEnabled,
        message: 'echo enabled',
      ),
    );
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 90',
        latencyMs: 90,
      ),
    );
    controller.poll();

    controller.sendInput('a');

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshPredictionConfirmed,
        message: 'confirmed',
      ),
    );
    driver.currentSnapshot = _snapshotWithCursor(
      column: 0,
      row: 1,
      textCells: {(0, 0): 'a'},
    );
    driver.events.add(_moshScreenCommittedEvent(12));
    driver.changed = true;
    controller.poll();

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshLatencyUpdated,
        message: 'latency 30',
        latencyMs: 30,
      ),
    );
    controller.poll();

    controller.sendInput('b');
    expect(controller.moshPrediction, isEmpty);
    controller.dispose();
  });

  testWidgets('mosh network transitions are shown inside the terminal', (
    tester,
  ) async {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController.mosh(
      host: 'example.test',
      port: 22,
      username: 'user',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 640,
          height: 360,
          child: TerminalWidget(controller: controller),
        ),
      ),
    );

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshNetworkDegraded,
        message: 'degraded',
      ),
    );
    controller.poll();
    await tester.pump();
    expect(find.text('Connection interrupted · input queued'), findsOneWidget);

    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.moshNetworkRestored,
        message: 'restored',
      ),
    );
    controller.poll();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Connection restored'), findsOneWidget);
    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('read-only terminal ignores keyboard input', (tester) async {
    final driver = _ExitingTerminalDriver();
    final controller = TerminalController(driver: driver);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 640,
          height: 360,
          child: TerminalWidget(controller: controller, readOnly: true),
        ),
      ),
    );

    await tester.tap(find.byType(TerminalWidget));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);

    expect(driver.inputs, isEmpty);
    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('terminal controller notifies exit after driver exits', () {
    final driver = _ExitingTerminalDriver();
    var exitCount = 0;
    final controller = TerminalController(
      driver: driver,
      onExit: () => exitCount++,
    );

    driver.exited = true;
    driver.changed = true;

    expect(controller.poll(), isTrue);
    expect(exitCount, 1);

    driver.changed = false;

    expect(controller.poll(), isFalse);
    expect(exitCount, 1);

    controller.dispose();
  });

  test('terminal controller marks explicit shell exit for tab close', () {
    final driver = _ExitingTerminalDriver();
    var exitCount = 0;
    final controller = TerminalController(
      driver: driver,
      onExit: () => exitCount++,
    );

    controller.sendInput('exit');
    expect(controller.shouldCloseOnExit, isFalse);

    controller.sendInput('\r');
    expect(controller.shouldCloseOnExit, isTrue);

    driver.exited = true;
    driver.changed = true;

    expect(controller.poll(), isTrue);
    expect(exitCount, 1);
    expect(controller.shouldCloseOnExit, isTrue);

    controller.dispose();
  });

  test(
    'terminal controller clears stale explicit exit intent on more input',
    () {
      final driver = _ExitingTerminalDriver();
      final controller = TerminalController(driver: driver);

      controller.sendInput('exit\r');
      expect(controller.shouldCloseOnExit, isTrue);

      controller.sendInput('pwd');
      expect(controller.shouldCloseOnExit, isFalse);

      controller.dispose();
    },
  );

  testWidgets('terminal workspace renders', (WidgetTester tester) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    expect(find.text('New host'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('workspace-top-page:vaults')),
        matching: find.byType(AnimatedSwitcher),
      ),
      findsNothing,
    );
    expect(find.text('Local Terminal'), findsNothing);

    await _openTraditionalLocalTerminal(tester);

    expect(find.byType(TerminalView), findsOneWidget);

    await tester.tap(find.byType(TerminalView));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.folder_rounded).first);
    await tester.pump();

    expect(find.byType(TerminalView), findsNothing);
    expect(find.text('Connect to host'), findsOneWidget);
    expect(find.text('Select host'), findsOneWidget);

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit3);
    await tester.tap(find.text('Local Terminal').first);
    await tester.pump();

    expect(find.byType(TerminalView), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pump();
    final closeConfirmation = find.text('Close');
    if (closeConfirmation.evaluate().isNotEmpty) {
      await tester.tap(closeConfirmation.last);
      await tester.pump();
    }

    expect(find.byType(TerminalView), findsNothing);
    expect(find.text('Local Terminal'), findsNothing);
    expect(find.text('New host'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace chrome renders in Simplified Chinese', (
    WidgetTester tester,
  ) async {
    setAppLanguage(AppLanguage.simplifiedChinese);
    await tester.runAsync(() async {
      NautermLocalizations.current = await NautermLocalizations.load(
        const Locale('zh', 'CN'),
      );
    });
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('新建主机'), findsOneWidget);
    expect(find.text('终端'), findsOneWidget);
    expect(find.text('串口'), findsOneWidget);
    expect(find.text('密钥链'), findsOneWidget);
    expect(find.text('端口转发'), findsOneWidget);
    expect(find.text('已知主机'), findsOneWidget);
  });

  testWidgets('terminal tools panel slides with the terminal boundary', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);

    final workspaceBody = find.byKey(const ValueKey('nauterm-workspace-body'));
    final bodyBefore = tester.getRect(workspaceBody);

    await tester.tap(find.byTooltip('Show terminal tools'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final toolsRegion = find.byKey(const ValueKey('terminal-tools-region'));
    final bodyDuringOpen = tester.getRect(workspaceBody);
    final toolsDuringOpen = tester.getRect(toolsRegion);
    expect(bodyDuringOpen.right, lessThan(bodyBefore.right));
    expect(bodyDuringOpen.right, greaterThan(bodyBefore.right - 360));
    expect(bodyDuringOpen.right, closeTo(toolsDuringOpen.left, 0.1));

    await tester.pumpAndSettle();
    final bodyOpen = tester.getRect(workspaceBody);
    expect(bodyOpen.right, lessThan(bodyDuringOpen.right));

    await tester.tap(find.byTooltip('Hide terminal tools'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final bodyDuringClose = tester.getRect(workspaceBody);
    final toolsDuringClose = tester.getRect(toolsRegion);
    expect(bodyDuringClose.right, greaterThan(bodyOpen.right));
    expect(bodyDuringClose.right, lessThan(bodyBefore.right));
    expect(bodyDuringClose.right, closeTo(toolsDuringClose.left, 0.1));

    await tester.pumpAndSettle();
    expect(tester.getRect(workspaceBody), bodyBefore);
    expect(toolsRegion, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('settings update existing terminal fonts, themes and cursors', (
    tester,
  ) async {
    final previous = currentNautermRuntimeSettings();
    addTearDown(() => applyNautermRuntimeSettings(previous));
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    final terminals = find.byType(TerminalView, skipOffstage: false);
    expect(terminals, findsWidgets);
    final controller = tester.widget<TerminalView>(terminals.first).controller;
    controller.write('preserved output');

    final nextFont = terminalFontConfig.copyWith(
      family: 'monospace',
      cjkFamily: 'Test CJK',
      size: 19,
      lineHeight: 1.5,
      letterSpacing: 1,
      weight: 500,
      boldWeight: 800,
      enableLigatures: true,
    );
    terminalFontConfig = nextFont;
    terminalThemeId = 'custom';
    terminalCustomTheme = nysaDarkTerminalTheme;
    terminalFollowAppTheme = false;
    terminalCursorShape = TerminalCursorShape.underline;
    terminalCursorBlink = false;
    terminalConfigNotifier.value++;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    for (final terminal in tester.widgetList<TerminalView>(terminals)) {
      expect(terminal.config!.font, same(nextFont));
      expect(terminal.theme, same(nysaDarkTerminalTheme));
      expect(terminal.config!.cursor.shape, TerminalCursorShape.underline);
      expect(
        terminal.controller.snapshot.cursor.shape,
        TerminalCursorShape.underline,
      );
      expect(terminal.controller.snapshot.cursor.blinking, isFalse);
    }
    expect(
      controller.snapshot.cells.map((cell) => cell.text).join(),
      contains('preserved output'),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('AI provider menu opens settings on the AI page', (tester) async {
    takeRequestedSettingsPage();
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final selector = find.byKey(const ValueKey('ai-provider-model-label'));
    expect(tester.widget<Text>(selector).style?.fontWeight, FontWeight.w400);
    await tester.tap(selector);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('ai-configure-providers')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('ai-configure-providers')));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-provider-model-menu')), findsNothing);
    expect(takeRequestedSettingsPage(), NautermSettingsPage.ai);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'AI shortcut toggles the workspace chat from Vaults and terminal',
    (tester) async {
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

      Future<void> toggleAssistant() async {
        final modifier = await _pressCommandModifier(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
      }

      final composer = find.byKey(const ValueKey('ai-assistant-composer'));
      await toggleAssistant();
      expect(find.byTooltip('Hide AI Assistant'), findsOneWidget);
      expect(tester.widget<TextField>(composer).focusNode!.hasFocus, isTrue);
      await tester.enterText(composer, 'Keep this draft');
      await toggleAssistant();
      expect(find.byTooltip('Show AI Assistant'), findsOneWidget);

      await _openTraditionalLocalTerminal(tester);
      await toggleAssistant();
      expect(tester.widget<TextField>(composer).focusNode!.hasFocus, isTrue);
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Keep this draft',
      );
      await toggleAssistant();
      expect(find.byTooltip('Show AI Assistant'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('AI Assistant shares drafts across Vaults and terminal tabs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    expect(find.byTooltip('Show AI Assistant'), findsOneWidget);
    expect(find.byTooltip('Show terminal tools'), findsNothing);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    final composer = find.byKey(const ValueKey('ai-assistant-composer'));
    await tester.enterText(composer, 'Vaults draft');
    await tester.tap(find.byTooltip('Hide AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.widget<TextField>(composer).controller!.text, 'Vaults draft');
    await tester.tap(find.byTooltip('Hide AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    await _openTraditionalLocalTerminal(tester);
    expect(find.byTooltip('Show terminal tools'), findsOneWidget);

    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<TextField>(composer).controller!.text, 'Vaults draft');
    expect(find.byType(AiTerminalStrip), findsNothing);
    expect(find.byTooltip('Select terminals'), findsOneWidget);
    for (final tooltip in const ['Remove selection', 'Remove recent output']) {
      final removeContext = find.byTooltip(tooltip);
      if (removeContext.evaluate().isNotEmpty) {
        await tester.tap(removeContext.first);
        await tester.pump();
      }
    }

    expect(find.text('Start a conversation'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-assistant-composer')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('ai-context-terminalSelection')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('ai-context-recentOutput')), findsNothing);
    final panel = tester.widget<Material>(
      find.byKey(const ValueKey('ai-assistant-panel')),
    );
    expect(
      panel.color,
      Color.lerp(
        defaultTerminalTheme.primary.background,
        defaultTerminalTheme.primary.foreground,
        0.04,
      ),
    );
    expect(panel.elevation, 0);
    expect(panel.shape, isA<RoundedRectangleBorder>());
    expect(
      tester.getSize(find.byKey(const ValueKey('terminal-tool-mode:ai'))),
      const Size.square(26),
    );
    final composerSurface = tester.widget<Container>(
      find.byKey(const ValueKey('ai-assistant-composer-surface')),
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('ai-assistant-composer-surface')))
          .height,
      lessThan(109),
    );
    final composerDecoration = composerSurface.decoration! as BoxDecoration;
    expect(composerDecoration.borderRadius, BorderRadius.circular(18));
    expect(composerDecoration.boxShadow, isNotEmpty);
    final providerControls = find.byKey(
      const ValueKey('ai-composer-provider-controls'),
    );
    if (providerControls.evaluate().isNotEmpty) {
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('ai-assistant-composer-surface')),
          matching: providerControls,
        ),
        findsOneWidget,
      );
      final providerModelLabel = find.byKey(
        const ValueKey('ai-provider-model-label'),
      );
      expect(providerModelLabel, findsOneWidget);
      expect(
        find.descendant(
          of: providerControls,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                (widget.icon == LucideIcons.chevronDown ||
                    widget.icon == LucideIcons.chevronUp),
          ),
        ),
        findsOneWidget,
      );
      final providerRect = tester.getRect(providerControls);
      final sendRect = tester.getRect(
        find
            .descendant(
              of: find.byKey(const ValueKey('ai-assistant-composer-surface')),
              matching: find.byTooltip('Send'),
            )
            .first,
      );
      expect(sendRect.left - providerRect.right, greaterThanOrEqualTo(8));
      final composerRect = tester.getRect(
        find.byKey(const ValueKey('ai-assistant-composer-surface')),
      );
      final footerRect = tester.getRect(
        find.byKey(const ValueKey('ai-assistant-composer-footer')),
      );
      expect(composerRect.bottom - footerRect.bottom, lessThanOrEqualTo(1.1));
      await tester.tap(providerModelLabel);
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        find.byKey(const ValueKey('ai-provider-model-menu')),
        findsOneWidget,
      );
      final providerMenu = find.byKey(const ValueKey('ai-provider-model-menu'));
      expect(tester.getSize(providerMenu).width, lessThanOrEqualTo(320));
      expect(tester.getSize(providerMenu).height, 42);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('ai-configure-providers')))
            .height,
        32,
      );
      final selectedCheck = find.descendant(
        of: providerMenu,
        matching: find.byIcon(LucideIcons.check),
      );
      expect(
        find.byKey(const ValueKey('ai-configure-providers')),
        findsOneWidget,
      );
      if (selectedCheck.evaluate().isNotEmpty) {
        expect(selectedCheck, findsOneWidget);
        expect(
          tester.getRect(providerMenu).right -
              tester.getRect(selectedCheck).right,
          lessThanOrEqualTo(17),
        );
      }
      await tester.tapAt(const Offset(8, 8));
      await tester.pump();
    }
    final toolbarRect = tester.getRect(
      find.byKey(const ValueKey('terminal-view-toolbar')),
    );
    final rendererRect = tester.getRect(
      find.byKey(const ValueKey('terminal-renderer-region')),
    );
    final toolsRect = tester.getRect(
      find.byKey(const ValueKey('terminal-tools-region')),
    );
    expect(toolbarRect.bottom, rendererRect.top);
    expect(toolbarRect.top, toolsRect.top);
    expect(rendererRect.right, toolsRect.left);
    expect(toolbarRect.left, rendererRect.left);
    expect(toolbarRect.right, toolsRect.left);

    await tester.tap(find.byTooltip('Split right'));
    await tester.pump();
    expect(find.byType(TerminalView), findsNWidgets(2));
    expect(find.byKey(const ValueKey('terminal-tools-region')), findsOneWidget);
    final splitToolsRect = tester.getRect(
      find.byKey(const ValueKey('terminal-tools-region')),
    );
    for (final terminal in tester.widgetList<TerminalView>(
      find.byType(TerminalView),
    )) {
      final terminalRect = tester.getRect(find.byWidget(terminal));
      expect(terminalRect.right, lessThanOrEqualTo(splitToolsRect.left));
    }

    for (final mode in [
      'ai',
      'sftp',
      'systemInfo',
      'snippets',
      'shellHistory',
      'settings',
    ]) {
      expect(find.byKey(ValueKey('terminal-tool-mode:$mode')), findsOneWidget);
    }

    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:sftp')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-sftp-tool-panel')),
      findsOneWidget,
    );
    expect(find.text('No SSH session'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('terminal-tool-mode:systemInfo')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-system-info-panel')),
      findsOneWidget,
    );
    expect(find.text('No SSH session'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:settings')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('terminal-theme-gallery')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('terminal-font-family')), findsOneWidget);
    expect(find.byKey(const ValueKey('terminal-font-size')), findsOneWidget);
    final fontControl = find.byKey(const ValueKey('terminal-font-family'));
    final fontSurface = find
        .descendant(of: fontControl, matching: find.byType(AnimatedContainer))
        .first;
    Color renderedFontBorderColor() {
      final decoration =
          tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: fontSurface,
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      return (decoration.border! as Border).top.color;
    }

    final idleBorderColor = renderedFontBorderColor();
    final fontFocus = tester
        .widget<EditableText>(
          find.descendant(of: fontControl, matching: find.byType(EditableText)),
        )
        .focusNode;
    fontFocus.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final focusedBorderColor =
        ((tester.widget<AnimatedContainer>(fontSurface).decoration!
                        as BoxDecoration)
                    .border!
                as Border)
            .top
            .color;
    expect(renderedFontBorderColor(), isNot(idleBorderColor));
    expect(renderedFontBorderColor(), isNot(focusedBorderColor));
    await tester.pump(const Duration(milliseconds: 100));
    expect(renderedFontBorderColor(), focusedBorderColor);
    fontFocus.unfocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(renderedFontBorderColor(), isNot(idleBorderColor));
    expect(renderedFontBorderColor(), isNot(focusedBorderColor));
    await tester.pump(const Duration(milliseconds: 100));
    expect(renderedFontBorderColor(), idleBorderColor);
    final terminalFontRect = tester.getRect(
      find.byKey(const ValueKey('terminal-font-family')),
    );
    final fontArrow = find.descendant(
      of: fontControl,
      matching: find.byType(RotationTransition),
    );
    double fontArrowTurns() =>
        tester.widget<RotationTransition>(fontArrow).turns.value;
    expect(fontArrowTurns(), 0);
    for (final x in [terminalFontRect.right - 17, terminalFontRect.right - 2]) {
      await tester.tapAt(Offset(x, terminalFontRect.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(fontArrowTurns(), allOf(greaterThan(0), lessThan(0.5)));
      await tester.pump(const Duration(milliseconds: 70));
      expect(fontArrowTurns(), 0.5);
      expect(
        find.byKey(const ValueKey('terminal-tool-dropdown-menu')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(fontArrowTurns(), 0);
      expect(
        find.byKey(const ValueKey('terminal-tool-dropdown-menu')),
        findsNothing,
      );
    }
    await tester.tap(find.byKey(const ValueKey('terminal-font-family')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('Menlo').last);
    await tester.pump();
    expect(
      tester
          .widgetList<TerminalView>(find.byType(TerminalView))
          .every((terminal) => terminal.config?.font.family == 'Menlo'),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('terminal-font-family')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.enterText(
      find.byKey(const ValueKey('terminal-tool-dropdown-input')),
      'MesloLGS NF Custom',
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('terminal-tool-dropdown-menu')),
        matching: find.text('MesloLGS NF Custom'),
      ),
      findsOneWidget,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<TerminalView>(find.byType(TerminalView))
          .every(
            (terminal) => terminal.config?.font.family == 'MesloLGS NF Custom',
          ),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('terminal-font-family')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('terminal-tool-dropdown-menu')),
        matching: find.text('Menlo'),
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('terminal-tool-dropdown-input')),
      'Cascadia',
    );
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('terminal-tool-dropdown-menu')),
        matching: find.text('Menlo'),
      ),
      findsNothing,
    );
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('terminal-tool-dropdown-input')),
          )
          .controller
          ?.text,
      'MesloLGS NF Custom',
    );
    await tester.tap(find.byKey(const ValueKey('terminal-font-size')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(
      find.byKey(const ValueKey('terminal-tool-dropdown-menu-scroll')),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('terminal-tool-dropdown-menu')))
          .height,
      lessThanOrEqualTo(238),
    );
    await tester.tap(find.text('14').last);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('terminal-font-size')));
    await tester.pump(const Duration(milliseconds: 150));
    final sizeMenuScrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(
              const ValueKey('terminal-tool-dropdown-menu-scroll'),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(sizeMenuScrollable.position.pixels, greaterThan(0));
    await tester.tap(find.text('14').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widgetList<TerminalView>(find.byType(TerminalView))
          .every((terminal) => terminal.config?.font.size == 14),
      isTrue,
    );
    expect(find.byType(TerminalThemePreviewCard), findsWidgets);
    final themeOptions = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'terminal-theme-option:',
          ),
    );
    expect(themeOptions, findsWidgets);
    final selectedPreview = tester.widget<TerminalThemePreviewCard>(
      find
          .descendant(
            of: themeOptions.last,
            matching: find.byType(TerminalThemePreviewCard),
          )
          .first,
    );
    await tester.ensureVisible(themeOptions.last);
    await tester.tap(themeOptions.last);
    await tester.pump();
    expect(
      tester
          .widgetList<TerminalView>(find.byType(TerminalView))
          .every(
            (terminal) => terminal.theme.name == selectedPreview.theme.name,
          ),
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:ai')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('ai-assistant-composer')),
      'draft question',
    );

    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:snippets')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-snippets-panel')),
      findsOneWidget,
    );
    expect(find.text('New snippet'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-assistant-composer')), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('terminal-tool-mode:shellHistory')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-shell-history-panel')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:snippets')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:ai')));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('ai-assistant-composer')),
          )
          .controller!
          .text,
      'draft question',
    );
    await tester.tap(find.byKey(const ValueKey('terminal-tool-mode:snippets')));
    await tester.pump();

    await tester.tap(find.byTooltip('Hide terminal tools'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ai-assistant-panel')), findsNothing);

    await tester.tap(find.byTooltip('Show terminal tools'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-snippets-panel')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    expect(find.byKey(const ValueKey('ai-assistant-composer')), findsOneWidget);

    expect(find.byTooltip('Close AI Assistant'), findsNothing);
    await tester.tap(find.byTooltip('Hide AI Assistant'));
    await tester.pumpAndSettle();
    expect(find.text('Start a conversation'), findsNothing);

    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    expect(find.text('Start a conversation'), findsOneWidget);

    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final shellButtons = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(Tooltip),
    );
    await tester.tap(shellButtons.first);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Start a conversation'), findsOneWidget);
    expect(
      tester.widget<TextField>(composer).controller!.text,
      'draft question',
    );

    await tester.tap(_terminalTopTabs().first);
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Start a conversation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('AI Assistant state is isolated for each workspace', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await tester.tap(find.text('Default').first);
    await tester.pump();

    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Start a conversation'), findsOneWidget);
    expect(
      tester
          .widget<Material>(find.byKey(const ValueKey('ai-assistant-panel')))
          .color,
      Colors.white,
    );
    final overviewFeedback = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('ai-assistant-resize-feedback')),
    );
    final overviewDecoration = overviewFeedback.decoration! as BoxDecoration;
    final overviewBorder = overviewDecoration.border! as Border;
    expect(overviewBorder.left.color, isNot(Colors.transparent));
    expect(overviewBorder.top.style, BorderStyle.none);

    final composer = find.byKey(const ValueKey('ai-assistant-composer'));
    await tester.enterText(composer, 'Only in Default');
    final newWorkspace = find.text('New workspace');
    final newWorkspaceLabel = tester.widget<Text>(newWorkspace);
    expect(newWorkspaceLabel.style?.fontSize, 13);
    expect(newWorkspaceLabel.style?.fontWeight, FontWeight.w400);
    await tester.tap(newWorkspace);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final shellButtons = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(Tooltip),
    );
    await tester.tap(shellButtons.first);
    await tester.pumpAndSettle();

    expect(find.text('Start a conversation'), findsNothing);
    expect(find.byTooltip('Show AI Assistant'), findsOneWidget);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
    await tester.enterText(composer, 'Other workspace');

    await tester.tap(find.text('Default').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Start a conversation'), findsOneWidget);
    expect(
      tester.widget<TextField>(composer).controller!.text,
      'Only in Default',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace AI Assistant and its history use the app language', (
    WidgetTester tester,
  ) async {
    setAppLanguage(AppLanguage.simplifiedChinese);
    await tester.runAsync(() async {
      NautermLocalizations.current = await NautermLocalizations.load(
        const Locale('zh', 'CN'),
      );
    });
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await tester.tap(find.byKey(const ValueKey('workspace-top-tab:workspace')));
    await tester.pump();
    await tester.tap(find.byTooltip('显示 AI 助手'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final panel = find.byKey(const ValueKey('ai-assistant-panel'));
    expect(
      find.descendant(of: panel, matching: find.text('AI 助手')),
      findsOneWidget,
    );
    expect(find.text('询问有关此工作区的问题…'), findsOneWidget);

    await tester.tap(find.byTooltip('对话历史'));
    await tester.pump();
    expect(
      find.descendant(of: panel, matching: find.text('对话历史')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final chinese in [false, true]) {
    testWidgets(
      'assistant controls stay grouped and usable across widths (${chinese ? "zh" : "en"})',
      (tester) async {
        if (chinese) {
          setAppLanguage(AppLanguage.simplifiedChinese);
          await tester.runAsync(() async {
            NautermLocalizations.current = await NautermLocalizations.load(
              const Locale('zh', 'CN'),
            );
          });
        }
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

        Future<void> settle() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }

        Future<void> click(Finder finder) async {
          await tester.tap(finder);
          await settle();
        }

        Finder tip(String en, String zh) => find.byTooltip(chinese ? zh : en);
        final header = find.byKey(const ValueKey('ai-panel-header'));
        final newChat = tip('New conversation', '新建对话');
        final history = tip('Conversation history', '对话历史');
        final back = tip('Back to conversation', '返回对话');
        final refresh = tip('Refresh history', '刷新历史');
        final float = tip('Float assistant', '悬浮显示助手');
        final dock = tip('Dock assistant', '停靠助手');
        final minimize = tip('Minimize assistant', '最小化助手');
        final more = tip('More terminal tools', '更多终端工具');
        final tools = find.byKey(const ValueKey('terminal-tools-region'));
        final ai = find.byKey(const ValueKey('terminal-tool-mode:ai'));

        void checkGroups(Finder first, Finder second, Finder placement) {
          final bounds = tester.getRect(header);
          final buttons = [
            for (final f in [first, second, placement, minimize])
              tester.getRect(f),
          ];
          for (final button in buttons) {
            expect(button.size, const Size.square(26));
            expect(button.center.dy, bounds.center.dy);
            expect(bounds.contains(button.center), isTrue);
          }
          final gap = buttons[1].left - buttons[0].right;
          expect(gap, greaterThan(0));
          expect(buttons[3].left - buttons[2].right, gap);
          expect(buttons[2].left - buttons[1].right, greaterThan(gap));
          expect(buttons.last.right, lessThan(bounds.right));
        }

        await click(tip('Show AI Assistant', '显示 AI 助手'));
        checkGroups(newChat, history, float);
        expect(ai, findsNothing);
        final mainPlacement = tester.getRect(float);
        await click(history);
        expect(tester.getRect(float), mainPlacement);
        expect(
          tester.getRect(back).right,
          lessThan(tester.getRect(refresh).left),
        );
        await click(back);
        await click(minimize);

        await click(find.text(chinese ? '终端' : 'Terminal'));
        await click(tip('Show AI Assistant', '显示 AI 助手'));
        for (final width in [360.0, 320.0, 280.0, 240.0]) {
          await tester.binding.setSurfaceSize(Size(480 + width, 800));
          await settle();
          expect(tester.getSize(tools).width, width);
          checkGroups(newChat, history, float);
          expect(ai, findsOneWidget);
          expect(more, width >= 320 ? findsNothing : findsOneWidget);
          final last = width >= 320
              ? find.byKey(const ValueKey('terminal-tool-mode:settings'))
              : more;
          expect(
            tester.getRect(last).right,
            lessThan(tester.getRect(newChat).left),
          );
          expect(tester.takeException(), isNull);
        }
        final placement = tester.getRect(float);
        await click(history);
        checkGroups(back, refresh, float);
        expect(tester.getRect(float), placement);
        await click(refresh);
        await click(back);
        await click(more);
        await click(find.text(chinese ? '代码片段' : 'Snippets'));
        expect(
          find.byKey(const ValueKey('terminal-snippets-panel')),
          findsOneWidget,
        );
        expect(tip('New snippet', '新建代码片段'), findsOneWidget);
        expect(minimize, findsNothing);
        expect(more, findsNothing);
        await click(ai);
        checkGroups(newChat, history, float);
        await click(float);
        checkGroups(newChat, history, dock);
        // Floating the chat restores the tool selected earlier.
        expect(tools, findsOneWidget);
        expect(ai, findsNothing);
        expect(
          find.byKey(const ValueKey('terminal-snippets-panel')),
          findsOneWidget,
        );
        await click(history);
        expect(
          tester.getRect(back).right,
          lessThan(tester.getRect(refresh).left),
        );
        await click(back);
        await click(dock);
        expect(ai, findsOneWidget);
        checkGroups(newChat, history, float);
        await click(minimize);
        expect(header, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final terminal in [false, true]) {
    testWidgets(
      'assistant flies to the title bar and back, and animates docking (terminal: $terminal)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
        if (terminal) await _openTraditionalLocalTerminal(tester);

        final panel = find.byKey(const ValueKey('ai-assistant-panel'));
        final composer = find.byKey(const ValueKey('ai-assistant-composer'));
        Future<void> start(String tooltip) async {
          await tester.tap(find.byTooltip(tooltip));
          await tester.pump();
        }

        Future<void> advance(int ms) => tester.pump(Duration(milliseconds: ms));
        Rect bounds() {
          final box = tester.renderObject<RenderBox>(panel);
          return MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          );
        }

        await start('Show AI Assistant');
        await advance(300);
        final docked = bounds();
        await tester.enterText(composer, 'draft in flight');
        await start('Float assistant');
        await advance(90);
        final undocking = bounds();
        await advance(100);
        final initial = bounds();
        expect(
          undocking.height,
          inExclusiveRange(initial.height, docked.height),
        );
        await tester.drag(
          find.byKey(const ValueKey('ai-panel-header')),
          const Offset(-200, 40),
        );
        await tester.pump();
        await tester.drag(
          find.byKey(const ValueKey('ai-resize-bottom-left')),
          const Offset(-50, 35),
        );
        await tester.pump();
        final moved = bounds();
        expect(moved.width, greaterThan(initial.width));
        expect(moved.left, lessThan(initial.left));

        await start('Minimize assistant');
        final icon = tester.getCenter(find.byTooltip('Show AI Assistant'));
        await advance(130);
        final middle = bounds();
        expect(middle.width / moved.width, inExclusiveRange(.35, .75));
        expect(middle.center.dx, inExclusiveRange(moved.center.dx, icon.dx));
        expect(middle.center.dy, inExclusiveRange(icon.dy, moved.center.dy));
        await advance(115);
        expect((bounds().center - icon).distance, lessThan(5));
        await advance(20);
        expect(panel, findsNothing);

        await start('Show AI Assistant');
        await advance(130);
        expect(bounds(), rectMoreOrLessEquals(middle, epsilon: .1));
        await advance(140);
        expect(bounds(), moved);
        expect(
          tester.widget<TextField>(composer).controller!.text,
          'draft in flight',
        );

        // Reverse a second flight before the panel reaches the title bar.
        await start('Minimize assistant');
        await advance(110);
        final interrupted = bounds();
        await start('Show AI Assistant');
        expect(bounds(), rectMoreOrLessEquals(interrupted, epsilon: .1));
        await advance(300);
        expect(bounds(), moved);
        await start('Conversation history');
        await advance(250);
        await start('Dock assistant');
        await advance(90);
        expect(bounds().height, inExclusiveRange(moved.height, docked.height));
        await advance(100);
        expect(bounds(), docked);
        expect(find.byTooltip('Back to conversation'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'reduced motion settles assistant placement and visibility in one frame',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.binding.setSurfaceSize(const Size(1280, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      final panel = find.byKey(const ValueKey('ai-assistant-panel'));
      Future<void> click(String label) async {
        await tester.tap(find.byTooltip(label));
        await tester.pump();
      }

      await click('Show AI Assistant');
      final docked = tester.getRect(panel);
      await click('Float assistant');
      final floating = tester.getRect(panel);
      expect(floating.height, lessThan(docked.height));
      await click('Minimize assistant');
      expect(panel, findsNothing);
      await click('Show AI Assistant');
      expect(tester.getRect(panel), floating);
      await click('Dock assistant');
      expect(tester.getRect(panel), docked);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('floating terminal chat stays independent of the tools panel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    Future<void> click(Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }

    final composer = find.byKey(const ValueKey('ai-assistant-composer'));
    final tools = find.byKey(const ValueKey('terminal-tools-region'));
    final panel = find.byKey(const ValueKey('ai-assistant-panel'));
    await click(find.byTooltip('Show AI Assistant'));
    await tester.enterText(composer, 'Independent draft');
    await click(find.byTooltip('Float assistant'));
    expect(tools, findsNothing);
    await tester.drag(
      find.byKey(const ValueKey('ai-panel-header')),
      const Offset(-440, 0),
    );
    await tester.pump();
    final bounds = tester.getRect(panel);
    await click(find.byTooltip('Show terminal tools'));
    expect(tools, findsOneWidget);
    await click(find.byKey(const ValueKey('terminal-tool-mode:snippets')));
    final snippets = find.byKey(const ValueKey('terminal-snippets-panel'));
    expect(snippets, findsOneWidget);
    expect(tester.getRect(panel), bounds);
    await click(find.byTooltip('Minimize assistant'));
    expect(composer, findsNothing);
    expect(find.byKey(const ValueKey('terminal-tool-mode:ai')), findsNothing);
    expect(snippets, findsOneWidget);
    await click(find.byTooltip('Show AI Assistant'));
    expect(snippets, findsOneWidget);
    await click(find.byTooltip('Hide terminal tools'));
    expect(tools, findsNothing);
    expect(tester.getRect(panel), bounds);
    expect(
      tester.widget<TextField>(composer).controller!.text,
      'Independent draft',
    );
    await click(find.byTooltip('Show terminal tools'));
    await tester.enterText(composer, 'Changed while floating');
    await click(find.byTooltip('Dock assistant'));
    expect(
      tester.widget<TextField>(composer).controller!.text,
      'Changed while floating',
    );
    expect(tools, findsOneWidget);
    expect(composer, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'AI Assistant floats, moves, resizes and restores the same conversation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      Future<void> click(String tooltip) async {
        await tester.tap(find.byTooltip(tooltip));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await click('Show AI Assistant');
      final composer = find.byKey(const ValueKey('ai-assistant-composer'));
      await tester.enterText(composer, 'still here');
      await click('Float assistant');
      final panel = find.byKey(const ValueKey('ai-assistant-panel'));
      final start = tester.getRect(panel);
      await tester.drag(
        find.byKey(const ValueKey('ai-panel-header')),
        const Offset(-100, 55),
      );
      await tester.pump();
      final moved = tester.getRect(panel);
      expect(moved.left, lessThan(start.left));
      expect(moved.top, greaterThan(start.top));
      const macCursor = MethodChannel('com.korvect.nauterm/mouse_cursor');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? activeDiagonal;
      messenger.setMockMethodCallHandler(macCursor, (call) async {
        expect(call.method, 'activateResizeCursor');
        activeDiagonal = call.arguments as String;
        return null;
      });
      messenger.setMockMethodCallHandler(SystemChannels.mouseCursor, (
        call,
      ) async {
        expect(call.method, 'activateSystemCursor');
        activeDiagonal = null;
        return null;
      });
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: moved.center);
      for (final (name, corner) in const [
        ('top-left', Alignment.topLeft),
        ('top-right', Alignment.topRight),
        ('bottom-left', Alignment.bottomLeft),
        ('bottom-right', Alignment.bottomRight),
      ]) {
        final handle = find.byKey(ValueKey('ai-resize-$name'));
        final cursor = corner.x == corner.y
            ? SystemMouseCursors.resizeUpLeftDownRight
            : SystemMouseCursors.resizeUpRightDownLeft;
        await mouse.moveTo(corner.withinRect(moved));
        await tester.pump();
        expect(activeDiagonal, cursor.kind, reason: name);
        await mouse.moveTo(moved.center);
        await tester.pump();
        expect(activeDiagonal, isNull, reason: name);
        final opposite = Alignment(-corner.x, -corner.y);
        final before = tester.getRect(panel);
        final delta = Offset(40 * corner.x, 40 * corner.y);
        await tester.drag(handle, delta);
        await tester.pump();
        final after = tester.getRect(panel);
        expect(opposite.withinRect(after), opposite.withinRect(before));
        expect(corner.withinRect(after), corner.withinRect(before) + delta);
        await tester.drag(handle, -delta);
        await tester.pump();
        expect(tester.getRect(panel), before);
      }
      await mouse.removePointer();
      await tester.drag(
        find.byKey(const ValueKey('ai-resize-top-left')),
        const Offset(500, 500),
      );
      await tester.pump();
      final resized = tester.getRect(panel);
      expect(resized.size, const Size(320, 350));
      expect(resized.bottomRight, moved.bottomRight);
      await click('Minimize assistant');
      expect(panel, findsNothing);
      await click('Show AI Assistant');
      expect(tester.getRect(panel), resized);
      await click('Dock assistant');
      expect(tester.widget<TextField>(composer).controller!.text, 'still here');
      expect(
        find.byKey(const ValueKey('ai-assistant-resize-handle')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('AI Assistant panel can be resized from its left edge', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pumpAndSettle();

    final panel = find.byKey(const ValueKey('ai-assistant-panel'));
    final handle = find.byKey(const ValueKey('ai-assistant-resize-handle'));
    final initialWidth = tester.getSize(panel).width;
    expect(handle, findsOneWidget);
    expect(
      find.byKey(const ValueKey('ai-assistant-add-attachment')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Tool Permissions · Balanced'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask every time'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tool Permissions · Ask every time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use settings · Balanced'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Tool Permissions · Balanced'), findsOneWidget);
    final feedback = find.byKey(const ValueKey('ai-assistant-resize-feedback'));
    final idleFeedbackDecoration =
        tester.widget<AnimatedContainer>(feedback).decoration as BoxDecoration;
    final idleFeedbackBorder = idleFeedbackDecoration.border! as Border;
    expect(idleFeedbackBorder.left.color, Colors.transparent);
    expect(idleFeedbackBorder.top.color, Colors.transparent);

    await tester.drag(handle, const Offset(60, 0));
    await tester.pumpAndSettle();
    final resizedWidth = tester.getSize(panel).width;
    expect(resizedWidth, lessThan(initialWidth));

    await tester.drag(handle, const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(panel).width, greaterThan(resizedWidth));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('composer visibility is remembered by its terminal split', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byTooltip('Hide Composer'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('terminal-composer-surface')),
      findsNothing,
    );

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(TerminalView), findsNothing);

    await tester.tap(find.text('Local Terminal').first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('terminal-composer-surface')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('empty port forwarding page uses the shared empty state', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await tester.tap(find.text('Port Forwarding'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('No forwarding rules yet'), findsOneWidget);
    expect(find.text('Add forwarding'), findsOneWidget);
    expect(find.text('Port Forwarding'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('settings button invokes opener', (WidgetTester tester) async {
    var openedSettings = false;

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {
          openedSettings = true;
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('sidebar-settings-button')));
    await tester.pump();

    expect(openedSettings, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('double clicking top bar toggles window maximize', (
    WidgetTester tester,
  ) async {
    var toggleCount = 0;
    fullscreenNotifier.value = false;

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {},
        onStartWindowDrag: () {},
        onToggleWindowMaximized: () => toggleCount++,
      ),
    );

    await _doubleClickWithMouse(tester, const Offset(700, 22));

    expect(toggleCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('double clicking a top bar tab does not drag or maximize', (
    WidgetTester tester,
  ) async {
    var dragCount = 0;
    var toggleCount = 0;
    fullscreenNotifier.value = false;

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {},
        onStartWindowDrag: () => dragCount++,
        onToggleWindowMaximized: () => toggleCount++,
      ),
    );

    final vaultsTab = find
        .ancestor(
          of: find.text('Vaults'),
          matching: find.byType(GestureDetector),
        )
        .first;
    final tabRect = tester.getRect(vaultsTab);
    await _doubleClickWithMouse(tester, Offset(tabRect.center.dx, 2));

    expect(dragCount, 0);
    expect(toggleCount, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('double clicking top bar button regions does not maximize', (
    WidgetTester tester,
  ) async {
    var dragCount = 0;
    var toggleCount = 0;
    fullscreenNotifier.value = false;

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {},
        onStartWindowDrag: () => dragCount++,
        onToggleWindowMaximized: () => toggleCount++,
      ),
    );

    await _openTraditionalLocalTerminal(tester);
    for (final tooltip in const [
      'Quick Connect',
      'Show AI Assistant',
      'Show terminal tools',
    ]) {
      final buttonRect = tester.getRect(find.byTooltip(tooltip));
      await _doubleClickWithMouse(tester, Offset(buttonRect.center.dx, 2));
    }

    expect(dragCount, 0);
    expect(toggleCount, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal top bar buttons expose clear interaction states', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);

    final quickConnectButton = find
        .ancestor(
          of: find.byTooltip('Quick Connect'),
          matching: find.byType(IconButton),
        )
        .first;
    final quickConnect = tester.widget<IconButton>(quickConnectButton);
    final interactionOverlay = quickConnect.style!.overlayColor!;
    final idle = interactionOverlay.resolve(<WidgetState>{});
    final hovered = interactionOverlay.resolve(<WidgetState>{
      WidgetState.hovered,
    });
    final pressed = interactionOverlay.resolve(<WidgetState>{
      WidgetState.pressed,
    });

    expect(idle, isNull);
    expect(hovered, isNot(idle));
    expect(pressed, isNot(hovered));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('right top bar blank area can drag and maximize the window', (
    WidgetTester tester,
  ) async {
    var dragCount = 0;
    var toggleCount = 0;
    fullscreenNotifier.value = false;

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {},
        onStartWindowDrag: () => dragCount++,
        onToggleWindowMaximized: () => toggleCount++,
      ),
    );

    await _doubleClickWithMouse(tester, const Offset(797, 22));

    expect(dragCount, 1);
    expect(toggleCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fullscreen top bar cannot drag or maximize the window', (
    WidgetTester tester,
  ) async {
    var dragCount = 0;
    var toggleCount = 0;
    fullscreenNotifier.value = true;
    addTearDown(() => fullscreenNotifier.value = false);

    await tester.pumpWidget(
      NautermApp(
        onOpenSettings: () {},
        onStartWindowDrag: () => dragCount++,
        onToggleWindowMaximized: () => toggleCount++,
      ),
    );

    await _doubleClickWithMouse(tester, const Offset(700, 22));

    expect(dragCount, 0);
    expect(toggleCount, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('file drop is enabled only while SFTP page is visible', (
    WidgetTester tester,
  ) async {
    const channel = MethodChannel('com.korvect.nauterm/file_drop');
    final enabledStates = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setEnabled') {
            final arguments = call.arguments as Map<Object?, Object?>;
            enabledStates.add(arguments['enabled'] as bool);
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 200));

    expect(enabledStates, contains(true));

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit1);
    await tester.pump(const Duration(milliseconds: 200));

    expect(enabledStates.last, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SFTP page keeps state when switching away', (
    WidgetTester tester,
  ) async {
    const channel = MethodChannel('com.korvect.nauterm/file_drop');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Filter').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'needle');
    await tester.pump();

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit1);
    await tester.pump(const Duration(milliseconds: 200));
    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 200));

    final filter = tester.widget<TextField>(find.byType(TextField).first);
    expect(filter.controller?.text, 'needle');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('open SFTP actions menu follows language changes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('com.korvect.nauterm/file_drop');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final english = NautermLocalizations.current;
    await tester.runAsync(
      () => NautermLocalizations.load(const Locale('zh', 'CN')),
    );
    setAppLanguage(AppLanguage.simplifiedChinese);
    addTearDown(() {
      setAppLanguage(AppLanguage.english);
      NautermLocalizations.current = english;
    });

    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('sftp-empty-use-local-button')));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('操作').first);
    await tester.pump();
    expect(find.text('新建文件夹'), findsOneWidget);

    setAppLanguage(AppLanguage.english);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('New Folder'), findsOneWidget);
    expect(find.text('新建文件夹'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SFTP local panes keep independent state', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('com.korvect.nauterm/file_drop');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byKey(const ValueKey('sftp-empty-use-local-button')));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Connect to host'), findsNothing);
    expect(find.byTooltip('Tasks'), findsNothing);
    expect(find.byTooltip('Favorite current path'), findsNothing);
    expect(find.byTooltip('Show favorite paths'), findsNothing);
    expect(
      find.byKey(const ValueKey('sftp-transfer-target:left')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('sftp-transfer-target:right')),
      findsOneWidget,
    );
    final leftPane = find.byKey(const ValueKey('sftp-transfer-target:left'));
    final leftHome = find.descendant(
      of: leftPane,
      matching: find.byTooltip('Home'),
    );
    final leftBack = find.descendant(
      of: leftPane,
      matching: find.byTooltip('Back'),
    );
    expect(leftHome, findsOneWidget);
    expect(leftBack, findsOneWidget);
    expect(
      tester.getCenter(leftHome).dx,
      lessThan(tester.getCenter(leftBack).dx),
    );
    final breadcrumbs = find.descendant(
      of: leftPane,
      matching: find.byKey(const ValueKey('sftp-path-breadcrumbs')),
    );
    Future<void> editPath() async {
      final rect = tester.getRect(breadcrumbs);
      await tester.tapAt(Offset(rect.right - 8, rect.center.dy));
      await tester.pump();
      await tester.pump();
    }

    final pathInput = find.byKey(const ValueKey('sftp-path-editor'));
    await editPath();
    final pathField = tester.widget<TextField>(pathInput);
    expect(pathField.style?.fontSize, 13);
    expect(pathField.style?.fontWeight, FontWeight.w400);
    final originalPath = pathField.controller!.text;
    await tester.enterText(pathInput, 'unsubmitted-path');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(pathInput, findsNothing);
    await editPath();
    expect(tester.widget<TextField>(pathInput).controller!.text, originalPath);
    await tester.tap(find.byTooltip('Cancel path editing'));
    await tester.pump();
    expect(pathInput, findsNothing);

    if (Platform.isWindows) {
      final driveSelectors = find.byKey(
        ValueKey('sftp-local-drive-selector:C:${Platform.pathSeparator}'),
      );
      expect(driveSelectors, findsNWidgets(2));
      tester.widget<InkWell>(driveSelectors.first).onTap!();
      await tester.pump();
      expect(find.byType(NautermDropdownSurface), findsOneWidget);
      expect(
        tester.getSize(find.byType(NautermDropdownSurface)).width,
        greaterThanOrEqualTo(180),
      );
      final cDriveOption = find
          .descendant(
            of: find.byType(NautermDropdownSurface),
            matching: find.text('C:${Platform.pathSeparator}'),
          )
          .first;
      expect(cDriveOption, findsOneWidget);
      await tester.tap(cDriveOption);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NautermDropdownSurface), findsNothing);
    }
    await tester.tap(find.text('Filter').first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'left-only');
    await tester.pump();

    await tester.tap(find.text('Filter').last);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'right-only');
    await tester.pump();

    final filterValues = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((field) => field.controller?.text)
        .toList();
    expect(filterValues, containsAll(<String>['left-only', 'right-only']));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal SFTP shortcut requires an SSH session', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _openTraditionalLocalTerminal(tester);
    expect(find.byType(TerminalView), findsOneWidget);

    await _sendShowSftpShortcut(tester);

    expect(find.text('SFTP is available for SSH sessions.'), findsOneWidget);
    expect(find.byType(TerminalView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quick connect opens from tab plus and shortcut', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Quick Connect'), findsOneWidget);
    expect(find.text('Shells'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Quick Connect'), findsNothing);

    await _sendNewTabShortcut(tester);

    expect(find.text('Quick Connect'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Quick Connect'), findsNothing);

    await _sendQuickConnectShortcut(tester);

    expect(find.text('Quick Connect'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('overview opens a terminal from its header or open button', (
    tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    await _switchToMultiWorkspace(tester);

    final open = find.byTooltip('Open terminal tab');
    expect(open, findsOneWidget);
    final headerPadding = tester.getRect(open).centerRight + const Offset(4, 0);

    await tester.tapAt(headerPadding);
    await tester.pump(const Duration(milliseconds: 350));
    expect(open, findsOneWidget);

    await _doubleClickWithMouse(tester, headerPadding);
    expect(open, findsNothing);
    expect(find.byType(TerminalView), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('workspace-top-tab:workspace')));
    await tester.pump();
    await tester.tap(open);
    await tester.pump();
    expect(open, findsNothing);
    expect(find.byType(TerminalView), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quick connect opens the first shell directly', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump(const Duration(milliseconds: 200));

    final shellButtons = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(Tooltip),
    );
    expect(shellButtons, findsWidgets);
    final shellLabel = tester.widget<Text>(
      find.descendant(of: shellButtons.first, matching: find.byType(Text)),
    );
    expect(shellLabel.style?.fontSize, 13);
    expect(shellLabel.style?.fontWeight, FontWeight.w500);
    await tester.tap(shellButtons.first);
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Quick Connect'), findsNothing);
    expect(find.byType(TerminalView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quick connect shell grid adapts columns and previews two rows', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump(const Duration(milliseconds: 200));

    final shellGridFinder = find.byType(GridView);
    final shellGrid = tester.widget<GridView>(shellGridFinder);
    final delegate =
        shellGrid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    final shellTooltips = find.descendant(
      of: shellGridFinder,
      matching: find.byType(Tooltip),
    );
    final shellLabels = shellTooltips
        .evaluate()
        .map((element) => (element.widget as Tooltip).message)
        .whereType<String>()
        .toSet();
    final hasLongWindowsLabel =
        shellLabels.contains('Windows PowerShell') ||
        shellLabels.contains('Command Prompt');
    // The final decision uses TextPainter, so non-Windows shell labels can
    // also require three columns depending on the platform font metrics.
    expect(delegate.crossAxisCount, anyOf(3, 4));
    if (hasLongWindowsLabel) {
      expect(delegate.crossAxisCount, 3);
    }

    final previewCount = delegate.crossAxisCount * 2;
    final showAll = find.text('Show All');
    if (showAll.evaluate().isNotEmpty) {
      expect(shellTooltips, findsNWidgets(previewCount));
      await tester.tap(showAll);
      await tester.pump();
      expect(shellTooltips.evaluate().length, greaterThan(previewCount));
    } else {
      expect(shellTooltips.evaluate().length, lessThanOrEqualTo(previewCount));
    }

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('temporary SSH tabs use the host title', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
      find.byType(TextField).last,
      'ssh demo@example.invalid',
    );
    await tester.pump();

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 200));

    final hostTitles = find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == 'example.invalid',
    );
    expect(hostTitles, findsNWidgets(2));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace tab shortcuts switch visible tabs', (
    WidgetTester tester,
  ) async {
    final previousSftpTabEnabled = sftpTabEnabled;
    final previousWorkspacePageEnabled = workspacePageEnabled;
    setSftpTabEnabled(true);
    setWorkspacePageEnabled(true);
    addTearDown(() {
      setSftpTabEnabled(previousSftpTabEnabled);
      setWorkspacePageEnabled(previousWorkspacePageEnabled);
    });
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    expect(find.text('New host'), findsOneWidget);

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit2);

    expect(find.text('Connect to host'), findsOneWidget);

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit1);

    expect(find.text('New host'), findsOneWidget);

    await _sendNextTabShortcut(tester);

    expect(find.text('Connect to host'), findsOneWidget);

    await _sendNextTabShortcut(tester);

    expect(find.text('No terminal sessions'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey('workspace-top-page:sessions')),
        matching: find.byType(AnimatedSwitcher),
      ),
      findsNothing,
    );

    await _sendNextTabShortcut(tester);

    expect(find.text('New host'), findsOneWidget);

    await _sendPreviousTabShortcut(tester);

    expect(find.text('No terminal sessions'), findsOneWidget);

    await _sendPreviousTabShortcut(tester);

    expect(find.text('Connect to host'), findsOneWidget);

    await _sendPreviousTabShortcut(tester);

    expect(find.text('New host'), findsOneWidget);

    await _sendPreviousTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceLeft,
    );

    expect(find.text('No terminal sessions'), findsOneWidget);

    await _sendNextTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceRight,
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('New host'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shifted bracket aliases switch workspace tabs', (
    WidgetTester tester,
  ) async {
    final previousSftpTabEnabled = sftpTabEnabled;
    final previousWorkspacePageEnabled = workspacePageEnabled;
    setSftpTabEnabled(true);
    setWorkspacePageEnabled(true);
    addTearDown(() {
      setSftpTabEnabled(previousSftpTabEnabled);
      setWorkspacePageEnabled(previousWorkspacePageEnabled);
    });
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    expect(find.text('New host'), findsOneWidget);

    await _sendNextTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceRight,
    );
    expect(find.text('Connect to host'), findsOneWidget);

    await _sendNextTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceRight,
    );
    expect(find.text('No terminal sessions'), findsOneWidget);

    await _sendPreviousTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceLeft,
    );
    expect(find.text('Connect to host'), findsOneWidget);

    await _sendPreviousTabShortcut(
      tester,
      logicalKey: LogicalKeyboardKey.braceLeft,
    );
    expect(find.text('New host'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tab shortcuts skip pages hidden from the top bar', (
    WidgetTester tester,
  ) async {
    final previousSftpTabEnabled = sftpTabEnabled;
    final previousWorkspacePageEnabled = workspacePageEnabled;
    setSftpTabEnabled(true);
    setWorkspacePageEnabled(false);
    addTearDown(() {
      setSftpTabEnabled(previousSftpTabEnabled);
      setWorkspacePageEnabled(previousWorkspacePageEnabled);
    });
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    expect(find.text('New host'), findsOneWidget);

    await _sendNextTabShortcut(tester);
    expect(find.text('Connect to host'), findsOneWidget);

    await _sendNextTabShortcut(tester);
    expect(find.text('New host'), findsOneWidget);
    expect(find.text('No terminal sessions'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace layout can switch back to traditional tabs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    expect(find.text('New host'), findsOneWidget);

    await _switchToMultiWorkspace(tester);

    expect(find.text('No terminal sessions'), findsOneWidget);

    await _switchToSingleWorkspace(tester);

    expect(find.text('New host'), findsOneWidget);

    await _openTraditionalLocalTerminal(tester);

    expect(find.byType(TerminalView), findsOneWidget);

    await tester.tap(find.byIcon(Icons.folder_rounded).first);
    await tester.pump();

    expect(find.byType(TerminalView), findsNothing);
    expect(find.text('Connect to host'), findsOneWidget);

    await tester.tap(find.text('Local Terminal'));
    await tester.pump();

    expect(find.byType(TerminalView), findsOneWidget);

    await _switchToMultiWorkspace(tester);

    expect(find.byType(TerminalView), findsOneWidget);
    expect(_terminalTopTabs(), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('opening a terminal does not reparent overlays during layout', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1036, 739));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _openTraditionalLocalTerminal(tester);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(find.byType(TerminalView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal view toolbar new tab stays inside terminal view', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _switchToMultiWorkspace(tester);

    await _openLocalTerminal(tester);
    await _openLocalTerminal(tester);

    expect(find.byType(TerminalView), findsOneWidget);
    expect(_terminalTopTabs(), findsNWidgets(2));

    await tester.tap(find.byIcon(Icons.folder_rounded).first);
    await tester.pump();

    expect(find.byType(TerminalView), findsNothing);

    await _sendSelectTabShortcut(tester, LogicalKeyboardKey.digit4);

    expect(find.byType(TerminalView), findsOneWidget);
    expect(_terminalTopTabs(), findsNWidgets(2));

    final selectedTopTab = _terminalTopTabs().last;
    await tester.tap(
      find.descendant(
        of: selectedTopTab,
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pump();
    if (find.text('Close Terminal?').evaluate().isNotEmpty) {
      await tester.tap(find.text('Close').last);
      await tester.pump();
    }

    expect(find.byType(TerminalView), findsOneWidget);
    expect(_terminalTopTabs(), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'floating chat follows the workspace and outlives its terminals',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      await _switchToMultiWorkspace(tester);
      await _openLocalTerminal(tester);
      await _openLocalTerminal(tester);

      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
      }

      await tap(find.byTooltip('Show AI Assistant'));
      await tap(find.byTooltip('Float assistant'));
      final composer = find.byKey(const ValueKey('ai-assistant-composer'));
      final panel = find.byKey(const ValueKey('ai-assistant-panel'));
      final bounds = tester.getRect(panel);
      final strip = find.byType(AiTerminalStrip);
      final links = tester.widget<AiTerminalStrip>(strip);
      final original = links.terminals.single;
      final chat = links.menuFor(original).chat;
      await tester.enterText(composer, 'Persistent draft');

      for (final target in [
        _terminalTopTabs().first,
        find.byIcon(Icons.folder_rounded).first,
        find.text('Default').first,
        _terminalTopTabs().last,
      ]) {
        await tap(target);
        final current = tester.widget<AiTerminalStrip>(strip);
        expect(current.terminals.single.id, original.id);
        expect(current.menuFor(current.terminals.single).chat, same(chat));
        expect(
          tester.widget<TextField>(composer).controller!.text,
          'Persistent draft',
        );
        expect(tester.getRect(panel), bounds);
      }

      for (var remaining = 1; remaining >= 0; remaining--) {
        await tap(
          find.descendant(
            of: _terminalTopTabs().last,
            matching: find.byIcon(Icons.close_rounded),
          ),
        );
        if (find.text('Close Terminal?').evaluate().isNotEmpty) {
          await tap(find.text('Close').last);
        }
        expect(_terminalTopTabs(), findsNWidgets(remaining));
        expect(chat.attachedTerminals, isEmpty);
        expect(strip, findsNothing);
        expect(
          tester.widget<TextField>(composer).controller!.text,
          'Persistent draft',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('terminal chat keeps the split that opened it when focus moves', (
    tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _switchToMultiWorkspace(tester);
    await _openLocalTerminal(tester);

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
    }

    await tap(find.byTooltip('Split right'));
    final panes = find.byType(TerminalWidget);
    expect(panes, findsNWidgets(2));
    final right = tester.widget<TerminalWidget>(panes.last).controller;
    await tap(panes.last);
    await tap(find.byTooltip('Show AI Assistant'));
    AiTerminalStrip strip() =>
        tester.widget<AiTerminalStrip>(find.byType(AiTerminalStrip));
    final first = strip().terminals.single;
    expect(first.controller, same(right));
    final chat = strip().menuFor(first).chat;
    chat.setRecentOutput(first.id, false);
    await tap(find.byTooltip('Hide AI Assistant'));
    await tap(panes.first);
    await tap(find.byTooltip('Show AI Assistant'));
    expect(strip().terminals.single.controller, same(right));
    expect(chat.includesRecentOutput(first.id), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal picker keeps its checks in sync until dismissed', (
    tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _switchToMultiWorkspace(tester);
    await _openLocalTerminal(tester);
    await _openLocalTerminal(tester);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));

    Future<void> tap(Finder item) async {
      await tester.tap(item);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
    }

    final picker = find.byTooltip('Select terminals');
    final items = find.textContaining(RegExp(r' · t[0-9]+'));
    final checked = find.byWidgetPredicate(
      (w) => w is NautermDropdownItemContent && w.selected,
    );
    final strip = find.byType(AiTerminalStrip);
    final initialId = tester.widget<AiTerminalStrip>(strip).terminals.single.id;
    await tap(picker);
    expect(items, findsNWidgets(2));
    expect(checked, findsOneWidget);
    expect(find.descendant(of: checked, matching: items.last), findsOneWidget);
    await tap(items.first);
    expect(checked, findsNWidgets(2));
    expect(tester.widget<AiTerminalStrip>(strip).terminals, hasLength(2));
    await tap(items.first);
    expect(checked, findsOneWidget);
    expect(
      tester.widget<AiTerminalStrip>(strip).terminals.single.id,
      initialId,
    );
    await tap(items.last);
    expect(checked, findsNothing);
    expect(strip, findsNothing);
    expect(items, findsNWidgets(2));
    await tap(items.last);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(items, findsNothing);
    expect(strip, findsOneWidget);
    await tap(picker);
    expect(checked, findsOneWidget);
    await tester.tapAt(const Offset(6, 100));
    await tester.pump();
    expect(items, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing a linked background tab clears the active chat strip', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _switchToMultiWorkspace(tester);
    await _openLocalTerminal(tester);
    await _openLocalTerminal(tester);
    await tester.tap(find.byTooltip('Show AI Assistant'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    await tester.tap(find.byTooltip('Select terminals'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    final items = find.textContaining(RegExp(r' · t[0-9]+'));
    expect(items, findsNWidgets(2));
    await tester.tap(items.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(items.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(
      tester.widget<AiTerminalStrip>(find.byType(AiTerminalStrip)).terminals,
      hasLength(1),
    );
    await tester.tap(
      find.descendant(
        of: _terminalTopTabs().first,
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pump();
    if (find.text('Close Terminal?').evaluate().isNotEmpty) {
      await tester.tap(find.text('Close').last);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 260));
    expect(_terminalTopTabs(), findsOneWidget);
    expect(find.byType(AiTerminalStrip), findsNothing);
    expect(find.byTooltip('Select terminals'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('close shortcut does not stack terminal confirmation dialogs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _switchToMultiWorkspace(tester);
    await _openLocalTerminal(tester);
    await _openLocalTerminal(tester);

    await _sendCloseTabShortcut(tester);
    expect(find.text('Close Terminal?'), findsOneWidget);

    await _sendCloseTabShortcut(tester);
    expect(find.text('Close Terminal?'), findsOneWidget);
    expect(_terminalTopTabs(), findsNWidgets(2));

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace split creates another terminal view', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));

    await _switchToMultiWorkspace(tester);

    await _openLocalTerminal(tester);

    expect(find.byType(TerminalView), findsOneWidget);

    await tester.tap(find.byTooltip('Split right'));
    await tester.pump();

    expect(find.byType(TerminalView), findsNWidgets(2));

    await tester.tap(
      find.byType(TerminalWidget).last,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await tester.tap(find.text('Close').last);
    await tester.pump();
    if (find.text('Close Terminal?').evaluate().isNotEmpty) {
      await tester.tap(find.text('Close').last);
      await tester.pump();
    }

    expect(find.byType(TerminalView), findsOneWidget);
    expect(find.text('No terminal sessions'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('terminal cursor blinks when focused', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await _openTraditionalLocalTerminal(tester);
    await tester.tap(_terminalPaintFinder());
    await tester.pump();

    expect(_terminalPainter(tester).showCursor, isTrue);

    await tester.pump(
      defaultTerminalConfig.cursor.blinkInterval +
          const Duration(milliseconds: 1),
    );

    expect(_terminalPainter(tester).showCursor, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _ExitingTerminalDriver implements TerminalDriver {
  bool changed = false;
  bool exited = false;
  final List<TerminalConnectionEvent> events = [];
  final List<String> inputs = [];
  TerminalSnapshot currentSnapshot = TerminalSnapshot.blank();

  @override
  bool get isExited => exited;

  @override
  TerminalSnapshot get snapshot => currentSnapshot;

  @override
  void resize(int columns, int rows, {int cellWidth = 1, int cellHeight = 1}) {}

  @override
  void write(String data) {}

  @override
  void writeBytes(Uint8List bytes) {}

  @override
  bool sendInput(String data) {
    inputs.add(data);
    return true;
  }

  @override
  Uint8List drainOutputCapture() => Uint8List(0);

  @override
  bool suppressOutputUntil(Uint8List marker) => false;

  @override
  bool cancelOutputSuppression() => false;

  @override
  bool scrollLines(int lines) => false;

  @override
  bool scrollPageUp() => false;

  @override
  bool scrollPageDown() => false;

  @override
  bool scrollToBottom() => false;

  @override
  TerminalSearchResult search(
    String query, {
    required TerminalSearchDirection direction,
    required TerminalCellPosition origin,
  }) {
    return const TerminalSearchResult.notFound();
  }

  @override
  String selectionText(TerminalSelection selection) {
    return terminalSelectedText(currentSnapshot, selection);
  }

  @override
  TerminalCommandBlock? commandBlockAt(TerminalCellPosition position) {
    final selection = terminalCommandBlockAt(currentSnapshot, position);
    return selection == null
        ? null
        : TerminalCommandBlock(selection: selection);
  }

  @override
  TerminalPromptClickMove? promptClickMove(TerminalCellPosition position) =>
      null;

  @override
  void clear() {}

  @override
  void reset() {}

  @override
  List<TerminalConnectionEvent> drainConnectionEvents() {
    final drained = List<TerminalConnectionEvent>.of(events);
    events.clear();
    return drained;
  }

  @override
  bool poll() {
    final didChange = changed;
    changed = false;
    return didChange;
  }

  @override
  void dispose() {}
}

class _BackpressuredTerminalDriver extends _ExitingTerminalDriver {
  @override
  bool sendInput(String data) => false;
}

TerminalConnectionEvent _moshScreenCommittedEvent(int stateNum) {
  return TerminalConnectionEvent(
    kind: TerminalConnectionEventKind.moshScreenCommitted,
    message: 'screen state $stateNum committed',
    stateNum: stateNum,
  );
}

TerminalSnapshot _snapshotWithCursor({
  required int column,
  required int row,
  int columns = 80,
  int rows = 24,
  Map<(int, int), String> textCells = const {},
}) {
  final cells = List<TerminalCell>.filled(
    columns * rows,
    const TerminalCell.empty(),
    growable: false,
  );
  for (final entry in textCells.entries) {
    final (cellRow, cellColumn) = entry.key;
    cells[cellRow * columns + cellColumn] = TerminalCell(
      text: entry.value,
      foreground: terminalDefaultForeground,
      background: terminalDefaultBackground,
      flags: 0,
    );
  }
  return TerminalSnapshot(
    columns: columns,
    rows: rows,
    cells: cells,
    cursor: TerminalCursor(
      column: column,
      row: row,
      visible: true,
      shape: TerminalCursorShape.block,
      color: terminalDefaultCursor,
      blinking: false,
    ),
    keyboardMode: const TerminalKeyboardMode(),
    inputEchoEnabled: true,
  );
}

Future<void> _sendNewTabShortcut(WidgetTester tester) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _sendCloseTabShortcut(WidgetTester tester) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

Future<void> _sendQuickConnectShortcut(WidgetTester tester) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _sendPreviousTabShortcut(
  WidgetTester tester, {
  LogicalKeyboardKey logicalKey = LogicalKeyboardKey.bracketLeft,
}) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(
    logicalKey,
    platform: logicalKey == LogicalKeyboardKey.braceLeft ? 'macos' : null,
    physicalKey: logicalKey == LogicalKeyboardKey.braceLeft
        ? PhysicalKeyboardKey.bracketLeft
        : null,
  );
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _sendNextTabShortcut(
  WidgetTester tester, {
  LogicalKeyboardKey logicalKey = LogicalKeyboardKey.bracketRight,
}) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(
    logicalKey,
    platform: logicalKey == LogicalKeyboardKey.braceRight ? 'macos' : null,
    physicalKey: logicalKey == LogicalKeyboardKey.braceRight
        ? PhysicalKeyboardKey.bracketRight
        : null,
  );
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

Future<void> _sendSelectTabShortcut(
  WidgetTester tester,
  LogicalKeyboardKey digit,
) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyEvent(digit);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

Future<void> _sendShowSftpShortcut(WidgetTester tester) async {
  final modifier = await _pressCommandModifier(tester);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _switchToMultiWorkspace(WidgetTester tester) async {
  final previous = workspacePageEnabled;
  addTearDown(() => setWorkspacePageEnabled(previous));
  setWorkspacePageEnabled(true);
  await tester.pump();
  await tester.tap(find.text('Default').first);
  await tester.pump();
}

Future<void> _switchToSingleWorkspace(WidgetTester tester) async {
  final previous = workspacePageEnabled;
  addTearDown(() => setWorkspacePageEnabled(previous));
  setWorkspacePageEnabled(false);
  await tester.pump();
}

Future<LogicalKeyboardKey> _pressCommandModifier(WidgetTester tester) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  return modifier;
}

Future<void> _openLocalTerminal(WidgetTester tester) async {
  final toolbarButton = find.byTooltip('New tab');
  if (toolbarButton.evaluate().isNotEmpty) {
    await tester.tap(toolbarButton.last);
  } else {
    await tester.tap(find.byTooltip('Quick Connect'));
    await tester.pump(const Duration(milliseconds: 200));
    final shellButtons = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(Tooltip),
    );
    await tester.tap(shellButtons.first);
  }
  await tester.pump(const Duration(milliseconds: 200));
}

Finder _terminalTopTabs() {
  return find.byWidgetPredicate(
    (widget) =>
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('terminal-top-tab:'),
  );
}

Future<void> _openTraditionalLocalTerminal(WidgetTester tester) async {
  await tester.tap(find.text('Terminal'));
  await tester.pump();
}

Future<void> _doubleClickWithMouse(WidgetTester tester, Offset position) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: position);
  await mouse.down(position);
  await mouse.up();
  await tester.pump(const Duration(milliseconds: 50));
  await mouse.down(position);
  await mouse.up();
  await tester.pump(const Duration(milliseconds: 350));
  await mouse.removePointer();
}

TerminalPainter _terminalPainter(WidgetTester tester) {
  final customPaint = tester.widget<CustomPaint>(_terminalPaintFinder());

  return customPaint.painter! as TerminalPainter;
}

Finder _terminalPaintFinder() {
  return find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is TerminalPainter,
  );
}
