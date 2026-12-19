import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/ai/ai_capabilities.dart';
import 'package:nauterm/ai/ai_client.dart';
import 'package:nauterm/ai/ai_attachment.dart';
import 'package:nauterm/ai/ai_config.dart';
import 'package:nauterm/ai/ai_conversation.dart';
import 'package:nauterm/ai/ai_context.dart';
import 'package:nauterm/ai/ai_terminal_runner.dart';
import 'package:nauterm/data/ai_conversation_repository.dart';
import 'package:nauterm/data/nauterm_data_store.dart';
import 'package:nauterm/terminal/terminal_controller.dart';
import 'package:nauterm/terminal/terminal_driver.dart';

void main() {
  const config = AiAssistantConfig(model: 'test-model', apiKey: 'test-key');

  group('application capabilities', () {
    const call = AiToolCall(
      id: 'one',
      name: 'search_workspace',
      arguments: {
        'resource': 'host',
        'explanation': 'Find the requested host.',
      },
    );
    Future<AiConversationController> propose(AiActionHandler handler) async {
      final chat = AiConversationController(
        client: _FakeAiProtocolClient(
          (messages) => messages.last.role == AiChatRole.tool
              ? Stream.value(const AiTextDelta('done'))
              : Stream.value(call),
        ),
      );
      addTearDown(chat.dispose);
      await chat.send(
        'Find a host',
        config: config.copyWith(toolPermissions: AiToolPermissions.ask),
        capabilities: const AiCapabilityRegistry.empty().withActions({
          'search_workspace': handler,
        }),
      );
      return chat;
    }

    const read = AiToolCall(
      id: 'read',
      name: 'read_sftp_text',
      arguments: {
        'pane': 'left',
        'scope': 'local-1',
        'name': 'file',
        'explanation': 'Read a file.',
      },
    );

    test(
      'balanced runs lookups but keeps file reads pending and orders results',
      () async {
        final executed = <String>[];
        final chat = AiConversationController(
          client: _FakeAiProtocolClient(
            (messages) => messages.last.role == AiChatRole.tool
                ? Stream.value(const AiTextDelta('done'))
                : Stream.fromIterable([read, call]),
          ),
        );
        addTearDown(chat.dispose);
        await chat.send(
          'inspect',
          config: config,
          capabilities: const AiCapabilityRegistry.empty().withActions({
            for (final item in [call, read])
              item.name: (_, _) async {
                executed.add(item.id);
                return {'ok': true};
              },
          }),
        );
        expect(executed, ['one']);
        expect(chat.canApprove('read'), isTrue);
        expect(chat.messages.where((m) => m.toolResult != null), isEmpty);
        await chat.approveAction('read', config: config);
        expect(chat.hasSharedFiles, isFalse);
        expect(executed, ['one', 'read']);
        expect(
          chat.messages
              .where((m) => m.toolResult != null)
              .map((m) => m.toolResult!.toolCallId),
          ['read', 'one'],
        );
        expect(chat.messages.last.content, 'done');
      },
    );

    test('a chat override is temporary and changing it cannot replay old proposals', () async {
      var executions = 0;
      final chat = AiConversationController(
        client: _FakeAiProtocolClient(
          (messages) => messages.last.role == AiChatRole.tool
              ? Stream.value(const AiTextDelta('done'))
              : Stream.value(call),
        ),
      );
      addTearDown(chat.dispose);
      final tools = const AiCapabilityRegistry.empty().withActions({
        call.name: (_, _) async => ++executions,
      });
      chat.updateConfig(config);
      chat.setToolPermissions(AiToolPermissions.ask);
      await chat.send('lookup', capabilities: tools);
      expect(chat.config.toolPermissions, AiToolPermissions.balanced);
      expect(executions, 0);
      chat.setToolPermissions(null);
      expect(chat.canApprove(call.id), isTrue);
      expect(executions, 0);
      chat.clear();
      chat.updateConfig(
        config.copyWith(toolPermissions: AiToolPermissions.ask),
      );
      chat.setToolPermissions(AiToolPermissions.balanced);
      await chat.send('lookup', capabilities: tools);
      expect(executions, 1);
      expect(chat.messages.last.content, 'done');
      chat.clear();
      expect(chat.permissionOverride, isNull);
      expect(chat.toolPermissions, AiToolPermissions.ask);
    });

    test('file grants are opt-in and limited to the same chat, pane, location and name', () async {
      var turn = 0;
      final chat = AiConversationController(
        config: config,
        client: _FakeAiProtocolClient((messages) {
          if (messages.last.role == AiChatRole.tool) {
            return Stream.value(const AiTextDelta('done'));
          }
          turn++;
          return Stream.value(
            AiToolCall(
              id: 'file-$turn',
              name: read.name,
              arguments: {...read.arguments, if (turn == 3) 'scope': 'local-2'},
            ),
          );
        }),
      );
      addTearDown(chat.dispose);
      var reads = 0;
      final tools = const AiCapabilityRegistry.empty().withActions({
        read.name: (_, _) async => ++reads,
      });
      await chat.send('read', capabilities: tools);
      expect(reads, 0);
      await chat.approveAction('file-1', rememberFile: true);
      expect(chat.hasSharedFiles, isTrue);
      await chat.send('reread', capabilities: tools);
      expect(reads, 2);
      await chat.send('different location', capabilities: tools);
      expect(chat.canApprove('file-3'), isTrue);
      expect(reads, 2);
      chat.setToolPermissions(AiToolPermissions.ask);
      expect(chat.hasSharedFiles, isFalse);
    });

    test(
      'automatic tool loops pause for review and invalid batches do not run',
      () async {
        var proposed = 0, ran = 0;
        final chat = AiConversationController(
          config: config,
          client: _FakeAiProtocolClient((_) {
            proposed++;
            final action = AiToolCall(
              id: 'auto-$proposed',
              name: call.name,
              arguments: call.arguments,
            );
            return Stream.fromIterable([action, if (proposed == 1) action]);
          }),
        );
        addTearDown(chat.dispose);
        final tools = const AiCapabilityRegistry.empty().withActions({
          call.name: (_, _) async => ++ran,
        });
        await chat.send('invalid', capabilities: tools);
        expect(ran, 0);
        expect(chat.error, isNotNull);
        chat.clear();
        await chat.send('repeat', capabilities: tools);
        expect(ran, 8);
        expect(chat.canApprove('auto-10'), isTrue);
      },
    );

    test('stopping a lookup pauses the rest of its automatic batch', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var ran = 0;
      final chat = AiConversationController(
        config: config,
        client: _FakeAiProtocolClient(
          (_) => Stream.fromIterable([
            call,
            AiToolCall(id: 'two', name: call.name, arguments: call.arguments),
          ]),
        ),
      );
      addTearDown(chat.dispose);
      final sending = chat.send(
        'find hosts',
        capabilities: const AiCapabilityRegistry.empty().withActions({
          call.name: (_, _) async {
            ran++;
            started.complete();
            await release.future;
            return {'name': 'example'};
          },
        }),
      );
      await started.future;
      expect(chat.cancelTerminalCommand('one'), isTrue);
      release.complete();
      await sending;
      expect(ran, 1);
      expect(chat.canApprove('two'), isTrue);
    });

    test(
      'only a live approval invokes a handler, with one result and no terminal',
      () async {
        var invocations = 0;
        final chat = await propose((args, cancelled) async {
          invocations++;
          expect(args['resource'], 'host');
          expect(cancelled(), isFalse);
          return {'name': 'example'};
        });
        expect(invocations, 0);
        final restored = AiConversationController(
          initialConversation: chat.toEntry(scope: 'workspace'),
        );
        addTearDown(restored.dispose);
        expect(restored.canApprove('one'), isFalse);
        await restored.approveAction('one', config: config);
        expect(invocations, 0);
        expect(chat.canApprove('one'), isTrue);
        await chat.approveAction('one', config: config);
        await chat.approveAction('one', config: config);
        expect(invocations, 1);
        final result = chat.messages
            .singleWhere((m) => m.toolResult != null)
            .toolResult!;
        expect(result.name, call.name);
        expect(jsonDecode(result.content), {
          'status': 'succeeded',
          'result': {'name': 'example'},
        });
        expect(chat.canApprove('one'), isFalse);
        expect(chat.messages.last.content, 'done');
      },
    );
    test(
      'credentials inside nested action results stay out of history',
      () async {
        final chat = await propose(
          (_, _) async => {
            'items': [
              {'script': 'TOKEN=hidden-value'},
            ],
          },
        );
        await chat.approveAction('one', config: config);
        expect(chat.terminalCommands.single.output, contains('[REDACTED]'));
        expect(
          chat.terminalCommands.single.output,
          isNot(contains('hidden-value')),
        );
        final reply = chat.messages
            .singleWhere((m) => m.toolResult != null)
            .toolResult!;
        expect(reply.content, isNot(contains('hidden-value')));
      },
    );

    test(
      'an incomplete batch preserves individual results and reports failure',
      () async {
        const report = {
          'ok': false,
          'results': [
            {'name': 'a', 'ok': true},
            {'name': 'b', 'ok': false},
          ],
        };
        final chat = await propose((_, _) async => report);
        await chat.approveAction('one', config: config);
        final result = chat.messages
            .singleWhere((m) => m.toolResult != null)
            .toolResult!;
        expect(result.isError, isTrue);
        expect(jsonDecode(result.content), {
          'status': 'failed',
          'result': report,
        });
      },
    );
    test(
      'cancelling an approved action suppresses its returned data',
      () async {
        final wait = Completer<void>();
        final chat = await propose((_, cancelled) async {
          await wait.future;
          expect(cancelled(), isTrue);
          return {'name': 'must not leak'};
        });
        final pending = chat.approveAction('one', config: config);
        expect(chat.cancelTerminalCommand('one'), isTrue);
        wait.complete();
        await pending;
        expect(
          chat.terminalCommands.single.status,
          AiTerminalCommandStatus.cancelled,
        );
        expect(
          chat.messages
              .singleWhere((m) => m.toolResult != null)
              .toolResult!
              .content,
          isNot(contains('must not leak')),
        );
      },
    );
    test('empty previous contents describe an existing file', () {
      final registry = const AiCapabilityRegistry.empty().withActions({
        'write_sftp_text': (_, _) async => null,
      });
      expect(
        registry.validate('write_sftp_text', {
          'pane': 'left',
          'scope': 'fixture',
          'name': 'file',
          'before': '',
          'after': 'new',
          'explanation': 'Set initial contents',
        }),
        AiCapabilityEffect.write,
      );
    });

    test(
      'schemas reject secrets, unknown fields and out-of-scope capabilities',
      () {
        final registry = const AiCapabilityRegistry.empty().withActions({
          'update_workspace_draft': (_, _) async => null,
        });
        const patch = {
          'draft_token': 'draft',
          'name': 'example',
          'explanation': 'Set the name',
        };
        expect(
          registry.validate('update_workspace_draft', patch),
          AiCapabilityEffect.draft,
        );
        for (final field in ['password', 'private_key', 'passphrase', 'save']) {
          expect(
            registry.validate('update_workspace_draft', {
              ...patch,
              field: 'secret',
            }),
            isNull,
          );
        }
        expect(registry.validate('search_workspace', call.arguments), isNull);
        expect(
          registry.validate('run_terminal_command', {
            'command': 'pwd',
            'explanation': 'test',
          }),
          isNull,
        );
      },
    );
  });

  group('attached terminals', () {
    late TerminalController first, second;
    late AiCapabilityRegistry registry;
    late List<String> input;
    const request = AiToolCall(
      id: 'b',
      name: AiCapabilityRegistry.runCommand,
      arguments: {
        'terminal_id': 't2',
        'command': 'pwd',
        'explanation': 'Read the directory.',
      },
    );

    setUp(() {
      input = [];
      TerminalController create(String id) => TerminalController(
        driver: MemoryTerminalDriver(columns: 80, rows: 24),
        onInput: (value) => input.add('$id $value'),
      );
      first = create('first');
      second = create('second');
      addTearDown(first.dispose);
      addTearDown(() {
        if (!second.isDisposed) second.dispose();
      });
      registry = AiCapabilityRegistry.attachedTerminals(
        [
          AiTerminalBinding('t1', 'same', first),
          AiTerminalBinding('t2', 'same', second),
        ],
        selection: true,
        recentOutput: false,
      );
    });

    test(
      'a disabled terminal cannot be read even when another shares output',
      () async {
        const probe = AiToolCall(
          id: 'probe',
          name: AiCapabilityRegistry.readContext,
          arguments: {
            'terminal_id': 't2',
            'source': 'recent_output',
            'explanation': 'Inspect attached session.',
          },
        );
        final chat = AiConversationController(
          client: _FakeAiProtocolClient(
            (messages) => messages.last.role == AiChatRole.tool
                ? Stream.value(const AiTextDelta('done'))
                : Stream.value(probe),
          ),
        );
        addTearDown(chat.dispose);
        chat.toggleTerminal(registry.targets['t1']!);
        chat.toggleTerminal(registry.targets['t2']!);
        chat.setRecentOutput('t1', true);
        chat.setRecentOutput('t2', true);
        chat.setRecentOutput('t2', false);
        second.write('review-marker-do-not-send');
        expect(chat.includesRecentOutput('t2'), isFalse);
        await chat.send(
          'describe',
          config: config,
          capabilities: AiCapabilityRegistry.attachedTerminals(
            chat.attachedTerminals,
            selection: config.includeTerminalSelection,
            recentOutput:
                config.includeRecentTerminalOutput &&
                chat.enabledContextKinds.contains(AiContextKind.recentOutput),
          ),
        );
        expect(
          chat.messages.first.context,
          isNot(contains('review-marker-do-not-send')),
        );
        expect(
          chat.messages
              .where((m) => m.role == AiChatRole.tool)
              .map((m) => m.toolResult!.content)
              .join(),
          isNot(contains('review-marker-do-not-send')),
        );
      },
    );

    test(
      'opening history in another workspace preserves newer messages',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'nauterm-history-conflict-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final store = NautermDataStore.openPath(
          '${directory.path}/test.sqlite',
        );
        addTearDown(store.dispose);
        final repo = AiConversationRepository(dataStore: () => store);
        final a = AiConversationController(
          client: _FakeAiProtocolClient(
            (_) => Stream.value(const AiTextDelta('reply')),
          ),
        );
        final b = AiConversationController(
          client: _FakeAiProtocolClient(
            (_) => Stream.value(const AiTextDelta('reply')),
          ),
        );
        addTearDown(a.dispose);
        addTearDown(b.dispose);
        addTearDown(repo.dispose);
        repo.watch(a);
        repo.watch(b);
        await a.send('initial', config: config);
        expect(repo.saveNow(a), isTrue);
        final id = a.persistenceId!;
        final entry = (await repo.loadHistory(b)).single;
        expect(repo.ownerOf(id), same(a));
        expect(await repo.openHistory(b, entry), isFalse);
        expect(repo.deleteHistory(b, store.getAiConversation(id)!), isFalse);
        expect(b.persistenceId, isNull);
        final other = AiConversationRepository(dataStore: () => store);
        addTearDown(other.dispose);
        final stale = AiConversationController(
          client: _FakeAiProtocolClient(
            (_) => Stream.value(const AiTextDelta('reply')),
          ),
        );
        addTearDown(stale.dispose);
        other.watch(stale);
        expect(await other.openHistory(stale, entry), isTrue);
        await a.send('second msg', config: config);
        expect(repo.saveNow(a), isTrue);
        expect(store.getAiConversation(id)!.messages.length, 4);
        final latest = store.getAiConversation(id)!;
        await repo.loadHistory(b);
        await other.loadHistory(stale);
        expect(store.getAiConversation(id)!.fingerprint, latest.fingerprint);
        await stale.send('local draft', config: config);
        expect(other.saveNow(stale), isFalse);
        expect(stale.hasSaveConflict, isTrue);
        expect(stale.messages.map((m) => m.content), contains('local draft'));
        expect(
          store.getAiConversation(id)!.messages.map((m) => m.content),
          contains('second msg'),
        );
        a.clear();
        expect(repo.ownerOf(id), isNull);
        expect(await repo.openHistory(b, entry), isTrue);
        expect(repo.ownerOf(id), same(b));
        repo.release(b);
        expect(repo.ownerOf(id), isNull);
        expect(await repo.openHistory(a, entry), isTrue);
        expect(repo.deleteHistory(a, latest), isTrue);
        expect(repo.ownerOf(id), isNull);
        expect(store.getAiConversation(id), isNull);
      },
    );
    test('checked outputs are fresh per turn, scoped to linked live terminals and redacted', () async {
      final chat = AiConversationController(
        client: _FakeAiProtocolClient(
          (_) => Stream.value(const AiTextDelta('ok')),
        ),
      );
      addTearDown(chat.dispose);
      final target = registry.targets['t2']!;
      chat.toggleTerminal(registry.targets['t1']!);
      chat.toggleTerminal(target);
      first.write('private first terminal');
      second.write('one\r\nPASSWORD=example-secret');
      Future<String> send() async {
        await chat.send('explain', config: config, capabilities: registry);
        final message = chat.messages.lastWhere(
          (m) => m.role == AiChatRole.user,
        );
        expect(message.attachments, isEmpty);
        return message.context;
      }

      expect(await send(), isNot(contains('<recentOutput>')));
      chat.setRecentOutput('t2', true);
      final firstTurn = await send();
      expect(firstTurn, contains('terminal: t2'));
      expect(firstTurn, contains('one'));
      expect(firstTurn, isNot(contains('example-secret')));
      expect(firstTurn, isNot(contains('private first terminal')));
      second.write('\r\ntwo');
      expect(await send(), contains('two'));
      expect(firstTurn, isNot(contains('two')));
      chat.setRecentOutput('t2', false);
      expect(await send(), isNot(contains('<recentOutput>')));
      chat.setRecentOutput('t2', true);
      chat.toggleTerminal(target);
      chat.toggleTerminal(target);
      expect(chat.includesRecentOutput('t2'), isFalse);
      chat.setRecentOutput('t2', true);
      second.dispose();
      expect(chat.includesRecentOutput('t2'), isFalse);
      expect(await send(), isNot(contains('<recentOutput>')));
    });

    test('closing a pane removes only its binding from each chat', () {
      final chat = AiConversationController();
      final other = AiConversationController();
      addTearDown(chat.dispose);
      addTearDown(other.dispose);
      chat.toggleTerminal(registry.targets['t1']!);
      chat.toggleTerminal(registry.targets['t2']!);
      other.toggleTerminal(registry.targets['t2']!);
      second.dispose();
      expect(chat.attachedTerminals.single.controller, same(first));
      expect(other.attachedTerminals, isEmpty);
      expect(other.usesCurrentTerminal, isFalse);
      other.toggleTerminal(registry.targets['t1']!);
      expect(other.attachedTerminals.single.controller, same(first));
    });

    test('closing a running target keeps history and does not redirect the command', () async {
      final client = _FakeAiProtocolClient(
        (messages) => messages.last.role == AiChatRole.tool
            ? Stream.value(const AiTextDelta('answer'))
            : Stream.value(request),
      );
      final chat = AiConversationController(client: client);
      addTearDown(chat.dispose);
      chat.toggleTerminal(registry.targets['t2']!);
      await chat.send(
        'show directories',
        config: config,
        capabilities: AiCapabilityRegistry.attachedTerminals(
          chat.attachedTerminals,
          selection: true,
          recentOutput: true,
        ),
      );
      final execution = chat.executeTerminalCommand(
        'b',
        controller: second,
        config: config,
      );
      expect(chat.hasRunningTerminalCommand, isTrue);
      second.dispose();
      await execution;
      expect(input, isEmpty);
      expect(chat.attachedTerminals, isEmpty);
      expect(chat.usesCurrentTerminal, isFalse);
      expect(
        chat.terminalCommands.single.status,
        AiTerminalCommandStatus.failed,
      );
      expect(chat.terminalCommands.single.error, contains('session is closed'));
      expect(chat.messages.first.content, 'show directories');
      expect(chat.messages.last.content, 'answer');
      expect(client.lastCapabilities.isEmpty, isTrue);
    });

    test('follow-ups keep only the original available targets and actions', () {
      final original = registry.withActions({
        'search_workspace': (_, _) async => null,
      });
      second.dispose();
      final next = original.forContinuation();
      expect(next.targets.keys, ['t1']);
      expect(next.validate(request.name, request.arguments), isNull);
      expect(
        next.validate(request.name, {
          ...request.arguments,
          'terminal_id': 't1',
        }),
        isNotNull,
      );
      expect(
        next.validate(AiCapabilityRegistry.readContext, {
          'terminal_id': 't1',
          'explanation': 'Inspect context.',
          'source': 'selection',
        }),
        isNotNull,
      );
      expect(
        next.validate(AiCapabilityRegistry.readContext, {
          'terminal_id': 't1',
          'explanation': 'Inspect context.',
          'source': 'recent_output',
        }),
        isNull,
      );
      expect(original.targets, hasLength(2));
      expect(
        next.definitions(AiApiProtocol.anthropic).map((tool) => tool['name']),
        contains('search_workspace'),
      );
    });

    Future<AiConversationController> propose(List<AiToolCall> calls) async {
      final chat = AiConversationController(
        client: _FakeAiProtocolClient(
          (messages) => messages.last.role == AiChatRole.tool
              ? Stream.value(const AiTextDelta('answer'))
              : Stream.fromIterable(calls),
        ),
      );
      addTearDown(chat.dispose);
      await chat.send(
        'show directories',
        config: config,
        capabilities: registry,
      );
      return chat;
    }

    for (final parallel in [false, true]) {
      test('one ordered result per target, parallel=$parallel', () async {
        final chat = await propose([
          request,
          AiToolCall(
            id: 'a',
            name: request.name,
            arguments: {
              ...request.arguments,
              'terminal_id': 't1',
              'command': 'whoami',
            },
          ),
        ]);
        final batch = chat.reviewableBatch;
        expect(batch, hasLength(2));
        await chat.executeBatch(
          batch.reversed.toList(),
          parallel: parallel,
          config: config,
        );
        expect(input, isEmpty);
        await chat.executeBatch(batch, parallel: parallel, config: config);
        final expected = ['second pwd\r', 'first whoami\r'];
        expect(input, parallel ? unorderedEquals(expected) : equals(expected));
        expect(
          chat.messages
              .where((m) => m.toolResult != null)
              .map((m) => m.toolResult!.toolCallId),
          ['b', 'a'],
        );
        expect(chat.messages.last.content, 'answer');
        expect(chat.reviewableBatch, isEmpty);
      });
    }

    test(
      'two commands for a single terminal require separate reviews',
      () async {
        final chat = await propose([
          request,
          AiToolCall(id: 'a', name: request.name, arguments: request.arguments),
        ]);
        expect(chat.reviewableBatch, isEmpty);
      },
    );

    test(
      'same titles never cause a command to follow the active pane',
      () async {
        final chat = await propose([request]);
        expect(chat.targetFor('b')?.displayName, 'same · t2');
        await chat.executeTerminalCommand(
          'b',
          controller: first,
          config: config,
        );
        expect(input, isEmpty);
        expect(
          chat.terminalCommands.single.status,
          AiTerminalCommandStatus.pending,
        );
        await chat.executeTerminalCommand(
          'b',
          controller: second,
          config: config,
        );
        expect(input, ['second pwd\r']);
        expect(
          chat.messages
              .singleWhere((m) => m.toolResult != null)
              .toolResult!
              .content,
          contains('"terminal_id":"t2"'),
        );
      },
    );

    test(
      'restoration and replacing a closed terminal cannot restore a grant',
      () async {
        final chat = await propose([request]);
        final restored = AiConversationController(
          initialConversation: chat.toEntry(scope: 'workspace'),
        );
        addTearDown(restored.dispose);
        expect(restored.targetFor('b'), isNull);
        await restored.executeTerminalCommand(
          'b',
          controller: second,
          config: config,
        );
        second.dispose();
        expect(chat.targetFor('b')?.controller, isNull);
        final replacement = AiTerminalBinding('t2', 'same', first);
        chat.toggleTerminal(replacement);
        expect(chat.attachedTerminals, isEmpty);
        await chat.executeTerminalCommand(
          'b',
          controller: first,
          config: config,
        );
        expect(input, isEmpty);
      },
    );

    test('an invalid target, repeated ID or disabled source rejects the entire response', () async {
      for (final invalid in [
        request,
        AiToolCall(
          id: 'c',
          name: request.name,
          arguments: {...request.arguments, 'terminal_id': 't3'},
        ),
        const AiToolCall(
          id: 'c',
          name: AiCapabilityRegistry.readContext,
          arguments: {
            'terminal_id': 't1',
            'source': 'recent_output',
            'explanation': 'Context',
          },
        ),
      ]) {
        final chat = await propose([request, invalid]);
        expect(chat.error, isNotNull);
        expect(chat.terminalCommands, isEmpty);
        expect(chat.messages.expand((m) => m.toolCalls), isEmpty);
      }
    });
  });

  test('a missing saved provider requires an explicit replacement', () async {
    const saved = AiConversationEntry(
      title: 'Saved conversation',
      scope: 'terminal',
      providerUuid: 'original',
      model: 'original-model',
    );
    const replacement = AiProviderEntry(
      uuid: 'replacement',
      name: 'Replacement',
      protocol: 'openai',
      baseUrl: 'https://example.test/v1',
      model: 'replacement-model',
      apiKey: 'replacement-key',
      config: {},
      active: true,
    );
    var sent = 0;
    final controller = AiConversationController(
      initialConversation: saved,
      client: _FakeAiProtocolClient((_) {
        sent += 1;
        return Stream.value(const AiTextDelta('answer'));
      }),
    );
    addTearDown(controller.dispose);

    controller.applyProviderCatalog([replacement], config);
    expect(controller.providerUnavailable, isTrue);
    expect(controller.providerUuid, 'original');
    expect(controller.currentModel, 'original-model');
    await controller.send('keep this draft', config: config);
    expect(sent, 0);
    expect(controller.messages, isEmpty);

    controller.selectProvider(replacement, config);
    expect(controller.providerUnavailable, isFalse);
    expect(controller.providerUuid, 'replacement');
    expect(controller.config.model, 'replacement-model');
    await controller.send('send after choosing');
    expect(sent, 1);
    expect(controller.messages.last.content, 'answer');
  });

  test('conversation appends streamed assistant text', () async {
    final controller = AiConversationController(
      client: _FakeAiProtocolClient(
        (_) =>
            Stream.fromIterable(const [AiTextDelta('hel'), AiTextDelta('lo')]),
      ),
    );
    addTearDown(controller.dispose);

    await controller.send('question', config: config);

    expect(controller.sending, isFalse);
    expect(controller.error, isNull);
    expect(controller.messages, hasLength(2));
    expect(controller.messages.first.role, AiChatRole.user);
    expect(controller.messages.first.content, 'question');
    expect(controller.messages.last.role, AiChatRole.assistant);
    expect(controller.messages.last.content, 'hello');
  });

  test(
    'editing a user message truncates later messages and regenerates',
    () async {
      var requestCount = 0;
      final requests = <List<AiChatMessage>>[];
      final controller = AiConversationController(
        client: _FakeAiProtocolClient((messages) {
          requests.add(messages);
          requestCount += 1;
          return Stream.value(AiTextDelta('answer $requestCount'));
        }),
      );
      addTearDown(controller.dispose);

      await controller.send('first question', config: config);
      await controller.send('follow-up', config: config);
      final createdAt = controller.messages.first.createdAt;

      expect(
        await controller.editUserMessage(0, 'edited question', config: config),
        isTrue,
      );

      expect(controller.messages, hasLength(2));
      expect(controller.messages.first.content, 'edited question');
      expect(controller.messages.first.createdAt, createdAt);
      expect(controller.messages.first.updatedAt, isNotNull);
      expect(controller.messages.last.content, 'answer 3');
      expect(controller.title, 'edited question');
      expect(
        requests.last
            .where((message) => message.role == AiChatRole.user)
            .map((message) => message.content),
        ['edited question'],
      );

      final snapshot = controller.toEntry(scope: 'terminal');
      expect(snapshot.messages.first.createdAt, createdAt);
      expect(snapshot.messages.first.updatedAt, isNotNull);
    },
  );

  test(
    'conversation generation can be stopped and keeps partial text',
    () async {
      final stream = StreamController<AiStreamEvent>();
      final controller = AiConversationController(
        client: _FakeAiProtocolClient((_) => stream.stream),
      );
      addTearDown(controller.dispose);
      addTearDown(stream.close);

      final sending = controller.send('question', config: config);
      await Future<void>.delayed(Duration.zero);
      stream.add(const AiTextDelta('partial answer'));
      await Future<void>.delayed(Duration.zero);

      expect(controller.sending, isTrue);
      expect(await controller.stopGenerating(), isTrue);
      await sending;

      expect(controller.sending, isFalse);
      expect(controller.stopping, isFalse);
      expect(controller.error, isNull);
      expect(controller.messages, hasLength(2));
      expect(controller.messages.last.content, 'partial answer');
      expect(await controller.stopGenerating(), isFalse);
    },
  );

  test('stopping generation removes an empty assistant placeholder', () async {
    final stream = StreamController<AiStreamEvent>();
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((_) => stream.stream),
    );
    addTearDown(controller.dispose);
    addTearDown(stream.close);

    final sending = controller.send('question', config: config);
    await Future<void>.delayed(Duration.zero);
    expect(await controller.stopGenerating(), isTrue);
    await sending;

    expect(controller.messages, hasLength(1));
    expect(controller.messages.single.role, AiChatRole.user);
  });

  test('preparing for close keeps partial output in a savable state', () async {
    final stream = StreamController<AiStreamEvent>();
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((_) => stream.stream),
    );
    addTearDown(controller.dispose);
    addTearDown(stream.close);

    final sending = controller.send('question', config: config);
    await Future<void>.delayed(Duration.zero);
    stream.add(const AiTextDelta('partial'));
    await Future<void>.delayed(Duration.zero);

    controller.prepareForClose();
    await sending;

    expect(controller.sending, isFalse);
    expect(controller.messages.last.content, 'partial');
    expect(controller.toEntry(scope: 'terminal').messages, hasLength(2));
  });

  test(
    'conversation reports configuration errors without adding messages',
    () async {
      final controller = AiConversationController(
        client: _FakeAiProtocolClient((_) => const Stream.empty()),
      );
      addTearDown(controller.dispose);

      await controller.send('question', config: const AiAssistantConfig());

      expect(controller.messages, isEmpty);
      expect(controller.error, 'Configure an AI model in Settings.');
    },
  );

  test(
    'conversation removes an empty assistant message after an error',
    () async {
      final controller = AiConversationController(
        client: _FakeAiProtocolClient(
          (_) => Stream.error(const AiProtocolException('provider failed')),
        ),
      );
      addTearDown(controller.dispose);

      await controller.send('question', config: config);

      expect(controller.sending, isFalse);
      expect(controller.error, 'provider failed');
      expect(controller.messages, hasLength(1));
      expect(controller.messages.single.role, AiChatRole.user);
    },
  );

  test(
    'conversation stores terminal tool calls for explicit approval',
    () async {
      final controller = AiConversationController(
        client: _FakeAiProtocolClient(
          (_) => Stream.value(
            const AiToolCall(
              id: 'tool-1',
              name: 'run_terminal_command',
              arguments: {
                'command': 'pwd',
                'explanation': 'Show the current working directory.',
              },
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);

      await controller.send(
        'where am I',
        config: config,
        capabilities: AiCapabilityRegistry.currentTerminal(),
      );

      expect(controller.terminalCommands, hasLength(1));
      expect(controller.terminalCommands.single.command, 'pwd');
      expect(
        controller.terminalCommands.single.explanation,
        'Show the current working directory.',
      );
      expect(
        controller.terminalCommands.single.status,
        AiTerminalCommandStatus.pending,
      );

      expect(controller.timeline, [
        isA<AiConversationMessageItem>(),
        isA<AiConversationMessageItem>(),
        isA<AiConversationCommandItem>(),
      ]);
      expect(controller.messages.last.toolCalls.single.id, 'tool-1');
      expect(
        controller.messages.last.content,
        'Show the current working directory.',
      );
    },
  );

  test('terminal result is returned to the model as a tool result', () async {
    var requestCount = 0;
    final requests = <List<AiChatMessage>>[];
    final controller = AiConversationController(
      terminalRunner: _ImmediateTerminalRunner(),
      client: _FakeAiProtocolClient((messages) {
        requests.add(messages);
        requestCount += 1;
        if (requestCount == 1) {
          return Stream.value(
            const AiToolCall(
              id: 'tool-1',
              name: 'run_terminal_command',
              arguments: {
                'command': 'pwd',
                'explanation': 'Show the current working directory.',
              },
            ),
          );
        }
        return Stream.value(const AiTextDelta('The command completed.'));
      }),
    );
    final terminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
      onInput: (_) {},
    );
    addTearDown(controller.dispose);
    addTearDown(terminal.dispose);

    await controller.send(
      'where am I',
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );
    await controller.executeTerminalCommand(
      'tool-1',
      controller: terminal,
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );

    final command = controller.terminalCommands.single;
    expect(command.status, AiTerminalCommandStatus.succeeded);
    expect(command.exitCode, 0);
    expect(command.output, '/tmp/project');
    expect(requests, hasLength(2));
    expect(
      requests.last.any((message) => message.toolCalls.isNotEmpty),
      isTrue,
    );
    final resultMessage = requests.last.singleWhere(
      (message) => message.role == AiChatRole.tool,
    );
    expect(resultMessage.toolResult?.toolCallId, 'tool-1');
    expect(resultMessage.toolResult?.content, contains('/tmp/project'));
    expect(controller.messages.last.content, 'The command completed.');
  });

  test('unintegrated terminal command is reported as submitted', () async {
    var requestCount = 0;
    final requests = <List<AiChatMessage>>[];
    final inputs = <String>[];
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((messages) {
        requests.add(messages);
        requestCount += 1;
        if (requestCount == 1) {
          return Stream.value(
            const AiToolCall(
              id: 'tool-submit',
              name: 'run_terminal_command',
              arguments: {
                'command': 'pwd',
                'explanation': 'Submit the command.',
              },
            ),
          );
        }
        return Stream.value(const AiTextDelta('The command was submitted.'));
      }),
    );
    final terminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
      onInput: inputs.add,
    );
    addTearDown(controller.dispose);
    addTearDown(terminal.dispose);

    await controller.send(
      'run it',
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );
    await controller.executeTerminalCommand(
      'tool-submit',
      controller: terminal,
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );

    final command = controller.terminalCommands.single;
    expect(command.status, AiTerminalCommandStatus.submitted);
    expect(command.exitCode, isNull);
    expect(command.output, isEmpty);
    expect(inputs, ['pwd\r']);
    final result = requests.last
        .singleWhere((message) => message.role == AiChatRole.tool)
        .toolResult!;
    expect(result.isError, isFalse);
    expect(result.content, contains('"submitted":true'));
    expect(result.content, contains('"result_tracked":false'));
  });

  test('multiple terminal commands submit only after every decision', () async {
    var requestCount = 0;
    final requests = <List<AiChatMessage>>[];
    final controller = AiConversationController(
      terminalRunner: _ImmediateTerminalRunner(),
      client: _FakeAiProtocolClient((messages) {
        requests.add(messages);
        requestCount += 1;
        if (requestCount == 1) {
          return Stream.fromIterable(const [
            AiToolCall(
              id: 'tool-1',
              name: 'run_terminal_command',
              arguments: {
                'command': 'pwd',
                'explanation': 'Show the current directory.',
              },
            ),
            AiToolCall(
              id: 'tool-2',
              name: 'run_terminal_command',
              arguments: {
                'command': 'git status',
                'explanation': 'Inspect repository status.',
              },
            ),
          ]);
        }
        return Stream.value(const AiTextDelta('Batch reviewed.'));
      }),
    );
    final terminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
      onInput: (_) {},
    );
    addTearDown(controller.dispose);
    addTearDown(terminal.dispose);

    await controller.send(
      'inspect',
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );
    await controller.executeTerminalCommand(
      'tool-1',
      controller: terminal,
      config: config,
    );

    expect(requestCount, 1);
    expect(
      controller.terminalCommands[0].status,
      AiTerminalCommandStatus.succeeded,
    );
    expect(
      controller.terminalCommands[1].status,
      AiTerminalCommandStatus.pending,
    );
    expect(
      controller.messages.where((message) => message.role == AiChatRole.tool),
      isEmpty,
    );

    await controller.send('do something else', config: config);
    expect(
      controller.messages.where((message) => message.role == AiChatRole.user),
      hasLength(1),
    );

    await controller.skipTerminalCommand('tool-2', config: config);

    expect(requestCount, 2);
    expect(
      controller.terminalCommands[1].status,
      AiTerminalCommandStatus.skipped,
    );
    final results = requests.last
        .where((message) => message.role == AiChatRole.tool)
        .map((message) => message.toolResult!)
        .toList(growable: false);
    expect(results.map((result) => result.toolCallId), ['tool-1', 'tool-2']);
    expect(results.first.isError, isFalse);
    expect(results.last.isError, isTrue);
    expect(results.last.content, contains('"skipped":true'));
    expect(controller.messages.last.content, 'Batch reviewed.');
  });

  test('running terminal commands can be cancelled', () async {
    var requestCount = 0;
    final runner = _CancellableTerminalRunner();
    final controller = AiConversationController(
      terminalRunner: runner,
      client: _FakeAiProtocolClient((_) {
        requestCount += 1;
        return requestCount == 1
            ? Stream.value(
                const AiToolCall(
                  id: 'tool-cancel',
                  name: 'run_terminal_command',
                  arguments: {
                    'command': 'sleep 30',
                    'explanation': 'Wait for completion.',
                  },
                ),
              )
            : const Stream.empty();
      }),
    );
    final terminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
      onInput: (_) {},
    );
    addTearDown(controller.dispose);
    addTearDown(terminal.dispose);

    await controller.send(
      'wait',
      config: config,
      capabilities: AiCapabilityRegistry.currentTerminal(terminal),
    );
    final execution = controller.executeTerminalCommand(
      'tool-cancel',
      controller: terminal,
      config: config,
    );
    await Future<void>.delayed(Duration.zero);

    final anotherTerminal = TerminalController(
      driver: MemoryTerminalDriver(columns: 80, rows: 24),
      onInput: (_) {},
    );
    addTearDown(anotherTerminal.dispose);
    expect(
      controller.ownsTerminalCommand('tool-cancel', anotherTerminal),
      isFalse,
    );
    expect(
      controller.cancelTerminalCommand(
        'tool-cancel',
        fromController: anotherTerminal,
      ),
      isFalse,
    );
    expect(controller.terminalCommands.single.cancellationRequested, isFalse);
    expect(controller.ownsTerminalCommand('tool-cancel', terminal), isTrue);
    expect(
      controller.cancelTerminalCommand('tool-cancel', fromController: terminal),
      isTrue,
    );
    expect(controller.terminalCommands.single.cancellationRequested, isTrue);
    await execution;

    expect(
      controller.terminalCommands.single.status,
      AiTerminalCommandStatus.cancelled,
    );
    expect(controller.terminalCommands.single.exitCode, 130);
    expect(controller.hasRunningTerminalCommand, isFalse);
    expect(controller.sending, isFalse);
    expect(requestCount, 2);
    expect(
      controller.messages
          .singleWhere((message) => message.role == AiChatRole.tool)
          .toolResult
          ?.content,
      contains('"cancelled":true'),
    );
  });

  test('conversation keeps terminal context on the originating turn', () async {
    late List<AiChatMessage> requestMessages;
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((messages) {
        requestMessages = messages;
        return const Stream.empty();
      }),
    );
    addTearDown(controller.dispose);

    await controller.send(
      'explain this',
      config: config,
      terminalContext: const AiTerminalContext(
        terminalLabel: 'server',
        attachments: [
          AiContextAttachment(
            kind: AiContextKind.recentOutput,
            label: 'Recent output',
            content: 'command failed',
          ),
        ],
      ),
    );

    final userMessage = requestMessages.singleWhere(
      (message) => message.role == AiChatRole.user,
    );
    expect(userMessage.content, 'explain this');
    expect(userMessage.requestContent, contains('command failed'));
    expect(controller.messages.first.context, contains('command failed'));
  });

  test('conversation context attachments can be disabled and restored', () {
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((_) => const Stream.empty()),
    );
    addTearDown(controller.dispose);

    controller.setContextKindEnabled(AiContextKind.recentOutput, false);
    expect(
      controller.isContextKindEnabled(AiContextKind.recentOutput),
      isFalse,
    );

    controller.restoreTerminalContext();
    expect(controller.isContextKindEnabled(AiContextKind.recentOutput), isTrue);
  });

  test('pending attachments move onto the submitted user message', () async {
    late List<AiChatMessage> requestMessages;
    final controller = AiConversationController(
      client: _FakeAiProtocolClient((messages) {
        requestMessages = messages;
        return const Stream.empty();
      }),
    );
    addTearDown(controller.dispose);
    const attachment = AiAttachment(
      id: 'file-1',
      name: 'notes.txt',
      mimeType: 'text/plain',
      size: 5,
      kind: AiAttachmentKind.text,
      text: 'notes',
    );

    expect(controller.addAttachments(const [attachment]), isNull);
    await controller.send('', config: config);

    expect(controller.pendingAttachments, isEmpty);
    expect(controller.messages.first.attachments, [attachment]);
    expect(
      requestMessages
          .singleWhere((message) => message.role == AiChatRole.user)
          .attachments,
      [attachment],
    );
  });

  test('conversation snapshot restores messages and command blocks', () {
    const entry = AiConversationEntry(
      uuid: '01979f62-8548-7000-8000-000000000001',
      title: 'Inspect service',
      scope: 'terminal',
      messages: [
        AiMessageEntry(
          uuid: '01979f62-8548-7000-8000-000000000002',
          role: 'assistant',
          content: 'I will inspect the service.',
          sequence: 0,
          toolCalls: [
            {
              'id': 'tool-1',
              'name': 'run_terminal_command',
              'arguments': {
                'command': 'systemctl status app',
                'explanation': 'Inspect the service status.',
              },
            },
          ],
        ),
      ],
      commandBlocks: [
        AiCommandBlockEntry(
          uuid: '01979f62-8548-7000-8000-000000000003',
          toolCallId: 'tool-1',
          command: 'systemctl status app',
          explanation: 'Inspect the service status.',
          status: 'succeeded',
          sequence: 1,
          output: 'active',
          exitCode: 0,
        ),
      ],
    );
    final controller = AiConversationController(initialConversation: entry);
    addTearDown(controller.dispose);

    expect(controller.persistenceId, entry.uuid);
    expect(controller.title, 'Inspect service');
    expect(controller.messages.single.persistenceId, isNotNull);
    expect(controller.messages.single.toolCalls.single.id, 'tool-1');
    expect(controller.terminalCommands.single.persistenceId, isNotNull);
    expect(
      controller.terminalCommands.single.status,
      AiTerminalCommandStatus.succeeded,
    );
    expect(controller.terminalCommands.single.output, 'active');

    final snapshot = controller.toEntry(scope: 'terminal');
    expect(snapshot.uuid, entry.uuid);
    expect(snapshot.messages.single.toolCalls.single['id'], 'tool-1');
    expect(snapshot.commandBlocks.single.exitCode, 0);

    controller.clear();
    expect(controller.persistenceId, isNull);
    expect(controller.messages, isEmpty);
    expect(controller.terminalCommands, isEmpty);

    expect(
      controller.addAttachments(const [
        AiAttachment(
          id: 'pending',
          name: 'pending.txt',
          mimeType: 'text/plain',
          size: 4,
          kind: AiAttachmentKind.text,
          text: 'test',
        ),
      ]),
      isNull,
    );
    expect(controller.load(entry), isTrue);
    expect(controller.persistenceId, entry.uuid);
    expect(controller.pendingAttachments, isEmpty);
  });
}

class _FakeAiProtocolClient extends AiProtocolClient {
  _FakeAiProtocolClient(this.handler);
  late AiCapabilityRegistry lastCapabilities;

  final Stream<AiStreamEvent> Function(List<AiChatMessage> messages) handler;

  @override
  Stream<AiStreamEvent> streamCompletion({
    required AiAssistantConfig config,
    required List<AiChatMessage> messages,
    AiCapabilityRegistry capabilities = const AiCapabilityRegistry.empty(),
  }) {
    lastCapabilities = capabilities;
    return handler(messages);
  }
}

class _ImmediateTerminalRunner extends AiTerminalCommandRunner {
  @override
  Future<AiTerminalExecutionResult> run({
    required TerminalController controller,
    required String command,
  }) async {
    final startedAt = DateTime.now();
    return AiTerminalExecutionResult(
      output: command == 'pwd' ? '/tmp/project' : '',
      exitCode: 0,
      startedAt: startedAt,
      finishedAt: DateTime.now(),
    );
  }
}

class _CancellableTerminalRunner extends AiTerminalCommandRunner {
  final Completer<AiTerminalExecutionResult> _result = Completer();
  DateTime? _startedAt;

  @override
  Future<AiTerminalExecutionResult> run({
    required TerminalController controller,
    required String command,
  }) {
    _startedAt = DateTime.now();
    return _result.future;
  }

  @override
  bool cancel(TerminalController controller) {
    if (_result.isCompleted) {
      return false;
    }
    final startedAt = _startedAt ?? DateTime.now();
    _result.complete(
      AiTerminalExecutionResult(
        output: '',
        exitCode: 130,
        startedAt: startedAt,
        finishedAt: DateTime.now(),
        cancelled: true,
      ),
    );
    return true;
  }
}
