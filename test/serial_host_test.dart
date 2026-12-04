import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/app/nauterm_app.dart';
import 'package:nauterm/data/nauterm_data_store.dart';
import 'package:nauterm/data/serial_connection_config.dart';
import 'package:nauterm/workspace/workspace_state_store.dart';

void main() {
  test(
    'serial configuration preserves future settings and applies defaults',
    () {
      final host = HostEntry.fromJson({
        'name': 'Console',
        'type': 'serial',
        'serial_port': 'COM3',
        'serial_baud_rate': 9600,
        'config': {
          'serial': {'future_option': true},
          'ssh': {'compatibility_mode': true},
        },
      });
      final serial = host.serialConnectionConfig!;
      expect(serial.dataBits, 8);
      expect(serial.stopBits, 1);
      expect(serial.parity, SerialParity.none);
      expect(serial.flowControl, SerialFlowControl.none);
      expect(serial.encoding, 'UTF-8');
      final updated = const SerialConnectionConfig(
        serialPort: 'COM3',
        baudRate: 115200,
        dataBits: 7,
        parity: SerialParity.odd,
        stopBits: 2,
        flowControl: SerialFlowControl.xonXoff,
        encoding: 'GBK',
      ).mergeHostConfig(host.config);
      expect(updated['ssh'], {'compatibility_mode': true});
      expect(updated['serial'], {
        'future_option': true,
        'data_bits': 7,
        'parity': 'odd',
        'stop_bits': 2,
        'flow_control': 'xon_xoff',
        'encoding': 'GBK',
      });
      expect(host.withPlatform(os: 'test').config, host.config);
      expect(HostEntry.fromJson(host.toJson()).serialPort, 'COM3');
    },
  );

  test('serial host persists through the FFI database and restart', () {
    final directory = Directory.systemTemp.createTempSync(
      'nauterm_serial_host_test_',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/nauterm.sqlite';
    var store = NautermDataStore.openPath(path);
    final id = store.saveHost(
      const HostEntry(
        name: 'Console',
        type: NautermHostType.serial,
        serialPort: '/dev/cu.saved-console',
        serialBaudRate: 19200,
        config: {
          'serial': {
            'data_bits': 7,
            'parity': 'even',
            'stop_bits': 2,
            'flow_control': 'hardware',
            'encoding': 'GBK',
          },
          'future': true,
        },
      ),
    );
    store.dispose();
    store = NautermDataStore.openPath(path);
    addTearDown(store.dispose);
    final saved = store.getHost(id)!;
    final config = saved.serialConnectionConfig!;
    expect(config.serialPort, '/dev/cu.saved-console');
    expect(config.baudRate, 19200);
    expect(config.framingLabel, '7E2');
    expect(config.flowControl, SerialFlowControl.rtsCts);
    expect(config.encoding, 'GBK');
    expect(saved.config['future'], true);
    expect(store.listHosts().single.serialConnectionConfig!.baudRate, 19200);
    expect(
      store.saveHost(
        HostEntry.fromJson({
          ...saved.toJson(),
          'config': config.mergeHostConfig(saved.config),
        }),
      ),
      id,
    );
    final updated = store.getHost(id)!;
    expect((updated.config['serial'] as Map)['flow_control'], 'rts_cts');
    expect(
      updated.serialConnectionConfig!.flowControl,
      SerialFlowControl.rtsCts,
    );
    store.deleteHost(id);
    expect(store.listHosts(), isEmpty);
  });

  test('legacy software flow control reads as XON/XOFF', () {
    final options = SerialConnectionConfig.fromHostConfig(
      serialPort: 'COM3',
      baudRate: 9600,
      config: const {
        'serial': {'flow_control': 'software'},
      },
    );
    expect(options.flowControl, SerialFlowControl.xonXoff);
  });

  test('saved serial workspace targets round trip as host references', () {
    const target = WorkspaceTerminalTargetSnapshot(
      protocol: WorkspaceTerminalProtocol.serial,
      hostUuid: 'saved-serial-host',
    );
    final restored = WorkspaceTerminalTargetSnapshot.fromJson(target.toJson());
    expect(restored.protocol, WorkspaceTerminalProtocol.serial);
    expect(restored.hostUuid, 'saved-serial-host');
    expect(restored.shellPath, isNull);
  });

  testWidgets('Serial opens a connection page and connects in the same tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 570);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
    await tester.tap(find.text('Serial'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    const headerKey = ValueKey('connection-page-header');
    const footerKey = ValueKey('connection-page-footer');
    final header = find.byKey(headerKey);
    final footer = find.byKey(footerKey);
    final form = find.byKey(const ValueKey('serial-connection-scrollable'));
    final advanced = find.byKey(const ValueKey('serial-connection-advanced'));
    final advancedBody = find.byKey(
      const ValueKey('serial-connection-advanced-body'),
    );
    final connect = find.widgetWithText(InkWell, 'Connect');
    expect(form, findsOneWidget);
    expect(tester.widget<InkWell>(connect).onTap, isNull);

    Finder select(String name) => find
        .ancestor(
          of: find.descendant(
            of: form,
            matching: find.byKey(ValueKey('workspace-select-suffix:$name')),
          ),
          matching: find.byType(InputDecorator),
        )
        .first;
    expect(tester.getSize(select('Serial Port')).height, 40);
    expect(tester.getSize(select('Baud Rate')).height, 40);
    final baud = tester.getRect(select('Baud Rate'));
    expect(
      baud.top - tester.getRect(select('Serial Port')).bottom,
      greaterThanOrEqualTo(20),
    );
    expect(tester.getRect(advanced).top - baud.bottom, 20);
    await tester.enterText(
      find.descendant(
        of: select('Serial Port'),
        matching: find.byType(TextField),
      ),
      '/dev/nauterm-missing-serial-test',
    );
    await tester.pump();
    expect(tester.widget<InkWell>(connect).onTap, isNotNull);

    final headerRect = tester.getRect(header);
    expect(tester.getSize(advancedBody).height, 0);
    await tester.tap(advanced);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final openingHeight = tester.getSize(advancedBody).height;
    await tester.pump(const Duration(milliseconds: 90));
    final expandedHeight = tester.getSize(advancedBody).height;
    expect(openingHeight, inExclusiveRange(0, expandedHeight));
    expect(tester.getSize(select('Encoding')).height, 40);
    final expandedButton = tester.widget<InkWell>(advanced);
    expect(expandedButton.hoverColor, Colors.transparent);
    expect(expandedButton.highlightColor, Colors.transparent);
    expect(expandedButton.splashFactory, NoSplash.splashFactory);
    await tester.tap(advanced);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(
      tester.getSize(advancedBody).height,
      inExclusiveRange(0, expandedHeight),
    );
    expect(select('Encoding').hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(advancedBody).height, 0);
    expect(tester.widget<InkWell>(advanced).hoverColor, isNull);
    await tester.tap(advanced);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    final footerRect = tester.getRect(footer);
    await tester.drag(form, const Offset(0, -250));
    await tester.pump();
    await tester.tap(find.text('Even'));
    await tester.pump();
    expect(tester.getRect(header), headerRect);
    expect(tester.getRect(footer), footerRect);

    await tester.tap(connect);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(form, findsNothing);
    expect(find.text('Copy logs'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'host types keep General fixed and retain serial encoding and framing',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      await tester.tap(find.text('New host'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final type = find.byKey(const ValueKey('workspace-select-focus:Type'));
      final generalTop = tester.getTopLeft(find.text('General')).dy;
      final typeTop = tester.getTopLeft(type).dy;
      final scrollable = find
          .descendant(
            of: find.byKey(const ValueKey('workspace-editor-scroll-view')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      Future<void> selectType(String label) async {
        await tester.ensureVisible(type);
        await tester.tap(type);
        await tester.pump();
        final menu = find.byKey(const ValueKey('workspace-select-menu:Type'));
        await tester.tap(find.descendant(of: menu, matching: find.text(label)));
        await tester.pump();
        position.jumpTo(0);
        await tester.pump(const Duration(milliseconds: 1));
        expect(
          tester.getTopLeft(find.text('General')).dy,
          closeTo(generalTop, 0.01),
        );
        expect(tester.getTopLeft(type).dy, closeTo(typeTop, 0.01));
      }

      await selectType('Local');
      await selectType('Serial');
      final serialPort = find
          .ancestor(
            of: find.text('Serial Port'),
            matching: find.byType(InputDecorator),
          )
          .first;
      position.jumpTo(0);
      await tester.pump();
      await tester.ensureVisible(serialPort);
      await tester.pump();
      expect(serialPort, findsOneWidget);
      expect(find.byKey(const ValueKey('protocol-port:SSH')), findsNothing);
      expect(find.text('Data Bits'), findsOneWidget);
      expect(find.text('Flow Control'), findsOneWidget);
      Rect fieldRect(String label) => tester.getRect(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byType(InputDecorator),
            )
            .first,
      );
      final baudRect = fieldRect('Baud Rate');
      final encoding = find.byKey(
        const ValueKey('workspace-select-focus:Encoding'),
      );
      final encodingRect = fieldRect('Encoding');
      expect(encodingRect.left, baudRect.left);
      expect(encodingRect.width, baudRect.width);
      expect(encodingRect.top, greaterThan(baudRect.bottom));
      Finder segment(String label) =>
          find.byKey(ValueKey('serial-option:$label'));
      var previousBottom = encodingRect.bottom;
      for (final label in [
        'Data Bits',
        'Stop Bits',
        'Flow Control',
        'Parity',
      ]) {
        final rect = tester.getRect(segment(label));
        expect(rect.left, baudRect.left);
        expect(rect.width, baudRect.width);
        expect(rect.top, greaterThan(previousBottom));
        previousBottom = rect.bottom;

        final options = find.descendant(
          of: segment(label),
          matching: find.byType(AnimatedDefaultTextStyle),
        );
        expect(options, findsWidgets);
        for (final option in tester.widgetList<AnimatedDefaultTextStyle>(
          options,
        )) {
          expect(option.style.fontWeight, FontWeight.w400);
        }
      }
      expect(tester.getRect(serialPort).left, baudRect.left);
      expect(
        find.descendant(
          of: serialPort,
          matching: find.byIcon(Icons.usb_rounded),
        ),
        findsNothing,
      );

      final portField = find
          .descendant(of: serialPort, matching: find.byType(TextField))
          .first;
      await tester.ensureVisible(encoding);
      await tester.tap(encoding);
      await tester.pump();
      final encodingMenu = find.byKey(
        const ValueKey('workspace-select-menu:Encoding'),
      );
      await tester.tap(
        find.descendant(of: encodingMenu, matching: find.text('GBK')),
      );
      await tester.pump();
      final softwareFlow = find.widgetWithText(InkWell, 'XON/XOFF');
      await Scrollable.ensureVisible(
        tester.element(softwareFlow),
        alignment: 0.5,
      );
      await tester.pump();
      await tester.tap(softwareFlow);
      await tester.pump();
      position.jumpTo(0);
      await tester.pump();
      await tester.enterText(portField, '/dev/cu.entered-console');
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      position.jumpTo(0);
      await tester.pump();
      expect(
        tester.widget<TextField>(portField).controller!.text,
        '/dev/cu.entered-console',
      );
      await selectType('Remote');
      await selectType('Serial');
      expect(
        find.descendant(of: encoding, matching: find.text('GBK')),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(portField).controller!.text,
        '/dev/cu.entered-console',
      );
      expect(
        find.descendant(
          of: segment('Flow Control'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == 'XON/XOFF' &&
                widget.properties.selected == true,
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
