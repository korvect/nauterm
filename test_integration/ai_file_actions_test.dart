import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/ai/ai_capabilities.dart';
import 'package:nauterm/ai/ai_client.dart';
import 'package:nauterm/ai/ai_config.dart';
import 'package:nauterm/ai/ai_conversation.dart';
import 'package:nauterm/terminal/terminal_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AiCapabilityRegistry.load);
  const config = AiAssistantConfig(model: 'test-model', apiKey: 'fixture');
  for (final stale in [false, true]) {
    test(
      'file edits require approval and the reviewed contents (stale=$stale)',
      () async {
        final dir = await Directory.systemTemp.createTemp('nauterm-ai-');
        addTearDown(() => dir.delete(recursive: true));
        final file = await File('${dir.path}/sample.conf').writeAsString('a=1');
        final chat = AiConversationController(client: _ProposeEdit());
        addTearDown(chat.dispose);
        await chat.send(
          'Update sample.conf',
          config: config,
          capabilities: const AiCapabilityRegistry.empty().withActions({
            'write_sftp_text': (args, cancelled) async {
              await executeAssistantLocalFile({
                'directory': dir.path,
                'action': 'write',
                'name': args['name'],
                'before': args['before'],
                'after': args['after'],
              });
              return {'ok': true};
            },
          }),
        );
        expect(chat.canApprove('edit'), isTrue);
        expect(await file.readAsString(), 'a=1');
        if (stale) await file.writeAsString('manual edit');
        await chat.approveAction('edit', config: config);
        expect(
          chat.messages
              .singleWhere((m) => m.toolResult != null)
              .toolResult!
              .isError,
          stale,
        );
        expect(
          await executeAssistantLocalFile({
            'directory': dir.path,
            'action': 'read',
            'name': 'sample.conf',
          }),
          stale ? 'manual edit' : 'a=2',
        );
        await expectLater(
          executeAssistantLocalFile({
            'directory': dir.path,
            'action': 'write',
            'name': 'sample.conf',
            'after': 'overwrite',
          }),
          throwsStateError,
        );
        expect(await file.readAsString(), stale ? 'manual edit' : 'a=2');
      },
    );
  }
}

class _ProposeEdit extends AiProtocolClient {
  @override
  Stream<AiStreamEvent> streamCompletion({
    required AiAssistantConfig config,
    required List<AiChatMessage> messages,
    AiCapabilityRegistry capabilities = const AiCapabilityRegistry.empty(),
  }) async* {
    if (messages.last.role == AiChatRole.tool) {
      yield const AiTextDelta('Reviewed');
      return;
    }
    yield const AiToolCall(
      id: 'edit',
      name: 'write_sftp_text',
      arguments: {
        'pane': 'left',
        'scope': 'local fixture',
        'name': 'sample.conf',
        'before': 'a=1',
        'after': 'a=2',
        'explanation': 'Update the requested setting.',
      },
    );
  }
}
