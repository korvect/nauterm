import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';

import 'package:anthropic_sdk_dart/anthropic_sdk_dart.dart' as anthropic;
import 'package:googleai_dart/googleai_dart.dart' as google;
import 'package:http/io_client.dart';
import 'package:ollama_dart/ollama_dart.dart' as ollama;
import 'package:openai_dart/openai_dart.dart' as openai;

import 'ai_capabilities.dart';
import 'ai_config.dart';
import 'ai_attachment.dart';

enum AiChatRole { system, user, assistant, tool }

sealed class AiStreamEvent {
  const AiStreamEvent();
}

class AiTextDelta extends AiStreamEvent {
  const AiTextDelta(this.text);

  final String text;
}

/// Provider-specific history to retain alongside the displayed message.
class AiProviderMetadata extends AiStreamEvent {
  const AiProviderMetadata(this.metadata);

  final Map<String, Object?> metadata;
}

class AiToolCall extends AiStreamEvent {
  const AiToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final Map<String, Object?> arguments;

  String get reviewText {
    if (terminalCommand case final command?) {
      return command.replaceAll('\r\n', '\n').trim();
    }
    final fields = SplayTreeMap<String, Object?>.of(arguments)
      ..remove('explanation');
    return '$name\n${const JsonEncoder.withIndent('  ').convert(fields)}';
  }

  String? get terminalCommand {
    if (name != AiCapabilityRegistry.runCommand) {
      return null;
    }
    return _nonEmptyString(arguments['command']);
  }

  String? get terminalCommandExplanation {
    if (name != AiCapabilityRegistry.runCommand) {
      return null;
    }
    return _nonEmptyString(arguments['explanation']);
  }
}

class AiChatMessage {
  const AiChatMessage({
    this.persistenceId,
    required this.role,
    required this.content,
    this.context = '',
    this.sequence = 0,
    this.toolCalls = const [],
    this.toolResult,
    this.attachments = const [],
    this.providerMetadata = const {},
    this.createdAt,
    this.updatedAt,
  });

  final String? persistenceId;
  final AiChatRole role;
  final String content;
  final String context;
  final int sequence;
  final List<AiToolCall> toolCalls;
  final AiToolResult? toolResult;
  final List<AiAttachment> attachments;
  final Map<String, Object?> providerMetadata;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get requestContent {
    final trimmedContext = context.trim();
    if (trimmedContext.isEmpty) {
      return content;
    }
    return '$content\n\n$trimmedContext';
  }

  AiChatMessage copyWith({
    String? content,
    List<AiToolCall>? toolCalls,
    AiToolResult? toolResult,
    List<AiAttachment>? attachments,
    Map<String, Object?>? providerMetadata,
    DateTime? updatedAt,
  }) {
    return AiChatMessage(
      persistenceId: persistenceId,
      role: role,
      content: content ?? this.content,
      context: context,
      sequence: sequence,
      toolCalls: toolCalls ?? this.toolCalls,
      toolResult: toolResult ?? this.toolResult,
      attachments: attachments ?? this.attachments,
      providerMetadata: providerMetadata ?? this.providerMetadata,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class AiToolResult {
  const AiToolResult({
    required this.toolCallId,
    required this.name,
    required this.content,
    this.isError = false,
  });

  final String toolCallId;
  final String name;
  final String content;
  final bool isError;
}

class AiProtocolException implements Exception {
  const AiProtocolException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

typedef AiHttpClientFactory = HttpClient Function();

class AiProtocolClient {
  AiProtocolClient({AiHttpClientFactory? httpClientFactory})
    : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final AiHttpClientFactory _httpClientFactory;

  Stream<AiStreamEvent> streamCompletion({
    required AiAssistantConfig config,
    required List<AiChatMessage> messages,
    AiCapabilityRegistry capabilities = const AiCapabilityRegistry.empty(),
  }) {
    HttpClient? activeClient;
    return _cancellableStream(
      source: () {
        final client = _httpClientFactory();
        activeClient = client;
        client.connectionTimeout = const Duration(seconds: 20);
        return switch (config.protocol) {
          AiApiProtocol.openAi => _streamOpenAi(
            client,
            config,
            messages,
            capabilities: capabilities,
          ),
          AiApiProtocol.anthropic => _streamAnthropic(
            client,
            config,
            messages,
            capabilities: capabilities,
          ),
          AiApiProtocol.google => _streamGoogle(
            client,
            config,
            messages,
            capabilities: capabilities,
          ),
          AiApiProtocol.ollama => _streamOllama(
            client,
            config,
            messages,
            capabilities: capabilities,
          ),
        };
      },
      abort: () => activeClient?.close(force: true),
    );
  }

  Stream<AiStreamEvent> _streamOpenAi(
    HttpClient client,
    AiAssistantConfig config,
    List<AiChatMessage> messages, {
    required AiCapabilityRegistry capabilities,
  }) async* {
    final toolCalls = <int, _ToolCallAccumulator>{};
    final httpClient = IOClient(client);
    final sdk = openai.OpenAIClient(
      config: openai.OpenAIConfig(
        authProvider: openai.ApiKeyProvider(config.apiKey.trim()),
        baseUrl: config.baseUrl.trim(),
        retryPolicy: const openai.RetryPolicy(maxRetries: 0),
      ),
      httpClient: httpClient,
      streamClientFactory: () => httpClient,
    );
    try {
      final request = openai.ChatCompletionCreateRequest.fromJson(
        <String, dynamic>{
          'model': config.model.trim(),
          'messages': [for (final message in messages) _openAiMessage(message)],
          if (config.maxTokens != null) 'max_tokens': config.maxTokens,
          if (config.temperature != null) 'temperature': config.temperature,
          if (!capabilities.isEmpty)
            'tools': capabilities.definitions(config.protocol),
        },
      );
      await for (final event in sdk.chat.completions.createStream(request)) {
        final text = event.textDelta;
        if (text != null && text.isNotEmpty) yield AiTextDelta(text);
        for (final choice in event.choices ?? const []) {
          for (final toolCall in choice.delta.toolCalls ?? const []) {
            final accumulator = _toolAccumulator(toolCalls, toolCall.index);
            accumulator.id += toolCall.id ?? '';
            accumulator.name += toolCall.function?.name ?? '';
            accumulator.arguments += toolCall.function?.arguments ?? '';
            accumulator.checkSize();
          }
        }
      }
      yield* _toolCallEvents(toolCalls);
    } on openai.ApiException catch (error) {
      throw AiProtocolException(error.message, statusCode: error.statusCode);
    } finally {
      sdk.close();
      httpClient.close();
      client.close(force: true);
    }
  }

  Stream<AiStreamEvent> _streamAnthropic(
    HttpClient client,
    AiAssistantConfig config,
    List<AiChatMessage> messages, {
    required AiCapabilityRegistry capabilities,
  }) async* {
    final toolCalls = <int, _ToolCallAccumulator>{};
    final httpClient = IOClient(client);
    final sdk = anthropic.AnthropicClient(
      config: anthropic.AnthropicConfig(
        baseUrl: _withoutTrailingVersion(config.baseUrl),
        authProvider: anthropic.ApiKeyProvider(config.apiKey.trim()),
        retryPolicy: const anthropic.RetryPolicy(maxRetries: 0),
      ),
      httpClient: httpClient,
    );
    try {
      final system = messages
          .where((message) => message.role == AiChatRole.system)
          .map((message) => message.content)
          .where((content) => content.trim().isNotEmpty)
          .join('\n\n');
      final request = anthropic.MessageCreateRequest.fromJson(<String, dynamic>{
        'model': config.model.trim(),
        'max_tokens': config.maxTokens ?? 4096,
        if (system.isNotEmpty) 'system': system,
        'messages': _anthropicMessages(messages),
        if (!capabilities.isEmpty)
          'tools': capabilities.definitions(config.protocol),
      });
      await for (final event in sdk.messages.createStream(request)) {
        if (event is anthropic.ContentBlockStartEvent &&
            event.contentBlock is anthropic.ToolUseBlock) {
          final block = event.contentBlock as anthropic.ToolUseBlock;
          final accumulator = _toolAccumulator(toolCalls, event.index);
          accumulator.id = block.id;
          accumulator.name = block.name;
          if (block.input.isNotEmpty) {
            accumulator.arguments = jsonEncode(block.input);
          }
        }
        if (event is anthropic.ContentBlockDeltaEvent) {
          final delta = event.delta;
          if (delta is anthropic.TextDelta && delta.text.isNotEmpty) {
            yield AiTextDelta(delta.text);
          } else if (delta is anthropic.InputJsonDelta) {
            final partial = _toolAccumulator(toolCalls, event.index);
            partial.arguments += delta.partialJson;
            partial.checkSize();
          }
        }
      }
      yield* _toolCallEvents(toolCalls);
    } on anthropic.ApiException catch (error) {
      throw AiProtocolException(error.message, statusCode: error.statusCode);
    } finally {
      sdk.close();
      httpClient.close();
      client.close(force: true);
    }
  }

  Stream<AiStreamEvent> _streamGoogle(
    HttpClient client,
    AiAssistantConfig config,
    List<AiChatMessage> messages, {
    required AiCapabilityRegistry capabilities,
  }) async* {
    final httpClient = IOClient(client);
    final sdk = google.GoogleAIClient(
      config: google.GoogleAIConfig(
        baseUrl: _withoutTrailingVersion(config.baseUrl),
        apiMode: google.ApiMode.googleAI,
        apiVersion: google.ApiVersion.v1beta,
        authProvider: google.ApiKeyProvider(config.apiKey.trim()),
        retryPolicy: const google.RetryPolicy(maxRetries: 0),
      ),
      httpClient: httpClient,
    );
    try {
      final request = google.GenerateContentRequest.fromJson(
        _googleRequest(messages, config, capabilities),
      );
      var toolIndex = 0;
      final toolIdPrefix = 'google-${DateTime.now().microsecondsSinceEpoch}';
      final parts = <Map<String, dynamic>>[];
      await for (final event in sdk.models.streamGenerateContent(
        model: config.model.trim(),
        request: request,
      )) {
        final content = event.candidates?.firstOrNull?.content;
        if (content == null || content.parts.isEmpty) continue;
        final chunkParts = [for (final part in content.parts) part.toJson()];
        // Retain each returned part, including signature-only chunks. Joining
        // parts can detach a thought signature from its original position.
        parts.addAll(chunkParts);
        yield AiProviderMetadata({
          'google': {'parts': List<Map<String, dynamic>>.unmodifiable(parts)},
        });
        for (final json in chunkParts) {
          final text = json['text'];
          if (json['thought'] != true && text is String && text.isNotEmpty) {
            yield AiTextDelta(text);
          }
          final call = _nestedMap(json['functionCall']);
          final name = _nonEmptyString(call?['name']);
          if (name != null) {
            yield AiToolCall(
              id:
                  _nonEmptyString(call?['id']) ??
                  '$toolIdPrefix-${toolIndex++}',
              name: name,
              arguments: (_nestedMap(call?['args']) ?? const {}),
            );
          }
        }
      }
    } on google.ApiException catch (error) {
      throw AiProtocolException(error.message, statusCode: error.statusCode);
    } finally {
      sdk.close();
      httpClient.close();
      client.close(force: true);
    }
  }

  Stream<AiStreamEvent> _streamOllama(
    HttpClient client,
    AiAssistantConfig config,
    List<AiChatMessage> messages, {
    required AiCapabilityRegistry capabilities,
  }) async* {
    final httpClient = IOClient(client);
    final apiKey = config.apiKey.trim();
    final sdk = ollama.OllamaClient(
      config: ollama.OllamaConfig(
        baseUrl: config.baseUrl.trim(),
        authProvider: apiKey.isEmpty
            ? null
            : ollama.BearerTokenProvider(apiKey),
        retryPolicy: const ollama.RetryPolicy(maxRetries: 0),
      ),
      httpClient: httpClient,
    );
    try {
      final request = ollama.ChatRequest.fromJson(
        _ollamaRequest(messages, config, capabilities),
      );
      var toolIndex = 0;
      final toolIdPrefix = 'ollama-${DateTime.now().microsecondsSinceEpoch}';
      await for (final event in sdk.chat.createStream(request: request)) {
        final message = event.message;
        final text = message?.content;
        if (text != null && text.isNotEmpty) yield AiTextDelta(text);
        for (final call in message?.toolCalls ?? const []) {
          final function = call.function;
          if (function != null) {
            yield AiToolCall(
              id: '$toolIdPrefix-${toolIndex++}',
              name: function.name,
              arguments: function.arguments ?? const {},
            );
          }
        }
      }
    } on ollama.ApiException catch (error) {
      throw AiProtocolException(error.message, statusCode: error.statusCode);
    } finally {
      sdk.close();
      httpClient.close();
      client.close(force: true);
    }
  }
}

Stream<AiStreamEvent> _toolCallEvents(
  Map<int, _ToolCallAccumulator> toolCalls,
) async* {
  for (final entry
      in toolCalls.entries.toList()
        ..sort((left, right) => left.key.compareTo(right.key))) {
    yield entry.value.toEvent();
  }
}

Map<String, dynamic> _googleRequest(
  List<AiChatMessage> messages,
  AiAssistantConfig config,
  AiCapabilityRegistry capabilities,
) {
  final generationConfig = <String, dynamic>{
    if (config.maxTokens != null) 'maxOutputTokens': config.maxTokens,
    if (config.temperature != null) 'temperature': config.temperature,
  };
  final system = messages
      .where((message) => message.role == AiChatRole.system)
      .map((message) => message.requestContent)
      .where((content) => content.trim().isNotEmpty)
      .join('\n\n');
  return <String, dynamic>{
    'contents': _googleContents(messages),
    if (system.isNotEmpty)
      'systemInstruction': <String, dynamic>{
        'parts': [
          <String, dynamic>{'text': system},
        ],
      },
    if (generationConfig.isNotEmpty) 'generationConfig': generationConfig,
    if (!capabilities.isEmpty)
      'tools': capabilities.definitions(config.protocol),
  };
}

List<Map<String, dynamic>>? _googleParts(AiChatMessage message) {
  if (message.role != AiChatRole.assistant) return null;
  final parts = _nestedMap(message.providerMetadata['google'])?['parts'];
  if (parts is! List || parts.isEmpty || parts.any((part) => part is! Map)) {
    return null;
  }
  return [for (final part in parts) Map<String, dynamic>.from(part as Map)];
}

List<Map<String, dynamic>> _googleContents(List<AiChatMessage> messages) {
  final callIds = <String, String?>{};
  for (final message in messages) {
    final parts = _googleParts(message);
    if (parts == null) continue;
    final calls = [for (final part in parts) ?_nestedMap(part['functionCall'])];
    for (
      var index = 0;
      index < calls.length && index < message.toolCalls.length;
      index++
    ) {
      callIds[message.toolCalls[index].id] = _nonEmptyString(
        calls[index]['id'],
      );
    }
  }
  final contents = <Map<String, dynamic>>[];
  var previousWasToolResult = false;
  for (final message in messages) {
    if (message.role == AiChatRole.system) continue;
    final content = _googleMessage(message, callIds);
    final isToolResult = message.toolResult != null;
    if (isToolResult && previousWasToolResult) {
      (contents.last['parts'] as List).addAll(content['parts'] as List);
    } else {
      contents.add(content);
    }
    previousWasToolResult = isToolResult;
  }
  return contents;
}

Map<String, dynamic> _googleMessage(
  AiChatMessage message,
  Map<String, String?> callIds,
) {
  final result = message.toolResult;
  if (result != null) {
    final callId = callIds.containsKey(result.toolCallId)
        ? callIds[result.toolCallId]
        : result.toolCallId;
    return <String, dynamic>{
      'role': 'user',
      'parts': [
        <String, dynamic>{
          'functionResponse': <String, dynamic>{
            if (callId != null && callId.isNotEmpty) 'id': callId,
            'name': result.name,
            'response': <String, dynamic>{
              'content': result.content,
              if (result.isError) 'is_error': true,
            },
          },
        },
      ],
    };
  }
  final parts = _googleParts(message);
  if (parts != null) return {'role': 'model', 'parts': parts};
  return <String, dynamic>{
    'role': message.role == AiChatRole.assistant ? 'model' : 'user',
    'parts': [
      if (message.requestContent.isNotEmpty)
        <String, dynamic>{'text': message.requestContent},
      for (final attachment in message.attachments)
        if (attachment.kind == AiAttachmentKind.text)
          <String, dynamic>{'text': _textAttachmentContent(attachment)}
        else
          <String, dynamic>{
            'inlineData': <String, dynamic>{
              'mimeType': attachment.mimeType,
              'data': attachment.base64Data,
            },
          },
      for (final call in message.toolCalls)
        <String, dynamic>{
          'functionCall': <String, dynamic>{
            if (call.id.isNotEmpty) 'id': call.id,
            'name': call.name,
            'args': call.arguments,
          },
        },
    ],
  };
}

Map<String, dynamic> _ollamaRequest(
  List<AiChatMessage> messages,
  AiAssistantConfig config,
  AiCapabilityRegistry capabilities,
) {
  final options = <String, dynamic>{
    if (config.maxTokens != null) 'num_predict': config.maxTokens,
    if (config.temperature != null) 'temperature': config.temperature,
  };
  return <String, dynamic>{
    'model': config.model.trim(),
    'messages': [for (final message in messages) _ollamaMessage(message)],
    if (options.isNotEmpty) 'options': options,
    if (!capabilities.isEmpty)
      'tools': capabilities.definitions(config.protocol),
  };
}

Map<String, dynamic> _ollamaMessage(AiChatMessage message) {
  final result = message.toolResult;
  if (result != null) {
    return <String, dynamic>{'role': 'tool', 'content': result.content};
  }
  final textAttachments = message.attachments
      .where((attachment) => attachment.kind == AiAttachmentKind.text)
      .map(_textAttachmentContent);
  return <String, dynamic>{
    'role': message.role.name,
    'content': [
      message.requestContent,
      ...textAttachments,
    ].where((part) => part.isNotEmpty).join('\n\n'),
    if (message.attachments.any(
      (attachment) => attachment.kind == AiAttachmentKind.image,
    ))
      'images': [
        for (final attachment in message.attachments)
          if (attachment.kind == AiAttachmentKind.image) attachment.base64Data,
      ],
    if (message.toolCalls.isNotEmpty)
      'tool_calls': [
        for (final call in message.toolCalls)
          <String, dynamic>{
            'function': <String, dynamic>{
              'name': call.name,
              'arguments': call.arguments,
            },
          },
      ],
  };
}

String _withoutTrailingVersion(String baseUrl) => baseUrl
    .trim()
    .replaceFirst(RegExp(r'/v\d+(?:beta\d*)?/?$'), '')
    .replaceFirst(RegExp(r'/+$'), '');

Stream<T> _cancellableStream<T>({
  required Stream<T> Function() source,
  required void Function() abort,
}) {
  StreamSubscription<T>? sourceSubscription;
  late final StreamController<T> controller;
  controller = StreamController<T>(
    sync: true,
    onListen: () {
      try {
        sourceSubscription = source().listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
      } on Object catch (error, stackTrace) {
        controller.addError(error, stackTrace);
        unawaited(controller.close());
      }
    },
    onPause: () => sourceSubscription?.pause(),
    onResume: () => sourceSubscription?.resume(),
    onCancel: () async {
      abort();
      try {
        await sourceSubscription?.cancel();
      } on Object {
        // Aborting an in-flight request completes its pending I/O with an
        // exception, which is expected after the consumer cancels the stream.
      }
    },
  );
  return controller.stream;
}

Map<String, Object?> _openAiMessage(AiChatMessage message) {
  final toolResult = message.toolResult;
  if (toolResult != null) {
    return <String, Object?>{
      'role': 'tool',
      'tool_call_id': toolResult.toolCallId,
      'content': toolResult.content,
    };
  }
  if (message.role == AiChatRole.user && message.attachments.isNotEmpty) {
    return <String, Object?>{
      'role': 'user',
      'content': <Object?>[
        if (message.requestContent.isNotEmpty)
          <String, Object?>{'type': 'text', 'text': message.requestContent},
        for (final attachment in message.attachments)
          if (attachment.kind == AiAttachmentKind.text)
            <String, Object?>{
              'type': 'text',
              'text': _textAttachmentContent(attachment),
            }
          else
            <String, Object?>{
              'type': 'image_url',
              'image_url': <String, Object?>{
                'url':
                    'data:${attachment.mimeType};base64,${attachment.base64Data}',
              },
            },
      ],
    };
  }
  return <String, Object?>{
    'role': message.role.name,
    'content': message.toolCalls.isNotEmpty && message.content.isEmpty
        ? null
        : message.requestContent,
    if (message.toolCalls.isNotEmpty)
      'tool_calls': [
        for (final toolCall in message.toolCalls)
          <String, Object?>{
            'id': toolCall.id,
            'type': 'function',
            'function': <String, Object?>{
              'name': toolCall.name,
              'arguments': jsonEncode(toolCall.arguments),
            },
          },
      ],
  };
}

Map<String, Object?> _anthropicMessage(AiChatMessage message) {
  final toolResult = message.toolResult;
  if (toolResult != null) {
    return <String, Object?>{
      'role': 'user',
      'content': <Object?>[
        <String, Object?>{
          'type': 'tool_result',
          'tool_use_id': toolResult.toolCallId,
          'content': toolResult.content,
          if (toolResult.isError) 'is_error': true,
        },
      ],
    };
  }
  if (message.role == AiChatRole.user && message.attachments.isNotEmpty) {
    return <String, Object?>{
      'role': 'user',
      'content': <Object?>[
        if (message.requestContent.isNotEmpty)
          <String, Object?>{'type': 'text', 'text': message.requestContent},
        for (final attachment in message.attachments)
          if (attachment.kind == AiAttachmentKind.text)
            <String, Object?>{
              'type': 'text',
              'text': _textAttachmentContent(attachment),
            }
          else
            <String, Object?>{
              'type': 'image',
              'source': <String, Object?>{
                'type': 'base64',
                'media_type': attachment.mimeType,
                'data': attachment.base64Data,
              },
            },
      ],
    };
  }
  if (message.toolCalls.isEmpty) {
    return <String, Object?>{
      'role': message.role.name,
      'content': message.requestContent,
    };
  }
  return <String, Object?>{
    'role': 'assistant',
    'content': <Object?>[
      if (message.content.isNotEmpty)
        <String, Object?>{'type': 'text', 'text': message.content},
      for (final toolCall in message.toolCalls)
        <String, Object?>{
          'type': 'tool_use',
          'id': toolCall.id,
          'name': toolCall.name,
          'input': toolCall.arguments,
        },
    ],
  };
}

List<Map<String, Object?>> _anthropicMessages(
  Iterable<AiChatMessage> messages,
) {
  final encoded = <Map<String, Object?>>[];
  List<Object?>? toolResults;

  void flushToolResults() {
    final results = toolResults;
    if (results == null || results.isEmpty) {
      return;
    }
    encoded.add(<String, Object?>{'role': 'user', 'content': results});
    toolResults = null;
  }

  for (final message in messages) {
    if (message.role == AiChatRole.system) {
      continue;
    }
    final toolResult = message.toolResult;
    if (toolResult != null) {
      (toolResults ??= <Object?>[]).add(<String, Object?>{
        'type': 'tool_result',
        'tool_use_id': toolResult.toolCallId,
        'content': <Object?>[
          <String, Object?>{'type': 'text', 'text': toolResult.content},
        ],
        if (toolResult.isError) 'is_error': true,
      });
      continue;
    }
    flushToolResults();
    encoded.add(_anthropicMessage(message));
  }
  flushToolResults();
  return encoded;
}

String _textAttachmentContent(AiAttachment attachment) {
  return jsonEncode(<String, Object?>{
    'type': 'text_attachment',
    'name': attachment.name,
    'mime_type': attachment.mimeType,
    'content': attachment.text ?? '',
  });
}

_ToolCallAccumulator _toolAccumulator(
  Map<int, _ToolCallAccumulator> calls,
  int index,
) {
  if (index < 0 ||
      index > 4096 ||
      (calls.length >= 16 && !calls.containsKey(index))) {
    throw const AiProtocolException('ai.error.invalidTool');
  }
  return calls.putIfAbsent(index, _ToolCallAccumulator.new);
}

class _ToolCallAccumulator {
  String id = '';
  String name = '';
  String arguments = '';

  void checkSize() {
    if (id.length > 256 || name.length > 128 || arguments.length > 65536) {
      throw const AiProtocolException('ai.error.invalidTool');
    }
  }

  AiToolCall toEvent() {
    checkSize();
    if (name.isEmpty || id.trim().isEmpty) {
      throw const AiProtocolException('ai.error.invalidTool');
    }
    try {
      return AiToolCall(id: id, name: name, arguments: _jsonMap(arguments));
    } on FormatException {
      throw const AiProtocolException('ai.error.invalidTool');
    }
  }
}

Map<String, Object?> _jsonMap(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! Map) {
    throw const FormatException('Expected a JSON object.');
  }
  return decoded.cast<String, Object?>();
}

Map<String, Object?>? _nestedMap(Object? value) {
  return value is Map ? value.cast<String, Object?>() : null;
}

String? _nonEmptyString(Object? value) {
  if (value is! String || value.isEmpty) {
    return null;
  }
  return value;
}
