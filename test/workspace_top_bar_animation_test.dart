import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:nauterm/app/nauterm_app.dart';
import 'package:nauterm/app/nauterm_localizations.dart';
import 'package:nauterm/terminal/terminal_config.dart';
import 'package:nauterm/update/desktop_update.dart';
import 'package:nauterm/update/startup_update.dart';
import 'package:nauterm/workspace/nauterm_workspace.dart';

void main() {
  setUp(() async {
    setAppLanguage(AppLanguage.english);
    NautermLocalizations.current = await NautermLocalizations.load(
      const Locale('en'),
    );
    final previousSftp = sftpTabEnabled;
    final previousWorkspace = workspacePageEnabled;
    setSftpTabEnabled(true);
    setWorkspacePageEnabled(true);
    addTearDown(() {
      setSftpTabEnabled(previousSftp);
      setWorkspacePageEnabled(previousWorkspace);
    });
  });

  for (final label in ['Vaults', 'SFTP']) {
    testWidgets('$label reveals its full-width label without moving its icon', (
      tester,
    ) async {
      await _pumpApp(tester);
      final vaults = _tab('vaults');
      final sftp = _tab('sftp');
      if (label == 'SFTP') {
        await tester.tap(sftp);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
      final tab = label == 'Vaults' ? vaults : sftp;
      final other = label == 'Vaults' ? sftp : vaults;
      final icon = label == 'Vaults'
          ? Icons.security_rounded
          : Icons.folder_rounded;
      final text = find.descendant(of: tab, matching: find.text(label));
      final naturalTextWidth = tester.getSize(text).width;
      final expandedWidth = tester.getSize(tab).width;
      expect(expandedWidth, greaterThan(30));
      _expectStableContent(tester, tab, text, icon, naturalTextWidth);

      await tester.tap(other);
      await tester.pump();
      // The painted background must not jump to its collapsed width while
      // an unrelated layout box is still shrinking around it.
      expect(tester.getSize(tab).width, expandedWidth);
      var previousWidth = expandedWidth;
      for (final duration in [16, 54, 70, 140]) {
        await tester.pump(Duration(milliseconds: duration));
        final width = tester.getSize(tab).width;
        expect(width, lessThanOrEqualTo(previousWidth));
        expect(width, greaterThanOrEqualTo(30));
        _expectStableContent(tester, tab, text, icon, naturalTextWidth);
        previousWidth = width;
      }
      expect(tester.getSize(tab).width, 30);
      expect(
        tester.getRect(text).left,
        greaterThan(tester.getRect(_clip(tab)).right),
      );

      await tester.tap(tab);
      await tester.pump();
      expect(tester.getSize(tab).width, 30);
      await tester.pump(const Duration(milliseconds: 70));
      final expectedWidth =
          30 + (expandedWidth - 30) * Curves.easeOutExpo.transform(0.25);
      expect(tester.getSize(tab).width, closeTo(expectedWidth, 0.01));
      _expectStableContent(tester, tab, text, icon, naturalTextWidth);
      await tester.pump(const Duration(milliseconds: 210));
      expect(tester.getSize(tab).width, expandedWidth);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('background download completion only changes the top bar', (
    tester,
  ) async {
    final controller = NautermWorkspaceController();
    addTearDown(controller.dispose);
    await _pumpApp(tester, controller: controller);
    final release = DesktopUpdateRelease(
      version: '9.1.2',
      title: 'Test release',
      notes: 'Test release notes',
      releaseUri: Uri.https('example.com', '/releases/9.1.2'),
      asset: DesktopUpdateAsset(
        name: 'test.dmg',
        downloadUri: Uri.https('example.com', '/test.dmg'),
        size: 100,
        kind: DesktopUpdateAssetKind.macosDiskImage,
      ),
      checksumsUri: Uri.https('example.com', '/SHA256SUMS.txt'),
    );
    var installRequests = 0;
    void show(StartupUpdatePhase phase, {double? progress}) {
      controller.showUpdateNotice(
        StartupUpdateNotice(
          release: release,
          phase: phase,
          progress: progress,
          onUpdate: () => installRequests++,
          onSkip: () {},
          onReleaseDetails: () {},
        ),
      );
    }

    final button = find.byKey(const ValueKey('workspace-update-button'));
    expect(button, findsNothing);
    await tester.tap(find.text('Terminal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final assistant = find.widgetWithIcon(IconButton, LucideIcons.sparkles);
    final tools = find.widgetWithIcon(IconButton, LucideIcons.panelRight);
    final update = find.descendant(
      of: button,
      matching: find.byType(IconButton),
    );
    Size paintedSize(Finder control) => tester.getSize(
      find.descendant(of: control, matching: find.byType(Material)),
    );

    const surfaceSize = Size.square(30);
    expect(paintedSize(assistant), surfaceSize);
    expect(paintedSize(tools), surfaceSize);
    final hitArea = tester.getSize(assistant);
    expect(hitArea, tester.getSize(tools));

    show(StartupUpdatePhase.available);
    await tester.pump();
    expect(tester.getSize(update), hitArea);
    expect(paintedSize(update), surfaceSize);
    final glyph = find.descendant(
      of: button,
      matching: find.byIcon(LucideIcons.arrowDownToLine),
    );
    final iconSize = tester.getSize(find.byIcon(LucideIcons.sparkles));
    expect(tester.getSize(glyph), iconSize);

    final hoverState = {WidgetState.hovered};
    final pressedState = {WidgetState.hovered, WidgetState.pressed};
    final assistantStyle = tester.widget<IconButton>(assistant).style!;
    for (final finder in [tools, update]) {
      final style = tester.widget<IconButton>(finder).style!;
      expect(
        style.shape!.resolve(hoverState),
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(7)),
        ),
      );
      expect(style.splashFactory, InkRipple.splashFactory);
      expect(
        style.backgroundColor!.resolve(hoverState),
        assistantStyle.backgroundColor!.resolve(hoverState),
      );
      expect(
        style.overlayColor!.resolve(pressedState),
        assistantStyle.overlayColor!.resolve(pressedState),
      );
    }

    show(StartupUpdatePhase.downloading, progress: 0.42);
    await tester.pump();
    expect(tester.getSize(update), hitArea);
    expect(paintedSize(update), surfaceSize);
    expect(tester.getSize(glyph), iconSize);
    final ring = find.descendant(
      of: button,
      matching: find.byType(CircularProgressIndicator),
    );
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0.42);
    expect(tester.widget<CircularProgressIndicator>(ring).color!.a, 0);
    expect(find.text('Update Details'), findsNothing);

    await tester.pump(const Duration(milliseconds: 60));
    final middleWidth = tester.getSize(glyph).width;
    expect(middleWidth, inExclusiveRange(12, 18));
    final middleOpacity = tester
        .widget<CircularProgressIndicator>(ring)
        .color!
        .a;
    expect(middleOpacity, inExclusiveRange(0, 1));
    expect(paintedSize(update), surfaceSize);

    show(StartupUpdatePhase.downloading, progress: 0.57);
    await tester.pump();
    expect(tester.getSize(glyph).width, middleWidth);
    expect(tester.widget<CircularProgressIndicator>(ring).value, 0.57);
    expect(
      tester.widget<CircularProgressIndicator>(ring).color!.a,
      middleOpacity,
    );
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.getSize(glyph), const Size.square(12));
    expect(tester.widget<CircularProgressIndicator>(ring).color!.a, 1);
    expect(paintedSize(update), surfaceSize);

    show(StartupUpdatePhase.downloadFailed);
    await tester.pump();
    expect(
      find.descendant(
        of: button,
        matching: find.byIcon(LucideIcons.circleAlert),
      ),
      findsOneWidget,
    );
    expect(find.text('Update Details'), findsNothing);

    show(StartupUpdatePhase.ready);
    await tester.pump();
    expect(ring, findsNothing);
    expect(find.text('Update Details'), findsNothing);
    expect(installRequests, 0);

    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Update Details'), findsOneWidget);
    expect(installRequests, 0);
    await tester.tap(find.text('Open verified package'));
    await tester.pump();
    expect(installRequests, 1);
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('rapid tab switching retargets the current width and colors', (
    tester,
  ) async {
    await _pumpApp(tester);
    final vaults = _tab('vaults');
    final expandedWidth = tester.getSize(vaults).width;
    await tester.tap(_tab('sftp'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 35));
    final interruptedWidth = tester.getSize(vaults).width;
    final interruptedColor = _background(tester, vaults);
    expect(interruptedWidth, greaterThan(30));
    expect(interruptedWidth, lessThan(expandedWidth));

    await tester.tap(vaults);
    await tester.pump();
    expect(tester.getSize(vaults).width, closeTo(interruptedWidth, 0.01));
    expect(_background(tester, vaults), interruptedColor);
    await tester.pump(const Duration(milliseconds: 35));
    expect(tester.getSize(vaults).width, greaterThan(interruptedWidth));
    await tester.pump(const Duration(milliseconds: 245));
    expect(tester.getSize(vaults).width, expandedWidth);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('unrelated rebuilds do not restart tab width motion', (
    tester,
  ) async {
    await _pumpApp(tester);
    final vaults = _tab('vaults');
    await tester.tap(_tab('sftp'));
    await tester.pump();
    for (var frame = 0; frame < 8; frame++) {
      await tester.pumpWidget(NautermApp(onOpenSettings: () {}));
      await tester.pump(const Duration(milliseconds: 35));
    }
    expect(tester.getSize(vaults).width, 30);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reduced motion settles tab width and color immediately', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pumpApp(tester);
    final vaults = _tab('vaults');
    final initialWidth = tester.getSize(vaults).width;
    final initialColor = _background(tester, vaults);
    await tester.tap(_tab('sftp'));
    await tester.pump();
    expect(tester.getSize(vaults).width, 30);
    final collapsedColor = _background(tester, vaults);
    expect(collapsedColor, isNot(initialColor));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_background(tester, vaults), collapsedColor);
    await tester.tap(vaults);
    await tester.pump();
    expect(tester.getSize(vaults).width, initialWidth);
    expect(_background(tester, vaults), initialColor);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the right edge fades even without trailing controls', (
    tester,
  ) async {
    await _pumpApp(tester);
    final fade = find.byKey(const ValueKey('topbar-right-fade'));
    final assistant = find.byIcon(LucideIcons.sparkles);

    void expectFade() {
      final decoration =
          tester.widget<AnimatedContainer>(fade).decoration! as BoxDecoration;
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.first.a, 0);
      expect(gradient.colors.last.a, 1);
      expect(
        tester.getSize(fade).width * gradient.stops![1],
        closeTo(24, 0.01),
      );
    }

    expect(assistant, findsNothing);
    expectFade();
    await tester.tap(_tab('workspace'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(assistant, findsOneWidget);
    expectFade();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets(
    'terminal tabs retain their icon, title and close-button layout',
    (tester) async {
      await _pumpApp(tester);
      await tester.tap(find.text('Terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final terminal = find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'terminal-top-tab:',
            ),
      );
      expect(terminal, findsOneWidget);
      expect(tester.getSize(terminal).width, 220);
      final label = find.descendant(of: terminal, matching: find.byType(Text));
      final title = tester.widget<Text>(label).data;
      expect(tester.widget<Text>(label).overflow, TextOverflow.ellipsis);
      await tester.tap(_tab('vaults'));
      await tester.pump();
      for (final duration in [16, 54, 70, 140]) {
        await tester.pump(Duration(milliseconds: duration));
        final rect = tester.getRect(terminal);
        final icon = tester.getRect(
          find.descendant(
            of: terminal,
            matching: find.byIcon(LucideIcons.squareTerminal),
          ),
        );
        final close = tester.getRect(
          find.descendant(
            of: terminal,
            matching: find.byIcon(Icons.close_rounded),
          ),
        );
        expect(icon.left - rect.left, 8);
        expect(rect.right - close.right, 6);
        expect(tester.widget<Text>(label).data, title);
        expect(tester.getSize(_chrome(terminal)).width, rect.width);
      }
      expect(tester.getSize(terminal).width, 142);
      await tester.tap(terminal);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(tester.getSize(terminal).width, 220);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('terminal tabs scroll while pinned top tabs stay in place', (
    tester,
  ) async {
    await _pumpApp(tester);
    for (var index = 0; index < 7; index++) {
      if (index > 0) {
        await tester.tap(_tab('vaults'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 280));
      }
      await tester.tap(find.text('Terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
    }

    final strip = find.byKey(const ValueKey('workspace-top-tab-strip'));
    final scrollable = find.descendant(
      of: strip,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, 0);
    final pinnedTabs = [_tab('vaults'), _tab('sftp'), _tab('workspace')];
    final pinnedRects = pinnedTabs.map(tester.getRect).toList();
    expect(tester.getTopLeft(strip).dx - pinnedRects.last.right, 6);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(strip),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pump();
    expect(position.pixels, greaterThan(0));
    expect(pinnedTabs.map(tester.getRect), orderedEquals(pinnedRects));
    expect(tester.getTopLeft(strip).dx - pinnedRects.last.right, 6);
    expect(
      find.descendant(of: strip, matching: find.byType(Scrollbar)),
      findsNothing,
    );
    expect(
      find.descendant(of: strip, matching: find.byType(RawScrollbar)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant({TargetPlatform.macOS}));
}

Future<void> _pumpApp(
  WidgetTester tester, {
  NautermWorkspaceController? controller,
}) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    NautermApp(onOpenSettings: () {}, workspaceController: controller),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Finder _tab(String name) => find.byKey(ValueKey('workspace-top-tab:$name'));

Finder _chrome(Finder tab) => find.descendant(
  of: tab,
  matching: find.byKey(const ValueKey('top-tab-chrome')),
);

Finder _clip(Finder tab) =>
    find.descendant(of: tab, matching: find.byType(ClipRect));

Color _background(WidgetTester tester, Finder tab) =>
    (tester
                .widget<DecoratedBox>(
                  find.descendant(
                    of: _chrome(tab),
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .decoration
            as BoxDecoration)
        .color!;

void _expectStableContent(
  WidgetTester tester,
  Finder tab,
  Finder text,
  IconData icon,
  double naturalTextWidth,
) {
  final rect = tester.getRect(tab);
  final leading = find.descendant(of: tab, matching: find.byIcon(icon));
  expect(tester.widget<Icon>(leading).size, 14);
  expect(tester.getRect(leading).left - rect.left, 8);
  expect(tester.getSize(text).width, naturalTextWidth);
  expect(tester.getSize(_chrome(tab)).width, rect.width);
  final label = tester.widget<Text>(text);
  expect(label.softWrap, isFalse);
  expect(label.overflow, TextOverflow.visible);
  expect(DefaultTextStyle.of(tester.element(text)).style.fontSize, 13);
  expect(
    find.descendant(of: tab, matching: find.byType(Opacity)),
    findsNothing,
  );
  expect(
    find.descendant(of: tab, matching: find.byType(AnimatedOpacity)),
    findsNothing,
  );
  expect(tester.takeException(), isNull);
}
