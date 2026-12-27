import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/app/nauterm_localizations.dart';
import 'package:nauterm/terminal/terminal_controller.dart';
import 'package:nauterm/terminal/terminal_driver.dart';
import 'package:nauterm/terminal/terminal_models.dart';
import 'package:nauterm/workspace/nauterm_workspace.dart';

const _challenge = SshAuthenticationChallenge(
  id: 41,
  name: 'Server authentication',
  instructions: 'Answer the server prompts',
  prompts: [
    SshAuthenticationPrompt(prompt: 'Account:', echo: true),
    SshAuthenticationPrompt(prompt: 'Verification code:', echo: false),
  ],
);

void main() {
  setUp(() async {
    setAppLanguage(AppLanguage.english);
    NautermLocalizations.current = await NautermLocalizations.load(
      const Locale('en'),
    );
  });

  test('native challenge payload survives timestamp stamping', () {
    final event = TerminalConnectionEvent.fromJson({
      'kind': 'auth_interactive_request',
      'message': 'SSH authentication requires a response.',
      'challenge': {
        'id': 17,
        'name': 'PAM',
        'instructions': 'Provide both responses.',
        'prompts': [
          {'prompt': 'Account: ', 'echo': true},
          {'prompt': 'OTP: ', 'echo': false},
        ],
      },
    }).copyWith(timestamp: DateTime.utc(2026));
    expect(event.kind, TerminalConnectionEventKind.authInteractiveRequest);
    expect(event.challenge!.id, 17);
    expect(event.challenge!.name, 'PAM');
    expect(event.challenge!.prompts[0].echo, isTrue);
    expect(event.challenge!.prompts[1].echo, isFalse);
    expect(event.challenge!.prompts[1].prompt, 'OTP: ');
    expect(event.logLine, isNot(contains('Provide both responses.')));
  });

  for (final inDrawer in [false, true]) {
    for (final height in [280.0, 700.0]) {
      testWidgets(
        'server challenges and subsequent rounds fit at $height, drawer=$inDrawer',
        (tester) async {
          final driver = _InteractiveDriver();
          final controller = _controller(driver);
          addTearDown(controller.dispose);
          await _pump(tester, controller, inDrawer, height);
          expect(find.text(_challenge.name), findsOneWidget);
          expect(find.text(_challenge.instructions), findsOneWidget);
          expect(find.text('Verification code:'), findsOneWidget);
          expect(find.text('Interactive authentication'), findsNothing);
          expect(find.text('Continue & Save'), findsNothing);
          expect(find.text('Public Key'), findsNothing);
          final fields = find.byType(TextField);
          expect(fields, findsNWidgets(2));
          expect(tester.widget<TextField>(fields.at(0)).obscureText, isFalse);
          expect(tester.widget<TextField>(fields.at(1)).obscureText, isTrue);
          await tester.ensureVisible(fields.at(0));
          await tester.enterText(fields.at(0), ' account ');
          await tester.ensureVisible(fields.at(1));
          await tester.enterText(fields.at(1), '123456');
          await tester.tap(find.text('Continue'));
          await tester.pump();
          expect(driver.responses.single, [' account ', '123456']);
          expect(controller.authenticationChallenge, isNull);
          expect(controller.sshProfile!.password, isNull);
          expect(
            controller.connectionEvents.map((event) => event.logLine).join(),
            isNot(contains('123456')),
          );
          expect(
            controller.respondToAuthentication(41, ['duplicate']),
            isFalse,
          );

          driver.addChallenge(
            const SshAuthenticationChallenge(
              id: 42,
              name: '',
              instructions: 'One more code',
              prompts: [
                SshAuthenticationPrompt(prompt: 'Next code:', echo: false),
              ],
            ),
          );
          controller.poll();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.text('Interactive authentication'), findsNothing);
          expect(find.byType(TextField), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            isEmpty,
          );
          expect(controller.respondToAuthentication(41, ['stale']), isFalse);
          await tester.ensureVisible(find.byType(TextField));
          await tester.enterText(find.byType(TextField), '654321');
          await tester.testTextInput.receiveAction(TextInputAction.go);
          await tester.pump();
          expect(driver.responses.last, ['654321']);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  testWidgets('unnamed challenge keeps the server password and code prompts', (
    tester,
  ) async {
    final driver = _InteractiveDriver()..events.clear();
    driver.addChallenge(
      const SshAuthenticationChallenge(
        id: 43,
        name: '',
        instructions: '',
        prompts: [
          SshAuthenticationPrompt(prompt: 'Password:', echo: false),
          SshAuthenticationPrompt(prompt: 'Verification code:', echo: false),
        ],
      ),
    );
    final controller = _controller(driver);
    addTearDown(controller.dispose);
    await _pump(tester, controller, true, 280);
    expect(find.text('Interactive authentication'), findsNothing);
    expect(find.text('Password:'), findsOneWidget);
    expect(find.text('Verification code:'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'showing logs preserves answers without adding them to diagnostics',
    (tester) async {
      final driver = _InteractiveDriver();
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 700);
      await tester.enterText(find.byType(TextField).at(0), 'account');
      await tester.enterText(find.byType(TextField).at(1), '123456');
      await tester.tap(find.text('Show logs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('123456'), findsNothing);
      await tester.tap(find.text('Hide logs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '123456',
      );
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(driver.responses.single, ['account', '123456']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'closing a challenge cancels authentication without saving an answer',
    (tester) async {
      final driver = _InteractiveDriver();
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 700);
      await tester.enterText(find.byType(TextField).at(1), 'discard-this-code');
      final answer = tester
          .widget<TextField>(find.byType(TextField).at(1))
          .controller!;
      await tester.tap(find.text('Close'));
      expect(answer.text, isEmpty);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(driver.responses, [null]);
      expect(controller.authenticationChallenge, isNull);
      expect(
        controller.connectionEvents.map((event) => event.logLine).join(),
        isNot(contains('discard-this-code')),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a transport error during a challenge displays failure', (
    tester,
  ) async {
    final driver = _InteractiveDriver();
    final controller = _controller(driver);
    addTearDown(controller.dispose);
    await _pump(tester, controller, true, 700);
    driver.events.add(
      const TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.error,
        message: 'Server disconnected during authentication.',
      ),
    );
    controller.poll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.connectionStatus.phase, TerminalConnectionPhase.failed);
    expect(controller.authenticationChallenge, isNull);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('Server disconnected'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final inDrawer in [false, true]) {
    testWidgets(
      'UTF-8, independent masks, empty answers and retry, drawer=$inDrawer',
      (tester) async {
        final driver = _InteractiveDriver()..events.clear();
        const labels = ['名称:', 'Second:', 'Third:', 'Fourth:', 'Fifth:'];
        SshAuthenticationChallenge round(int id) => SshAuthenticationChallenge(
          id: id,
          name: '多字段',
          instructions: 'Unicode: 测试\nSecond line.',
          isRetry: id != 1,
          prompts: [
            for (var i = 0; i < labels.length; i++)
              SshAuthenticationPrompt(prompt: labels[i], echo: i.isEven),
          ],
        );
        driver.addChallenge(round(1));
        final controller = _controller(driver);
        addTearDown(controller.dispose);
        await _pump(tester, controller, inDrawer, 700);
        final fields = find.byType(TextField);
        expect(find.text('多字段'), findsOneWidget);
        expect(find.text('Unicode: 测试\nSecond line.'), findsOneWidget);
        expect(fields, findsNWidgets(5));
        for (var i = 0; i < labels.length; i++) {
          expect(find.text(labels[i]), findsOneWidget);
          expect(tester.widget<TextField>(fields.at(i)).obscureText, i.isOdd);
        }
        expect(find.byIcon(Icons.visibility_off_rounded), findsNWidgets(2));
        await tester.tap(find.byIcon(Icons.visibility_off_rounded).first);
        await tester.pump();
        expect(tester.widget<TextField>(fields.at(1)).obscureText, isFalse);
        expect(tester.widget<TextField>(fields.at(3)).obscureText, isTrue);
        await tester.tap(find.text('Continue'));
        await tester.pump();
        expect(driver.responses.single, ['', '', '', '', '']);
        for (final id in [2, 3]) {
          driver.addChallenge(round(id));
          controller.poll();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byIcon(Icons.visibility_off_rounded), findsNWidgets(2));
          expect(
            tester
                .widgetList<TextField>(fields)
                .every((f) => f.controller!.text.isEmpty),
            isTrue,
          );
          await tester.enterText(fields.first, '测试');
          await tester.tap(find.text(id == 2 ? 'Continue' : 'Close'));
          await tester.pump();
        }
        expect(driver.responses[1], ['测试', '', '', '', '']);
        expect(driver.responses[2], isNull);
        expect(controller.authenticationChallenge, isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'empty prompt still takes one response and has no invented label',
    (tester) async {
      final driver = _InteractiveDriver()..events.clear();
      driver.addChallenge(
        const SshAuthenticationChallenge(
          id: 3,
          name: '',
          instructions: '',
          prompts: [SshAuthenticationPrompt(prompt: '', echo: false)],
        ),
      );
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 280);
      expect(find.byIcon(Icons.visibility_off_rounded), findsOneWidget);
      expect(find.text('Verification code'), findsNothing);
      expect(find.text('Response'), findsNothing);
      expect(controller.respondToAuthentication(3, []), isFalse);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(driver.responses.single, ['']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'long server text wraps and Enter advances one answer at a time',
    (tester) async {
      final driver = _InteractiveDriver()..events.clear();
      const name = 'Server title with more than thirty characters';
      const instructions = 'First line\n\nThird line\n说明文字和换行应当完整保留。';
      const prompt =
          'Choose one of the following options:\n1) Token\n2) Other method';
      driver.addChallenge(
        const SshAuthenticationChallenge(
          id: 7,
          name: name,
          instructions: instructions,
          prompts: [
            SshAuthenticationPrompt(prompt: prompt, echo: false),
            SshAuthenticationPrompt(prompt: 'common.action.save', echo: true),
            SshAuthenticationPrompt(prompt: 'Finish', echo: false),
          ],
        ),
      );
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 280);
      expect(find.text('common.action.save'), findsOneWidget);
      for (final text in [name, instructions, prompt]) {
        expect(find.text(text), findsOneWidget);
        await tester.ensureVisible(find.text(text));
        final label = tester.widget<Text>(find.text(text));
        expect(label.maxLines, isNull);
        expect(label.overflow, isNot(TextOverflow.ellipsis));
      }
      final fields = find.byType(TextField);
      await tester.showKeyboard(fields.first);
      for (var i = 1; i < 3; i++) {
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.widget<TextField>(fields.at(i)).focusNode!.hasFocus,
          isTrue,
        );
        expect(driver.responses, isEmpty);
      }
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(driver.responses.single, ['', '', '']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'twelve prompts remain reachable and long answers are preserved',
    (tester) async {
      final driver = _InteractiveDriver()..events.clear();
      final longAnswer = '中' * 1024 + '  ';
      driver.addChallenge(
        SshAuthenticationChallenge(
          id: 99,
          name: 'Long challenge title longer than thirty characters',
          instructions: 'Read these instructions carefully and enter the verification value from your device.',
          prompts: [
            for (var i = 0; i < 12; i++)
              SshAuthenticationPrompt(
                prompt: i == 11
                    ? 'Enter the verification value displayed in your authenticator device:'
                    : 'Field ${i + 1}:',
                echo: i.isEven,
              ),
          ],
        ),
      );
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 280);
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(12));
      expect(find.byIcon(Icons.visibility_off_rounded), findsNWidgets(6));
      await tester.showKeyboard(fields.first);
      for (var i = 1; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.widget<TextField>(fields.at(i)).focusNode!.hasFocus,
          isTrue,
        );
      }
      final viewport = tester.getRect(
        find
            .ancestor(
              of: fields.last,
              matching: find.byType(SingleChildScrollView),
            )
            .first,
      );
      final lastFrame = tester.getRect(
        find
            .ancestor(of: fields.last, matching: find.byType(InputDecorator))
            .first,
      );
      expect(lastFrame.top, greaterThanOrEqualTo(viewport.top));
      expect(lastFrame.bottom, lessThanOrEqualTo(viewport.bottom));
      await tester.tap(find.byIcon(Icons.visibility_off_rounded).last);
      await tester.pump();
      expect(tester.widget<TextField>(fields.last).obscureText, isFalse);
      await tester.enterText(fields.last, longAnswer);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(driver.responses.single, [...List.filled(11, ''), longAnswer]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('unspecified echo in the UI payload defaults to masked', () {
    final challenge = SshAuthenticationChallenge.fromJson({
      'id': 3,
      'prompts': [
        {'prompt': 'Answer'},
      ],
    });
    expect(challenge.prompts.single.echo, isFalse);
  });

  testWidgets(
    'an information round survives fallback to password in the same batch',
    (tester) async {
      final driver = _InteractiveDriver()..events.clear();
      driver.events.addAll(const [
        TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.authInteractiveInfo,
          message: 'Information',
          challenge: SshAuthenticationChallenge(
            id: 6,
            name: '',
            instructions: 'Please use another method.',
            prompts: [],
          ),
        ),
        TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.authInteractiveRejected,
          message: 'Rejected.',
        ),
        TerminalConnectionEvent(
          kind: TerminalConnectionEventKind.authCredentialsRequired,
          message: 'Credentials required.',
          authenticationRequestId: 7,
          authenticationMethods: ['password'],
        ),
      ]);
      final controller = _controller(driver);
      addTearDown(controller.dispose);
      await _pump(tester, controller, true, 280);
      expect(find.text('Please use another method.'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(controller.authenticationChallenge, isNull);
      expect(controller.authenticationRequestId, 7);
      expect(driver.responses, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final reject in [false, true]) {
    testWidgets(
      'zero prompts are nonblocking and retain notice, reject=$reject',
      (tester) async {
        final driver = _InteractiveDriver()..events.clear();
        driver.events.add(
          TerminalConnectionEvent.fromJson({
            'kind': 'auth_interactive_info',
            'message': 'Information',
            'challenge': {
              'id': 8,
              'name': 'Notice',
              'instructions': 'Line one\nLine two',
              'prompts': [],
            },
          }),
        );
        final controller = _controller(driver);
        addTearDown(controller.dispose);
        await _pump(tester, controller, true, 280);
        expect(find.text('Notice'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Continue'), findsNothing);
        expect(controller.authenticationChallenge, isNull);
        if (reject) {
          driver.events.add(
            const TerminalConnectionEvent(
              kind: TerminalConnectionEventKind.authInteractiveFailed,
              message: 'Rejected.',
            ),
          );
        } else {
          driver.addChallenge(
            const SshAuthenticationChallenge(
              id: 9,
              name: 'Next round',
              instructions: 'After the zero-prompt round.',
              prompts: [
                SshAuthenticationPrompt(prompt: 'Visible answer:', echo: true),
              ],
            ),
          );
        }
        controller.poll();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Line one\nLine two'), findsOneWidget);
        expect(driver.responses, isEmpty);
        if (reject) {
          expect(find.text('Start over'), findsOneWidget);
          final card = find.byKey(const ValueKey('connection-logs-card'));
          final rows = find.byKey(const ValueKey('connection-logs-scrollable'));
          final notice = find
              .ancestor(
                of: find.text('Notice'),
                matching: find.byType(SingleChildScrollView),
              )
              .first;
          expect(
            tester.getBottomLeft(notice).dy,
            lessThan(tester.getTopLeft(card).dy),
          );
          expect(tester.getSize(rows).height, greaterThanOrEqualTo(16));
          expect(find.text('Copy logs'), findsOneWidget);
          await _pump(tester, controller, false, 436, width: 920);
          final noticeState = tester.state<ScrollableState>(
            find.descendant(of: notice, matching: find.byType(Scrollable)),
          );
          expect(noticeState.position.maxScrollExtent, 0);
          expect(tester.getSize(rows).height, greaterThanOrEqualTo(32));
        } else {
          expect(find.text('Next round'), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byType(TextField)).obscureText,
            isFalse,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

TerminalController _controller(_InteractiveDriver driver) =>
    TerminalController.ssh(
      host: 'example.test',
      port: 22,
      username: 'tester',
      knownHostsPath: '/tmp/known-hosts',
      driver: driver,
    );

Future<void> _pump(
  WidgetTester tester,
  TerminalController controller,
  bool inDrawer,
  double height, {
  double width = 360,
}) async {
  controller.poll();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: buildTerminalConnectionPageForTesting(
              controller,
              inDrawer: inDrawer,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

class _InteractiveDriver extends MemoryTerminalDriver
    implements TerminalAuthenticationResponder {
  _InteractiveDriver() : super(columns: 80, rows: 24) {
    addChallenge(_challenge);
  }
  final events = <TerminalConnectionEvent>[];
  final responses = <List<String>?>[];
  void addChallenge(SshAuthenticationChallenge challenge) {
    events.add(
      TerminalConnectionEvent(
        kind: TerminalConnectionEventKind.authInteractiveRequest,
        message: 'SSH authentication requires a response.',
        method: 'keyboard-interactive',
        challenge: challenge,
      ),
    );
  }

  @override
  List<TerminalConnectionEvent> drainConnectionEvents() {
    final result = List<TerminalConnectionEvent>.of(events);
    events.clear();
    return result;
  }

  @override
  bool respondToAuthenticationCredentials(
    int id,
    SshAuthenticationCredentials credentials,
  ) => false;
  @override
  bool respondToAuthentication(int id, List<String>? response) {
    responses.add(response);
    return true;
  }
}
