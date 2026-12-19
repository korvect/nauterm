import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nauterm/ai/ai_capabilities.dart';
import 'package:nauterm/ai/ai_config.dart';
import 'package:nauterm/ai/ai_conversation.dart';
import 'package:nauterm/ai/ai_terminal_menu.dart';
import 'package:nauterm/ai/ai_terminal_runner.dart';
import 'package:nauterm/ai/ai_terminal_strip.dart';
import 'package:nauterm/app/nauterm_app.dart';
import 'package:nauterm/terminal/terminal_config.dart';
import 'package:nauterm/terminal/terminal_controller.dart';
import 'package:nauterm/terminal/terminal_driver.dart';
import 'package:nauterm/terminal/terminal_theme.dart';
import 'package:nauterm/ui/nauterm_context_menu.dart';
import 'package:nauterm/ui/terminal_orb.dart';

void main() {
  late AiConversationController chat;
  late TerminalController terminal;

  setUp(() {
    chat = AiConversationController();
    terminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
    );
    addTearDown(() {
      if (!terminal.isDisposed) terminal.dispose();
    });
    addTearDown(chat.dispose);
  });

  Finder dot(int i) => find.byKey(ValueKey('ai-dot-t$i'));
  Finder detach(int i) => find.byKey(ValueKey('ai-detach-t$i'));
  final toggle = find.byKey(const ValueKey('ai-attached-toggle'));

  Widget panel({bool locked = false, double width = 300}) => MaterialApp(
    home: Material(
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: ListenableBuilder(
            listenable: chat,
            builder: (_, _) => AiTerminalStrip(
              terminals: chat.attachedTerminals.toList(),
              foreground: Colors.black,
              muted: Colors.grey,
              menuFor: (target) => AiTerminalMenu(chat, target),
              onRemove: locked ? null : chat.toggleTerminal,
            ),
          ),
        ),
      ),
    ),
  );

  void attach(int count) {
    for (var i = 1; i <= count; i++) {
      chat.toggleTerminal(AiTerminalBinding('t$i', 'server $i', terminal));
    }
  }

  testWidgets(
    'first open links the current terminal and reopening respects removal',
    (tester) async {
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      await tester.tap(find.text('Terminal'));
      await tester.pump();
      await tester.tap(find.byTooltip('Show AI Assistant'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      final strip = find.byType(AiTerminalStrip);
      final initial = tester.widget<AiTerminalStrip>(strip);
      final target = initial.terminals.single;
      expect(
        initial.menuFor(target).chat.includesRecentOutput(target.id),
        isTrue,
      );
      await tester.tap(find.byTooltip('Select terminals'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      final pickerOrb = find.descendant(
        of: find.byType(NautermDropdownItemContent),
        matching: find.byType(TerminalOrb),
      );
      final pickerId = tester.widget<TerminalOrb>(pickerOrb).id;
      expect(
        tester
            .widget<NautermDropdownItemContent>(
              find.byType(NautermDropdownItemContent),
            )
            .selected,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      final composer = find.byKey(
        const ValueKey('ai-assistant-composer-surface'),
      );
      expect(
        tester.getBottomLeft(strip).dy,
        lessThan(tester.getTopLeft(find.text('Start a conversation')).dy),
      );
      expect(
        find.descendant(
          of: composer,
          matching: find.textContaining(RegExp(r' · t[0-9]+')),
        ),
        findsNothing,
      );
      final terminalId = tester
          .widget<AiTerminalStrip>(strip)
          .terminals
          .single
          .id;
      expect(pickerId, terminalId);
      await tester.tap(find.byKey(ValueKey('ai-dot-$terminalId')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.tap(find.byTooltip('Remove terminal from chat'));
      await tester.pump();
      expect(strip, findsNothing);
      expect(find.byTooltip('Select terminals'), findsOneWidget);
      await tester.tap(find.byTooltip('Hide AI Assistant'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show AI Assistant'));
      await tester.pumpAndSettle();
      expect(strip, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'workspace chats keep legacy history metadata without relinking a host',
    () {
      final legacy = chat.toEntry(scope: 'terminal', hostUuid: 'original-host');
      expect(chat.load(legacy), isTrue);
      final binding = AiTerminalBinding('t1', 'host', terminal);
      chat.initializeTerminal(binding, terminal, includeRecentOutput: true);
      expect(chat.attachedTerminals, isEmpty);
      final saved = chat.toEntry(scope: 'workspace');
      expect(saved.scope, 'terminal');
      expect(saved.hostUuid, 'original-host');
      chat.clear();
      final fresh = chat.toEntry(scope: 'workspace');
      expect(fresh.scope, 'workspace');
      expect(fresh.hostUuid, isNull);
    },
  );

  test('initial link and recent output are scoped to the new conversation', () {
    final first = AiTerminalBinding('t1', 'host', terminal);
    final next = AiTerminalBinding('t2', 'host', terminal);
    chat.initializeTerminal(first, terminal, includeRecentOutput: false);
    expect(chat.attachedTerminals.single.id, 't1');
    expect(chat.includesRecentOutput('t1'), isFalse);
    chat.setRecentOutput('t1', true);
    chat.initializeTerminal(next, terminal, includeRecentOutput: false);
    expect(chat.attachedTerminals.single.id, 't1');
    expect(chat.includesRecentOutput('t1'), isTrue);
    chat.toggleTerminal(first);
    chat.initializeTerminal(next, terminal, includeRecentOutput: true);
    expect(chat.attachedTerminals, isEmpty);
    expect(chat.usesCurrentTerminal, isFalse);
    chat.clear();
    chat.initializeTerminal(next, terminal, includeRecentOutput: true);
    expect(chat.attachedTerminals.single.id, 't2');
    expect(chat.includesRecentOutput('t2'), isTrue);
    final entry = chat.toEntry(scope: 'terminal');
    expect(chat.load(entry), isTrue);
    chat.initializeTerminal(first, terminal, includeRecentOutput: true);
    expect(chat.attachedTerminals, isEmpty);
  });

  testWidgets(
    'command and batch labels distinguish terminals with the same name',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Align(
            child: SizedBox(
              width: 132,
              child: Column(
                children: [
                  TerminalOrbLabel(
                    id: 't1',
                    prefix: 'Command',
                    label: 'same-server-with-a-long-name · t1',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  TerminalOrbLabel(
                    id: 't2',
                    label: 'same-server-with-a-long-name · t2',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final markers = tester.widgetList<TerminalOrb>(find.byType(TerminalOrb));
      expect(markers.map((marker) => marker.id), ['t1', 't2']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AI menus use the terminal palette in the toolbar and floating chat',
    (tester) async {
      final previous = currentNautermRuntimeSettings();
      addTearDown(() => applyNautermRuntimeSettings(previous));
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      await tester.tap(find.text('Terminal'));
      await tester.pump();
      terminalThemeId = 'custom';
      terminalCustomTheme = nysaDarkTerminalTheme;
      terminalFollowAppTheme = false;
      terminalConfigNotifier.value++;
      await tester.pumpAndSettle();

      Future<void> checkMenu(Finder trigger, {bool secondary = false}) async {
        if (secondary) {
          await tester.tap(trigger, buttons: kSecondaryMouseButton);
        } else {
          await tester.tap(trigger);
        }
        await tester.pumpAndSettle();
        final style = tester
            .widget<NautermDropdownSurface>(find.byType(NautermDropdownSurface))
            .style;
        final colors = nysaDarkTerminalTheme.primary;
        expect(
          style?.background,
          Color.lerp(colors.background, colors.foreground, .035),
        );
        expect(style?.foreground, colors.foreground);
        expect(style?.accent, colors.accent);
        expect(
          style?.hoverBackground,
          Color.lerp(colors.background, colors.foreground, .075),
        );
        expect(
          style?.border,
          Color.lerp(colors.background, colors.foreground, .13),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      await checkMenu(find.byType(TerminalOrb), secondary: true);
      await tester.tap(find.byTooltip('Show AI Assistant'));
      await tester.pumpAndSettle();
      await checkMenu(find.byTooltip('Select terminals'));
      await tester.tap(find.byKey(const ValueKey('ai.action.floatPanel')));
      await tester.pumpAndSettle();
      await checkMenu(find.byTooltip(RegExp(r'^Tool Permissions')));
      await checkMenu(find.byTooltip('Select terminals'));
      final strip = tester.widget<AiTerminalStrip>(
        find.byType(AiTerminalStrip),
      );
      final id = strip.terminals.single.id;
      final dot = find.byKey(ValueKey('ai-dot-$id'));
      await checkMenu(dot, secondary: true);
      await tester.tap(dot);
      await tester.pumpAndSettle();
      await checkMenu(find.byKey(ValueKey('ai-attached-$id')), secondary: true);
      await tester.tap(find.byKey(const ValueKey('ai.action.dockPanel')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('title and terminal submenu operate on the same chat target', (
    tester,
  ) async {
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await tester.tap(find.text('Terminal'));
    await tester.pump();
    final defaults = aiAssistantConfig;
    addTearDown(() => setAiAssistantConfig(defaults));
    setAiAssistantConfig(defaults.copyWith(includeRecentTerminalOutput: false));
    final orb = find.byType(TerminalOrb);
    expect(orb, findsOneWidget);
    final id = tester.widget<TerminalOrb>(orb).id;
    await tester.tap(orb, buttons: kSecondaryMouseButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Connect to chat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final strip = find.byType(AiTerminalStrip);
    final initial = tester.widget<AiTerminalStrip>(strip);
    expect(initial.terminals.single.id, id);
    expect(
      initial.menuFor(initial.terminals.single).chat.includesRecentOutput(id),
      isFalse,
    );
    expect(
      tester.getCenter(find.byTooltip('Select terminals')).dy,
      lessThan(tester.getTopLeft(find.text('Start a conversation')).dy),
    );
    await tester.tap(
      find.byKey(const ValueKey('terminal-renderer-region')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.text('AI Assistant').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.text('Recent output'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(
      find.byKey(ValueKey('ai-dot-$id')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Recent output'), findsOneWidget);
    await tester.tap(find.text('Connect to chat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(strip, findsNothing);
    expect(orb, findsOneWidget);
  });

  test('terminal colors extend the first twelve without cycling', () {
    final colors = [for (var id = 1; id <= 48; id++) terminalOrbColor('t$id')];
    expect(colors.first, const Color(0xff639ad6));
    expect(colors.toSet(), hasLength(colors.length));
  });

  testWidgets(
    'dots and pills share the recent output checkmark and keep left click for expansion',
    (tester) async {
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await mouse.addPointer();
      addTearDown(mouse.removePointer);

      Future<void> rightClick(Finder item) async {
        final center = tester.getCenter(item);
        await mouse.moveTo(center);
        await tester.pumpAndSettle();
        await mouse.down(center);
        await mouse.up();
        await tester.pumpAndSettle();
      }

      attach(2);
      await tester.pumpWidget(panel());
      await tester.tap(dot(1));
      await tester.pumpAndSettle();
      await rightClick(find.text('server 1'));
      await tester.tap(find.text('Recent output'));
      await tester.pumpAndSettle();
      expect(chat.includesRecentOutput('t1'), isTrue);
      expect(chat.includesRecentOutput('t2'), isFalse);
      expect(chat.messages, isEmpty);
      expect(chat.pendingAttachments, isEmpty);
      await tester.tap(find.text('server 1'));
      await tester.pumpAndSettle();
      expect(find.text('server 1'), findsNothing);
      await rightClick(dot(1));
      await tester.tap(find.text('Recent output'));
      await tester.pumpAndSettle();
      expect(chat.includesRecentOutput('t1'), isFalse);
      expect(chat.attachedTerminals, hasLength(2));
      expect(detach(1), findsNothing);
    },
  );

  testWidgets(
    'hover magnifies a dot and its neighbors without shifting centers',
    (tester) async {
      attach(4);
      await tester.pumpWidget(panel());
      final centers = [for (var i = 1; i <= 4; i++) tester.getCenter(dot(i))];
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      await mouse.moveTo(centers[1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(
        [for (var i = 1; i <= 4; i++) tester.getSize(dot(i)).width],
        [17, 20, 17, 14],
      );
      expect([for (var i = 1; i <= 4; i++) tester.getCenter(dot(i))], centers);
      expect(find.byTooltip('server 2 · t2\nConnected'), findsOneWidget);
    },
  );

  testWidgets(
    'only one pill opens and removal preserves the terminal session',
    (tester) async {
      await tester.pumpWidget(panel());
      expect(tester.getSize(find.byType(AiTerminalStrip)).height, 0);
      attach(2);
      await tester.pump();
      await tester.tap(dot(1));
      await tester.pumpAndSettle();
      expect(find.text('server 1'), findsOneWidget);
      await tester.tap(dot(2));
      await tester.pumpAndSettle();
      expect(detach(1), findsNothing);
      expect(find.text('server 2'), findsOneWidget);
      await tester.pumpWidget(panel(locked: true));
      await tester.tap(detach(2));
      await tester.pumpAndSettle();
      expect(chat.attachedTerminals, hasLength(2));
      await tester.pumpWidget(panel());
      await tester.tap(detach(2));
      await tester.pumpAndSettle();
      expect(chat.attachedTerminals.single.id, 't1');
      expect(terminal.isDisposed, isFalse);
    },
  );

  testWidgets('closing the last terminal removes the strip even when locked', (
    tester,
  ) async {
    attach(1);
    chat.composerDraft = 'keep my draft';
    await tester.pumpWidget(panel(locked: true));
    await tester.tap(dot(1));
    await tester.pumpAndSettle();
    terminal.dispose();
    await tester.pumpAndSettle();
    expect(dot(1), findsNothing);
    expect(tester.getSize(find.byType(AiTerminalStrip)).height, 0);
    expect(chat.attachedTerminals, isEmpty);
    expect(chat.composerDraft, 'keep my draft');
    expect(chat.usesCurrentTerminal, isFalse);
    chat.clear();
    expect(chat.usesCurrentTerminal, isTrue);
  });

  testWidgets(
    'a disconnected pane stays linked but earlier requests stay invalid after reconnect',
    (tester) async {
      final pane = _ReconnectingTerminal();
      addTearDown(pane.dispose);
      chat.toggleTerminal(AiTerminalBinding('t1', 'server', pane));
      final original = chat.attachedTerminals.single;
      await tester.pumpWidget(panel());
      Color? color() =>
          (tester.widget<AnimatedContainer>(dot(1)).decoration as BoxDecoration)
              .color;
      final online = color();
      pane.disconnect();
      await tester.pumpAndSettle();
      expect(find.byTooltip('server · t1\nUnavailable'), findsOneWidget);
      expect(color(), Colors.grey.withValues(alpha: .18));
      expect(chat.attachedTerminals.single.controller, isNull);
      expect(chat.usesCurrentTerminal, isFalse);
      pane.reconnect();
      await tester.pumpAndSettle();
      expect(find.byTooltip('server · t1\nConnected'), findsOneWidget);
      expect(color(), online);
      expect(original.controller, isNull);
      expect(chat.attachedTerminals.single.controller, same(pane));
    },
  );

  test('commands and interrupts cannot cross an in-place reconnect', () async {
    final input = <String>[];
    final pane = _ReconnectingTerminal(onInput: input.add);
    addTearDown(pane.dispose);
    final runner = AiTerminalCommandRunner();
    final pending = runner.run(controller: pane, command: 'pwd');
    pane.reconnect();
    expect(runner.cancel(pane), isFalse);
    await expectLater(pending, throwsStateError);
    expect(input, isEmpty);
    expect(runner.isBusy(pane), isFalse);
  });

  testWidgets(
    'terminal bar controls stay on the first row and the arrow stays put',
    (tester) async {
      attach(18);
      final picker = GlobalKey();
      for (final width in [240.0, 348.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: AiTerminalBar(
                    pickerKey: picker,
                    color: Colors.blue,
                    onSelect: () {},
                    strip: AiTerminalStrip(
                      terminals: chat.attachedTerminals.toList(),
                      foreground: Colors.black,
                      muted: Colors.grey,
                      onRemove: chat.toggleTerminal,
                      menuFor: (t) => AiTerminalMenu(chat, t),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final arrow = find.descendant(
          of: toggle,
          matching: find.byType(AnimatedRotation),
        );
        final position = tester.getCenter(arrow);
        final first = tester.getCenter(dot(1));
        expect(position.dy, first.dy);
        expect(tester.getCenter(find.byKey(picker)).dy, first.dy);
        expect(first.dx, 6 + 13);
        final pickerCenter = tester.getCenter(find.byKey(picker));
        expect(pickerCenter.dx, width - 8 - 13);
        expect(position.dx, pickerCenter.dx - 26 - 13);
        final button = tester.widget<IconButton>(
          find.descendant(of: toggle, matching: find.byType(IconButton)),
        );
        final overlay = button.style!.overlayColor!;
        expect(overlay.resolve({WidgetState.hovered}), Colors.transparent);
        expect(overlay.resolve({WidgetState.pressed}), Colors.transparent);
        expect(
          overlay.resolve({WidgetState.focused}),
          isNot(Colors.transparent),
        );
        expect(button.style!.splashFactory, NoSplash.splashFactory);
        final firstCount = width == 240 ? 5 : 9;
        expect(find.text(width == 240 ? '+13' : '+9'), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.getCenter(arrow), position);
        expect(tester.getCenter(dot(1)), first);
        expect(tester.widget<AnimatedRotation>(arrow).turns, .5);
        expect(
          tester.getCenter(dot(firstCount + 1)),
          first + const Offset(0, 30),
        );
        if (width == 240) {
          expect(tester.getCenter(dot(13)), first + const Offset(7 * 26, 30));
          expect(tester.getCenter(dot(14)), first + const Offset(0, 60));
        }
        expect(tester.getCenter(find.byKey(picker)).dy, first.dy);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.getCenter(arrow), position);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('a single pill on a narrow panel needs no overflow button', (
    tester,
  ) async {
    attach(1);
    await tester.pumpWidget(panel(width: 160));
    await tester.tap(dot(1));
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    expect(detach(1).hitTestable(), findsOneWidget);
  });

  testWidgets(
    'multi-row pills expand in place even when switching between displaced dots',
    (tester) async {
      attach(30);
      await tester.pumpWidget(panel());
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final top = tester.getCenter(dot(1));
      for (final index in [8, 14, 25]) {
        final before = tester.getCenter(dot(index));
        await tester.tap(dot(index));
        await tester.pumpAndSettle();
        expect(tester.getCenter(dot(index)).dy, before.dy);
        expect(tester.getCenter(detach(index)), before);
        expect(tester.getCenter(dot(1)), top);
        expect(detach(index).hitTestable(), findsOneWidget);
      }
      await tester.tap(dot(25));
      await tester.pumpAndSettle();
      expect(tester.getCenter(dot(8)).dy, top.dy);
      expect(tester.getCenter(dot(9)).dx, top.dx);
    },
  );

  testWidgets(
    'overflow expands up to three rows and keeps an open end pill visible',
    (tester) async {
      attach(30);
      await tester.pumpWidget(panel());
      expect(find.text('+22'), findsOneWidget);
      expect(tester.getSize(find.byType(AiTerminalStrip)).height, 30);
      await tester.tap(dot(8));
      await tester.pumpAndSettle();
      expect(detach(8), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(AiTerminalStrip)).height, 90);
      await tester.tap(dot(8));
      await tester.pumpAndSettle();
      await tester.tap(dot(24));
      await tester.pumpAndSettle();
      expect(detach(24).hitTestable(), findsOneWidget);
      final first = tester.getCenter(dot(1));
      final control = tester.getCenter(toggle);
      await tester.ensureVisible(dot(30));
      await tester.pumpAndSettle();
      expect(tester.getCenter(dot(1)), first);
      expect(tester.getCenter(toggle), control);
      await tester.tap(dot(30));
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(detach(30).hitTestable(), findsOneWidget);
      await tester.tap(detach(30));
      await tester.pumpAndSettle();
      expect(find.text('+21'), findsOneWidget);
      expect(dot(1), findsOneWidget);
    },
  );
}

class _ReconnectingTerminal extends TerminalController {
  _ReconnectingTerminal({super.onInput})
    : super(
        shellPath: '/bin/sh',
        driver: MemoryTerminalDriver(columns: 80, rows: 24),
      );

  bool _online = true;
  int _generation = 0;

  @override
  int get connectionGeneration => _generation;

  @override
  TerminalConnectionStatus get connectionStatus => TerminalConnectionStatus(
    phase: _online
        ? TerminalConnectionPhase.connected
        : TerminalConnectionPhase.failed,
  );

  void disconnect() {
    _online = false;
    notifyListeners();
  }

  void reconnect() {
    _generation++;
    _online = true;
    notifyListeners();
  }
}
