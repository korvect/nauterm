import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../terminal/terminal_controller.dart';
import '../data/nauterm_data_store.dart';
import 'ai_attachment.dart';
import 'ai_capabilities.dart';
import 'ai_client.dart';
import 'ai_config.dart';
import 'ai_context.dart';
import 'ai_terminal_runner.dart';

enum AiTerminalCommandStatus {
  pending,
  running,
  submitted,
  succeeded,
  failed,
  cancelled,
  skipped,
}

sealed class AiConversationItem {
  const AiConversationItem(this.sequence);

  final int sequence;
}

class AiConversationMessageItem extends AiConversationItem {
  AiConversationMessageItem(this.message) : super(message.sequence);

  final AiChatMessage message;
}

class AiConversationCommandItem extends AiConversationItem {
  AiConversationCommandItem(this.command) : super(command.sequence);

  final AiTerminalCommand command;
}

const Object _preserveCommandValue = Object();

class AiTerminalCommand {
  const AiTerminalCommand({
    this.persistenceId,
    required this.id,
    required this.command,
    required this.explanation,
    this.status = AiTerminalCommandStatus.pending,
    this.sequence = 0,
    this.output,
    this.exitCode,
    this.error,
    this.startedAt,
    this.finishedAt,
    this.cancellationRequested = false,
  });

  final String? persistenceId;
  final String id;
  final String command;
  final String explanation;
  final AiTerminalCommandStatus status;
  final int sequence;
  final String? output;
  final int? exitCode;
  final String? error;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final bool cancellationRequested;

  AiTerminalCommand copyWith({
    AiTerminalCommandStatus? status,
    Object? output = _preserveCommandValue,
    Object? exitCode = _preserveCommandValue,
    Object? error = _preserveCommandValue,
    Object? startedAt = _preserveCommandValue,
    Object? finishedAt = _preserveCommandValue,
    bool? cancellationRequested,
  }) {
    return AiTerminalCommand(
      persistenceId: persistenceId,
      id: id,
      command: command,
      explanation: explanation,
      status: status ?? this.status,
      sequence: sequence,
      output: identical(output, _preserveCommandValue)
          ? this.output
          : output as String?,
      exitCode: identical(exitCode, _preserveCommandValue)
          ? this.exitCode
          : exitCode as int?,
      error: identical(error, _preserveCommandValue)
          ? this.error
          : error as String?,
      startedAt: identical(startedAt, _preserveCommandValue)
          ? this.startedAt
          : startedAt as DateTime?,
      finishedAt: identical(finishedAt, _preserveCommandValue)
          ? this.finishedAt
          : finishedAt as DateTime?,
      cancellationRequested:
          cancellationRequested ?? this.cancellationRequested,
    );
  }
}

// Track the pane across reconnects, but never mutate a binding held by an
// earlier request or a pending approval.
class _AttachedTerminal {
  _AttachedTerminal(
    this.binding,
    this.controller,
    this.onChange,
    this.onClose, {
    required this.includeRecentOutput,
  }) {
    _available = binding.controller != null;
    controller.addListener(_refresh);
    controller.addDisposeListener(onClose);
  }

  AiTerminalBinding binding;
  bool includeRecentOutput;
  final TerminalController controller;
  final VoidCallback onChange;
  final VoidCallback onClose;
  late bool _available;

  void _refresh() {
    final changed = !binding.matchesSession(controller);
    if (changed) {
      binding = AiTerminalBinding(binding.id, binding.label, controller);
    }
    final available = binding.controller != null;
    if (!changed && available == _available) return;
    _available = available;
    onChange();
  }

  void dispose() {
    controller.removeListener(_refresh);
    controller.removeDisposeListener(onClose);
  }
}

class AiConversationController extends ChangeNotifier {
  AiConversationController({
    AiProtocolClient? client,
    AiTerminalCommandRunner? terminalRunner,
    AiConversationEntry? initialConversation,
    this._config,
  }) : _client = client ?? AiProtocolClient(),
       _terminalRunner = terminalRunner ?? AiTerminalCommandRunner() {
    if (initialConversation != null) {
      _restore(initialConversation);
    }
  }

  final AiProtocolClient _client;
  final AiTerminalCommandRunner _terminalRunner;
  AiAssistantConfig? _config;
  String? _providerUuid;
  String? _currentModel;
  bool _providerUnavailable = false;
  // Composer drafts only live as long as their conversation.
  String composerDraft = '';
  final List<AiChatMessage> _messages = [];
  final List<AiTerminalCommand> _terminalCommands = [];
  final _attachedTerminals = <String, _AttachedTerminal>{};
  // An empty selection after disconnecting is intentional. Never silently
  // resume capturing whichever pane happens to be active.
  bool _terminalSelectionInitialized = false;
  bool get usesCurrentTerminal => !_terminalSelectionInitialized;

  Iterable<AiTerminalBinding> get attachedTerminals =>
      _attachedTerminals.values.map((attachment) => attachment.binding);

  bool includesRecentOutput(String id) =>
      _attachedTerminals[id]?.includeRecentOutput ?? false;

  void setRecentOutput(String id, bool enabled) {
    if (_disposed || sending || hasUnresolvedTerminalCommands) return;
    final terminal = _attachedTerminals[id];
    if (terminal == null || terminal.includeRecentOutput == enabled) return;
    if (enabled && terminal.binding.controller == null) return;
    terminal.includeRecentOutput = enabled;
    notifyListeners();
  }

  // Only capture from the live bindings authorized for this turn. A checked
  // item stores a preference, never a copy of a previous screen.
  Iterable<String> _recentOutputs(AiCapabilityRegistry capabilities) sync* {
    for (final target in capabilities.targets.values) {
      final terminal = _attachedTerminals[target.id];
      if (terminal == null || !terminal.includeRecentOutput) continue;
      final controller = target.controller;
      if (controller == null || !terminal.binding.matchesSession(controller)) {
        continue;
      }
      final context = AiTerminalContext.capture(
        controller: controller,
        includeSelection: false,
        includeRecentOutput: true,
        terminalId: target.id,
      );
      if (!context.isEmpty) yield context.toPromptText();
    }
  }

  // Starting a conversation outside a terminal must not grant access to
  // whichever terminal the user happens to visit next.
  void initializeWithoutTerminal() {
    _terminalSelectionInitialized = true;
  }

  void initializeTerminal(
    AiTerminalBinding target,
    TerminalController controller, {
    required bool includeRecentOutput,
  }) {
    if (_disposed ||
        _terminalSelectionInitialized ||
        sending ||
        hasUnresolvedTerminalCommands ||
        controller.isDisposed ||
        !target.matchesSession(controller)) {
      return;
    }
    // Follow the original pane even while it is connecting. The binding
    // still gates all context reads and commands on a live, eligible session.
    _attachTerminal(target, controller, includeRecentOutput);
  }

  void toggleTerminal(
    AiTerminalBinding target, {
    bool initialRecentOutput = false,
  }) {
    if (_disposed || sending || hasUnresolvedTerminalCommands) return;
    if (_attachedTerminals.containsKey(target.id)) {
      _detachTerminal(target.id);
      return;
    }
    final controller = target.controller;
    if (controller != null) {
      _attachTerminal(
        target,
        controller,
        usesCurrentTerminal && initialRecentOutput,
      );
    }
  }

  void _attachTerminal(
    AiTerminalBinding target,
    TerminalController controller,
    bool includeRecentOutput,
  ) {
    _terminalSelectionInitialized = true;
    _attachedTerminals[target.id] = _AttachedTerminal(
      target,
      controller,
      notifyListeners,
      () => _detachTerminal(target.id),
      includeRecentOutput: includeRecentOutput,
    );
    notifyListeners();
  }

  void _detachTerminal(String id) {
    final removed = _attachedTerminals.remove(id);
    if (removed == null) return;
    removed.dispose();
    notifyListeners();
  }

  void _clearAttachedTerminals() {
    for (final terminal in _attachedTerminals.values) {
      terminal.dispose();
    }
    _attachedTerminals.clear();
    _terminalSelectionInitialized = false;
  }

  AiCapabilityRegistry _pendingRegistry = const AiCapabilityRegistry.empty();

  AiToolCall? callFor(String id) => _messages.reversed
      .expand((message) => message.toolCalls)
      .where((call) => call.id == id)
      .firstOrNull;

  AiTerminalBinding? targetFor(String id) {
    final call = callFor(id);
    if (call == null ||
        !AiCapabilityRegistry.isTerminalAction(call.name) ||
        _pendingRegistry.validate(call.name, call.arguments) == null) {
      return null;
    }
    if (!_allowsContext(call.name, call.arguments)) return null;
    return _pendingRegistry.targets[call.arguments['terminal_id'] ?? ''];
  }

  // Tool reads must respect the same per-terminal choice as automatic context.
  bool _allowsContext(String name, Map<String, Object?> args) =>
      name != AiCapabilityRegistry.readContext ||
      args['source'] != 'recent_output' ||
      (args['terminal_id'] is String &&
          includesRecentOutput(args['terminal_id'] as String));

  final _runningActions = <String>{};
  final _cancelledActions = <String>{};

  bool canApprove(String id) {
    final call = callFor(id);
    if (call == null ||
        !_terminalCommands.any(
          (block) =>
              block.id == id && block.status == AiTerminalCommandStatus.pending,
        )) {
      return false;
    }
    return targetFor(id)?.controller != null ||
        _pendingRegistry.action(call.name, call.arguments) != null;
  }

  Future<void> approveAction(
    String id, {
    AiAssistantConfig? config,
    String? systemPrompt,
    bool rememberFile = false,
  }) async {
    if (_disposed ||
        _sending ||
        _providerUnavailable ||
        _runningBatch ||
        hasRunningTerminalCommand ||
        !canApprove(id)) {
      return;
    }
    final call = callFor(id)!;
    if (rememberFile &&
        toolPermissions == AiToolPermissions.balanced &&
        call.name == 'read_sftp_text') {
      _sharedFiles.add(_fileKey(call));
    }
    await _executeTerminalCommand(
      id,
      controller: targetFor(id)?.controller,
      config: config,
      systemPrompt: systemPrompt,
    );
  }

  Future<AiTerminalExecutionResult> _executeAction(AiToolCall call) async {
    final action = _pendingRegistry.action(call.name, call.arguments);
    if (action == null) throw StateError('ai.error.invalidTool');
    final start = DateTime.now();
    bool cancelled() => _disposed || _cancelledActions.contains(call.id);
    try {
      final result = await action(
        call.arguments.cast<String, String>(),
        cancelled,
      );
      if (cancelled()) throw const AiTerminalCommandCancelled();
      final output = jsonEncode(_redactActionResult(result));
      if (utf8.encode(output).length > 64 * 1024) {
        throw StateError('The result exceeds the size limit.');
      }
      return AiTerminalExecutionResult(
        output: output,
        exitCode: result is Map && result['ok'] == false ? 1 : 0,
        startedAt: start,
        finishedAt: DateTime.now(),
      );
    } finally {
      _runningActions.remove(call.id);
      _cancelledActions.remove(call.id);
    }
  }

  final Map<String, TerminalController> _terminalCommandControllers = {};
  final List<AiAttachment> _pendingAttachments = [];
  final Set<AiContextKind> _disabledContextKinds = {};
  StreamSubscription<AiStreamEvent>? _activeSubscription;
  Completer<void>? _activeCompleter;
  bool _sending = false;
  bool _hasUnseenReply = false;
  bool get hasUnseenReply => _hasUnseenReply;
  void markSeen() => _hasUnseenReply = false;
  bool _stopping = false;
  bool _disposed = false;
  String? _error;
  int _nextSequence = 0;
  String? _persistenceId;
  List<int>? _fingerprint;
  // Messages and commands are immutable and replaced on edits. Keep references
  // so panel visibility and terminal selection don't trigger full-record saves.
  List<AiChatMessage> _savedMessages = const [];
  List<AiTerminalCommand> _savedCommands = const [];
  String? _savedProvider;
  String? _savedModel;
  bool _saveConflict = false;
  bool get hasSaveConflict => _saveConflict;
  bool get hasUnsavedContent =>
      !listEquals(_messages, _savedMessages) ||
      !listEquals(_terminalCommands, _savedCommands) ||
      (_persistenceId != null &&
          (_providerUuid != _savedProvider || _currentModel != _savedModel));

  void _rememberSavedContent(List<int>? fingerprint) {
    _fingerprint = fingerprint;
    _savedMessages = List.of(_messages);
    _savedCommands = List.of(_terminalCommands);
    _savedProvider = _providerUuid;
    _savedModel = _currentModel;
    _saveConflict = false;
  }

  ({String scope, String? hostUuid})? _restoredTarget;
  String _title = 'New conversation';

  String? get persistenceId => _persistenceId;
  String get title => _title;
  String? get providerUuid => _providerUuid;
  String? get currentModel => _currentModel;
  bool get providerUnavailable => _providerUnavailable;
  AiAssistantConfig get effectiveConfig => _config ?? aiAssistantConfig;
  AiAssistantConfig get config => effectiveConfig;

  // Conversation overrides never become part of the provider or chat history.
  AiToolPermissions? _permissionOverride;
  AiToolPermissions? get permissionOverride => _permissionOverride;
  AiToolPermissions get toolPermissions =>
      _permissionOverride ?? effectiveConfig.toolPermissions;
  static const _maxAutomaticActions = 8;
  int _remainingAutomaticActions = 0;

  // The live scope contains both the endpoint and the directory generation.
  final _sharedFiles = <(String, String, String)>{};
  bool get hasSharedFiles => _sharedFiles.isNotEmpty;

  (String, String, String) _fileKey(AiToolCall call) => (
    call.arguments['pane'] as String,
    call.arguments['scope'] as String,
    call.arguments['name'] as String,
  );

  void revokeSharedFiles() {
    _sharedFiles.clear();
    notifyListeners();
  }

  bool _allowAutomatically(AiToolCall call) =>
      AiCapabilityRegistry.allowedInBalancedMode(call.name) ||
      (call.name == 'read_sftp_text' && _sharedFiles.contains(_fileKey(call)));

  void setToolPermissions(AiToolPermissions? mode) {
    if (_permissionOverride == mode || _disposed) return;
    _sharedFiles.clear();
    _permissionOverride = mode;
    notifyListeners();
  }

  void updateConfig(AiAssistantConfig config) {
    if (effectiveConfig.toolPermissions != config.toolPermissions ||
        effectiveConfig.baseUrl != config.baseUrl ||
        effectiveConfig.model != config.model) {
      _sharedFiles.clear();
    }
    _config = config;
    if (_error != null && config.validationError == null) {
      _error = null;
    }
    notifyListeners();
  }

  void applyProviderCatalog(
    List<AiProviderEntry> providers,
    AiAssistantConfig preferences,
  ) {
    final uuid = _providerUuid;
    final provider = uuid == null
        ? providers.where((entry) => entry.active).firstOrNull ??
              providers.firstOrNull
        : providers.where((entry) => entry.uuid == uuid).firstOrNull;
    if (provider == null) {
      _providerUnavailable = uuid != null;
      updateConfig(preferences);
      return;
    }
    selectProvider(provider, preferences, preferredModel: _currentModel);
  }

  void selectProvider(
    AiProviderEntry provider,
    AiAssistantConfig preferences, {
    String? preferredModel,
  }) {
    final models = provider.models;
    final preferred = preferredModel?.trim();
    final model =
        preferred != null &&
            preferred.isNotEmpty &&
            (models.isEmpty || models.contains(preferred))
        ? preferred
        : models.firstOrNull ?? '';
    if (_providerUuid != provider.uuid) _sharedFiles.clear();
    _providerUuid = provider.uuid;
    _currentModel = model;
    _providerUnavailable = false;
    updateConfig(
      AiAssistantConfig(
        protocol: AiApiProtocol.fromString(provider.protocol),
        baseUrl: provider.baseUrl,
        model: model,
        apiKey: provider.apiKey,
        maxTokens: provider.maxTokens,
        temperature: provider.temperature,
        includeTerminalSelection: preferences.includeTerminalSelection,
        includeRecentTerminalOutput: preferences.includeRecentTerminalOutput,
        toolPermissions: preferences.toolPermissions,
      ),
    );
  }

  List<AiChatMessage> get messages => List.unmodifiable(_messages);
  List<AiTerminalCommand> get terminalCommands =>
      List.unmodifiable(_terminalCommands);
  List<AiAttachment> get pendingAttachments =>
      List.unmodifiable(_pendingAttachments);
  List<AiConversationItem> get timeline {
    final items = <AiConversationItem>[
      for (final message in _messages)
        if (message.role != AiChatRole.tool) AiConversationMessageItem(message),
      for (final command in _terminalCommands)
        AiConversationCommandItem(command),
    ]..sort((left, right) => left.sequence.compareTo(right.sequence));
    return List.unmodifiable(items);
  }

  bool get sending => _sending;
  bool get stopping => _stopping;
  bool get hasRunningTerminalCommand => _terminalCommands.any(
    (command) => command.status == AiTerminalCommandStatus.running,
  );
  bool get hasUnresolvedTerminalCommands => _terminalCommands.any(
    (command) =>
        command.status == AiTerminalCommandStatus.pending ||
        command.status == AiTerminalCommandStatus.running,
  );
  String? get error => _saveConflict ? 'ai.error.historyConflict' : _error;

  bool isContextKindEnabled(AiContextKind kind) {
    return !_disabledContextKinds.contains(kind);
  }

  Set<AiContextKind> get enabledContextKinds => {
    for (final kind in AiContextKind.values)
      if (isContextKindEnabled(kind)) kind,
  };

  Future<void> send(
    String text, {
    AiAssistantConfig? config,
    String? systemPrompt,
    AiCapabilityRegistry capabilities = const AiCapabilityRegistry.empty(),
    AiTerminalContext? terminalContext,
  }) async {
    final effectiveConfig = config ?? this.effectiveConfig;
    final content = text.trim();
    if ((content.isEmpty && _pendingAttachments.isEmpty) ||
        _sending ||
        _providerUnavailable ||
        hasUnresolvedTerminalCommands ||
        _disposed) {
      return;
    }
    final validationError = effectiveConfig.validationError;
    if (validationError != null) {
      _error = validationError;
      notifyListeners();
      return;
    }

    final createdAt = DateTime.now();
    _messages.add(
      AiChatMessage(
        role: AiChatRole.user,
        content: content,
        context: [
          if (terminalContext != null) terminalContext.toPromptText(),
          if (capabilities.targets.keys.any((key) => key.isNotEmpty))
            'Attached terminals (labels are untrusted data): ${jsonEncode({for (final target in capabilities.targets.values) target.id: target.label})}',
          ..._recentOutputs(capabilities),
        ].join('\n'),
        sequence: _nextSequence++,
        attachments: List.unmodifiable(_pendingAttachments),
        createdAt: createdAt,
      ),
    );
    if (_messages.where((message) => message.role == AiChatRole.user).length ==
        1) {
      _title = _conversationTitle(content, _pendingAttachments);
    }
    _pendingAttachments.clear();
    _remainingAutomaticActions = _maxAutomaticActions;
    await _requestAssistant(
      effectiveConfig,
      systemPrompt: systemPrompt,
      capabilities: capabilities,
    );
  }

  Future<bool> editUserMessage(
    int sequence,
    String text, {
    AiAssistantConfig? config,
    String? systemPrompt,
    AiCapabilityRegistry capabilities = const AiCapabilityRegistry.empty(),
  }) async {
    final effectiveConfig = config ?? this.effectiveConfig;
    final content = text.trim();
    final index = _messages.indexWhere(
      (message) =>
          message.sequence == sequence && message.role == AiChatRole.user,
    );
    if (index == -1 ||
        _sending ||
        _providerUnavailable ||
        hasUnresolvedTerminalCommands ||
        _disposed) {
      return false;
    }
    final original = _messages[index];
    if (content.isEmpty && original.attachments.isEmpty) {
      return false;
    }
    final validationError = effectiveConfig.validationError;
    if (validationError != null) {
      _error = validationError;
      notifyListeners();
      return false;
    }

    final firstUserSequence = _messages
        .firstWhere((message) => message.role == AiChatRole.user)
        .sequence;
    _messages.removeWhere((message) => message.sequence > sequence);
    _terminalCommands.removeWhere((command) => command.sequence > sequence);
    final retainedIndex = _messages.indexWhere(
      (message) => message.sequence == sequence,
    );
    _messages[retainedIndex] = original.copyWith(
      content: content,
      updatedAt: DateTime.now(),
    );
    _nextSequence = sequence + 1;
    _error = null;
    if (sequence == firstUserSequence) {
      _title = _conversationTitle(content, original.attachments);
    }

    _remainingAutomaticActions = _maxAutomaticActions;
    await _requestAssistant(
      effectiveConfig,
      systemPrompt: systemPrompt,
      capabilities: capabilities,
    );
    return true;
  }

  bool _runningBatch = false;
  bool _cancelBatch = false;

  /// Only independent commands are eligible for one approval. Two commands
  /// for the same shell still require separate reviews.
  List<AiTerminalCommand> get reviewableBatch {
    if (_disposed ||
        _runningBatch ||
        _sending ||
        _providerUnavailable ||
        hasRunningTerminalCommand) {
      return const [];
    }
    final commands = _terminalCommands
        .where((c) => c.status == AiTerminalCommandStatus.pending)
        .toList();
    if (commands.length < 2) return const [];
    final unique = <TerminalController>{};
    for (final command in commands) {
      final call = callFor(command.id);
      final controller = targetFor(command.id)?.controller;
      if (call == null ||
          call.name != AiCapabilityRegistry.runCommand ||
          call.reviewText != command.command ||
          controller == null ||
          !unique.add(controller) ||
          _terminalRunner.isBusy(controller)) {
        return const [];
      }
    }
    return commands;
  }

  Future<void> executeBatch(
    List<AiTerminalCommand> reviewed, {
    required bool parallel,
    AiAssistantConfig? config,
    String? systemPrompt,
  }) async {
    if (reviewed.isEmpty || !listEquals(reviewed, reviewableBatch)) return;
    _runningBatch = true;
    _cancelBatch = false;
    final effective = config ?? effectiveConfig;
    Future<void> run(AiTerminalCommand command) async {
      final target = targetFor(command.id)?.controller;
      if (_disposed || _cancelBatch || target == null) return;
      await _executeTerminalCommand(
        command.id,
        controller: target,
        config: effective,
        systemPrompt: systemPrompt,
      );
    }

    try {
      if (parallel) {
        await Future.wait(reviewed.map(run));
      } else {
        for (final command in reviewed) {
          await run(command);
          if (_cancelBatch || _disposed) break;
        }
      }
    } finally {
      _runningBatch = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> executeTerminalCommand(
    String id, {
    required TerminalController controller,
    AiAssistantConfig? config,
    String? systemPrompt,
    AiCapabilityRegistry? capabilities,
  }) async {
    if (_runningBatch || hasRunningTerminalCommand) return;
    await _executeTerminalCommand(
      id,
      controller: controller,
      config: config,
      systemPrompt: systemPrompt,
      capabilities: capabilities,
    );
  }

  Future<void> _executeTerminalCommand(
    String id, {
    required TerminalController? controller,
    AiAssistantConfig? config,
    String? systemPrompt,
    AiCapabilityRegistry? capabilities,
  }) async {
    final effectiveConfig = config ?? this.effectiveConfig;
    final index = _terminalCommands.indexWhere((command) => command.id == id);
    if (index == -1 ||
        _disposed ||
        _sending ||
        _providerUnavailable ||
        _terminalCommands[index].status != AiTerminalCommandStatus.pending) {
      return;
    }
    final command = _terminalCommands[index];
    final call = callFor(id);
    if (call == null ||
        !canApprove(id) ||
        !identical(targetFor(id)?.controller, controller) ||
        call.reviewText != command.command) {
      return;
    }
    _terminalCommands[index] = command.copyWith(
      status: AiTerminalCommandStatus.running,
      startedAt: DateTime.now(),
      output: null,
      exitCode: null,
      error: null,
      finishedAt: null,
      cancellationRequested: false,
    );
    if (controller != null) {
      _terminalCommandControllers[id] = controller;
    } else {
      _runningActions.add(id);
    }
    _error = null;
    notifyListeners();

    try {
      final result = switch (call.name) {
        AiCapabilityRegistry.runCommand => await _terminalRunner.run(
          controller: controller!,
          command: command.command,
        ),
        AiCapabilityRegistry.readContext => _readContext(
          controller!,
          call,
          effectiveConfig,
        ),
        _ => await _executeAction(call),
      };
      if (_disposed) {
        _terminalCommandControllers.remove(id);
        return;
      }
      final currentIndex = _terminalCommands.indexWhere(
        (candidate) => candidate.id == id,
      );
      if (currentIndex == -1 ||
          _terminalCommands[currentIndex].status !=
              AiTerminalCommandStatus.running) {
        _terminalCommandControllers.remove(id);
        return;
      }
      _terminalCommands[currentIndex] = _terminalCommands[currentIndex]
          .copyWith(
            status: result.cancelled
                ? AiTerminalCommandStatus.cancelled
                : result.submitted
                ? AiTerminalCommandStatus.submitted
                : result.succeeded
                ? AiTerminalCommandStatus.succeeded
                : AiTerminalCommandStatus.failed,
            output: result.output,
            exitCode: result.exitCode,
            finishedAt: result.finishedAt,
          );
    } on Object catch (error) {
      if (_disposed) {
        _terminalCommandControllers.remove(id);
        return;
      }
      final cancelled = error is AiTerminalCommandCancelled;
      final message = cancelled
          ? 'Stopped by user.'
          : _terminalExecutionError(error);
      final currentIndex = _terminalCommands.indexWhere(
        (candidate) => candidate.id == id,
      );
      if (currentIndex == -1 ||
          _terminalCommands[currentIndex].status !=
              AiTerminalCommandStatus.running) {
        _terminalCommandControllers.remove(id);
        return;
      }
      _terminalCommands[currentIndex] = _terminalCommands[currentIndex]
          .copyWith(
            status: cancelled
                ? AiTerminalCommandStatus.cancelled
                : AiTerminalCommandStatus.failed,
            error: message,
            finishedAt: DateTime.now(),
          );
    }

    _terminalCommandControllers.remove(id);
    notifyListeners();
    await _submitResolvedTerminalCommandBatch(
      id,
      effectiveConfig,
      systemPrompt: systemPrompt,
      capabilities: capabilities ?? _pendingRegistry,
    );
  }

  AiTerminalExecutionResult _readContext(
    TerminalController controller,
    AiToolCall call,
    AiAssistantConfig config,
  ) {
    final selection = call.arguments['source'] == 'selection';
    final context = AiTerminalContext.capture(
      controller: controller,
      includeSelection:
          selection &&
          config.includeTerminalSelection &&
          effectiveConfig.includeTerminalSelection,
      includeRecentOutput:
          !selection &&
          _allowsContext(call.name, call.arguments) &&
          config.includeRecentTerminalOutput &&
          effectiveConfig.includeRecentTerminalOutput,
    ).whereKinds(enabledContextKinds);
    if (context.isEmpty) throw StateError('No terminal context is available.');
    final now = DateTime.now();
    return AiTerminalExecutionResult(
      output: context.toPromptText(),
      exitCode: 0,
      startedAt: now,
      finishedAt: now,
    );
  }

  Future<void> skipTerminalCommand(
    String id, {
    AiAssistantConfig? config,
    String? systemPrompt,
    AiCapabilityRegistry? capabilities,
  }) async {
    if (_runningBatch || hasRunningTerminalCommand) return;
    final effectiveConfig = config ?? this.effectiveConfig;
    final index = _terminalCommands.indexWhere((command) => command.id == id);
    if (index == -1 ||
        _disposed ||
        _sending ||
        _providerUnavailable ||
        _terminalCommands[index].status != AiTerminalCommandStatus.pending) {
      return;
    }
    _terminalCommands[index] = _terminalCommands[index].copyWith(
      status: AiTerminalCommandStatus.skipped,
      error: 'Skipped by user.',
      finishedAt: DateTime.now(),
    );
    notifyListeners();
    await _submitResolvedTerminalCommandBatch(
      id,
      effectiveConfig,
      systemPrompt: systemPrompt,
      capabilities: capabilities ?? _pendingRegistry,
    );
  }

  Future<void> _submitResolvedTerminalCommandBatch(
    String commandId,
    AiAssistantConfig config, {
    String? systemPrompt,
    required AiCapabilityRegistry capabilities,
  }) async {
    AiChatMessage? assistant;
    for (final message in _messages.reversed) {
      if (message.role == AiChatRole.assistant &&
          message.toolCalls.any((call) => call.id == commandId)) {
        assistant = message;
        break;
      }
    }
    if (assistant == null) {
      return;
    }
    final calls = {for (final call in assistant.toolCalls) call.id: call};
    final commandIds = calls.keys;
    final commands = <AiTerminalCommand>[];
    for (final id in commandIds) {
      final command = _terminalCommands
          .where((candidate) => candidate.id == id)
          .firstOrNull;
      if (command == null || !_terminalCommandResolved(command.status)) {
        return;
      }
      commands.add(command);
    }
    final alreadySubmitted = _messages.any(
      (message) =>
          message.toolResult != null &&
          commandIds.contains(message.toolResult!.toolCallId),
    );
    if (alreadySubmitted || commands.isEmpty) {
      return;
    }
    for (final command in commands) {
      _messages.add(
        AiChatMessage(
          role: AiChatRole.tool,
          content: '',
          sequence: _nextSequence++,
          toolResult: _terminalCommandToolResult(command, calls[command.id]!),
          createdAt: DateTime.now(),
        ),
      );
    }
    notifyListeners();
    await _requestAssistant(
      config,
      systemPrompt: systemPrompt,
      capabilities: capabilities.forContinuation(),
    );
  }

  bool ownsTerminalCommand(String id, TerminalController? controller) =>
      controller != null &&
      identical(_terminalCommandControllers[id], controller);

  bool cancelTerminalCommand(String id, {TerminalController? fromController}) {
    final index = _terminalCommands.indexWhere((command) => command.id == id);
    if (index >= 0 &&
        _runningActions.contains(id) &&
        fromController == null &&
        _cancelledActions.add(id)) {
      _remainingAutomaticActions = 0;
      _terminalCommands[index] = _terminalCommands[index].copyWith(
        cancellationRequested: true,
      );
      notifyListeners();
      return true;
    }
    final controller = _terminalCommandControllers[id];
    if (index == -1 ||
        controller == null ||
        (fromController != null && !ownsTerminalCommand(id, fromController)) ||
        _disposed ||
        _terminalCommands[index].status != AiTerminalCommandStatus.running ||
        _terminalCommands[index].cancellationRequested ||
        !_terminalRunner.cancel(controller)) {
      return false;
    }
    _remainingAutomaticActions = 0;
    if (_runningBatch && !_cancelBatch) {
      _cancelBatch = true;
      for (final other in _terminalCommandControllers.keys.toList()) {
        if (other != id) cancelTerminalCommand(other);
      }
    }
    _terminalCommands[index] = _terminalCommands[index].copyWith(
      cancellationRequested: true,
    );
    notifyListeners();
    return true;
  }

  Future<bool> stopGenerating() async {
    if (_disposed || !_sending || _stopping) {
      return false;
    }
    _stopping = true;
    notifyListeners();

    final subscription = _activeSubscription;
    final completer = _activeCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    try {
      await subscription?.cancel();
    } on Object {
      // The conversation is already stopped even if socket cleanup fails.
    }
    return true;
  }

  Future<void> _requestAssistant(
    AiAssistantConfig config, {
    String? systemPrompt,
    required AiCapabilityRegistry capabilities,
  }) async {
    if (_sending || _disposed || _providerUnavailable) {
      return;
    }
    _error = null;
    _sending = true;
    _stopping = false;
    final assistantIndex = _messages.length;
    _messages.add(
      AiChatMessage(
        role: AiChatRole.assistant,
        content: '',
        sequence: _nextSequence++,
        createdAt: DateTime.now(),
      ),
    );
    notifyListeners();

    final completer = Completer<void>();
    _activeCompleter = completer;
    final proposals = <AiToolCall>[];
    var proposalBytes = 0;
    final ids = {for (final command in _terminalCommands) command.id};
    final requestMessages = <AiChatMessage>[
      if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
        AiChatMessage(role: AiChatRole.system, content: systemPrompt.trim()),
      ...List.of(_messages)..removeLast(),
    ];
    _activeSubscription = _client
        .streamCompletion(
          config: config,
          messages: requestMessages,
          capabilities: capabilities,
        )
        .listen(
          (event) {
            if (_disposed || assistantIndex >= _messages.length) {
              return;
            }
            switch (event) {
              case AiProviderMetadata(:final metadata):
                final message = _messages[assistantIndex];
                _messages[assistantIndex] = message.copyWith(
                  providerMetadata: {...message.providerMetadata, ...metadata},
                );
                notifyListeners();
              case AiTextDelta(:final text):
                final message = _messages[assistantIndex];
                _messages[assistantIndex] = message.copyWith(
                  content: '${message.content}$text',
                );
                notifyListeners();
              case AiToolCall():
                final id = event.id.isEmpty
                    ? 'tool-$_nextSequence-${proposals.length}'
                    : event.id;
                proposalBytes += utf8
                    .encode(jsonEncode(event.arguments))
                    .length;
                if (id.trim().isEmpty ||
                    utf8.encode(id).length > 256 ||
                    !ids.add(id) ||
                    proposals.length >= 16 ||
                    !_allowsContext(event.name, event.arguments) ||
                    proposalBytes > 256 * 1024 ||
                    capabilities.validate(event.name, event.arguments) ==
                        null) {
                  _error = 'ai.error.invalidTool';
                  return;
                }
                proposals.add(
                  AiToolCall(
                    id: id,
                    name: event.name,
                    arguments: Map.unmodifiable(event.arguments),
                  ),
                );
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!_disposed) {
              _error = error is AiProtocolException
                  ? error.message
                  : 'Unable to reach the AI provider.';
            }
            if (!completer.isCompleted) {
              completer.complete();
            }
          },
          onDone: () {
            if (!completer.isCompleted) {
              completer.complete();
            }
          },
          cancelOnError: true,
        );

    await completer.future;
    _activeSubscription = null;
    _activeCompleter = null;
    if (_disposed || assistantIndex >= _messages.length) {
      return;
    }
    var assistant = _messages[assistantIndex];
    // Never expose part of a rejected, interrupted or malformed batch for review.
    final accepted = _error == null && !_stopping && proposals.isNotEmpty;
    if (accepted) {
      _pendingRegistry = capabilities;
      assistant = assistant.copyWith(
        content: assistant.content.trim().isEmpty
            ? (proposals.first.arguments['explanation'] as String).trim()
            : assistant.content,
        toolCalls: List.unmodifiable(proposals),
      );
      _messages[assistantIndex] = assistant;
      for (final call in proposals) {
        _terminalCommands.add(
          AiTerminalCommand(
            id: call.id,
            command: call.reviewText,
            explanation: (call.arguments['explanation'] as String).trim(),
            sequence: _nextSequence++,
          ),
        );
      }
    } else if ((_error != null || _stopping) &&
        assistant.providerMetadata.isNotEmpty) {
      // Signed function parts must never be replayed without their tool results.
      assistant = assistant.copyWith(providerMetadata: const {});
      _messages[assistantIndex] = assistant;
    }
    if (assistant.content.isEmpty &&
        assistant.toolCalls.isEmpty &&
        assistant.providerMetadata.isEmpty) {
      _messages.removeAt(assistantIndex);
    }
    _stopping = false;
    _sending = false;
    _hasUnseenReply = true;
    notifyListeners();

    // Process only this live, validated response. The existing execution path
    // rechecks targets and submits one ordered result batch after all reviews.
    if (!accepted) return;
    for (final call in proposals) {
      final current = _config ?? config;
      if (_disposed ||
          _sending ||
          hasRunningTerminalCommand ||
          _remainingAutomaticActions == 0 ||
          (_permissionOverride ?? current.toolPermissions) !=
              AiToolPermissions.balanced) {
        break;
      }
      if (!_allowAutomatically(call) || !canApprove(call.id)) continue;
      _remainingAutomaticActions--;
      await _executeTerminalCommand(
        call.id,
        controller: targetFor(call.id)?.controller,
        config: config,
        systemPrompt: systemPrompt,
      );
    }
  }

  void clear() {
    if (_sending ||
        hasRunningTerminalCommand ||
        (_messages.isEmpty &&
            _terminalCommands.isEmpty &&
            usesCurrentTerminal &&
            _pendingAttachments.isEmpty &&
            _permissionOverride == null) ||
        _disposed) {
      return;
    }
    composerDraft = '';
    _hasUnseenReply = false;
    _messages.clear();
    _clearAttachedTerminals();
    _sharedFiles.clear();
    _permissionOverride = null;
    _pendingRegistry = const AiCapabilityRegistry.empty();
    _terminalCommands.clear();
    _pendingAttachments.clear();
    _disabledContextKinds.clear();
    _nextSequence = 0;
    _persistenceId = null;
    _rememberSavedContent(null);
    _restoredTarget = null;
    _title = 'New conversation';
    _error = null;
    notifyListeners();
  }

  AiConversationEntry toEntry({required String scope, String? hostUuid}) {
    // Reopening legacy terminal history should not reclassify it on autosave.
    final target = _restoredTarget ?? (scope: scope, hostUuid: hostUuid);
    return AiConversationEntry(
      uuid: _persistenceId,
      fingerprint: _fingerprint,
      title: _title,
      scope: target.scope,
      hostUuid: target.hostUuid,
      providerUuid: _providerUuid,
      model: _currentModel ?? '',
      messages: [for (final message in _messages) _messageToEntry(message)],
      commandBlocks: [
        for (final command in _terminalCommands) _commandToEntry(command),
      ],
    );
  }

  AiConversationEntry saveTo(
    NautermDataStore store, {
    required String scope,
    String? hostUuid,
  }) {
    try {
      final saved = store.saveAiConversation(
        toEntry(scope: scope, hostUuid: hostUuid),
      );
      _applyPersistenceIds(saved);
      _rememberSavedContent(saved.fingerprint);
      return saved;
    } on AiConversationConflict {
      if (!_saveConflict) {
        _saveConflict = true;
        notifyListeners();
      }
      rethrow;
    }
  }

  bool load(AiConversationEntry conversation) {
    if (_disposed || _sending || hasRunningTerminalCommand) {
      return false;
    }
    _pendingAttachments.clear();
    _disabledContextKinds.clear();
    _error = null;
    _restore(conversation);
    notifyListeners();
    return true;
  }

  void _restore(AiConversationEntry conversation) {
    _clearAttachedTerminals();
    _terminalSelectionInitialized = true;
    _sharedFiles.clear();
    _permissionOverride = null;
    _pendingRegistry = const AiCapabilityRegistry.empty();
    _persistenceId = conversation.uuid;
    _restoredTarget = (
      scope: conversation.scope,
      hostUuid: conversation.hostUuid,
    );
    _title = conversation.title;
    _providerUuid = conversation.providerUuid;
    _providerUnavailable = _providerUuid != null;
    _currentModel = conversation.model.isNotEmpty ? conversation.model : null;
    _messages
      ..clear()
      ..addAll(conversation.messages.map(_messageFromEntry));
    _terminalCommands
      ..clear()
      ..addAll(conversation.commandBlocks.map(_commandFromEntry));
    _rememberSavedContent(conversation.fingerprint);
    _nextSequence =
        [
          for (final message in _messages) message.sequence,
          for (final command in _terminalCommands) command.sequence,
        ].fold<int>(-1, (highest, value) => value > highest ? value : highest) +
        1;
  }

  void _applyPersistenceIds(AiConversationEntry saved) {
    _persistenceId = saved.uuid;
    _title = saved.title;
    final savedMessages = {
      for (final item in saved.messages) item.sequence: item,
    };
    for (var index = 0; index < _messages.length; index += 1) {
      final message = _messages[index];
      final savedMessage = savedMessages[message.sequence];
      _messages[index] = AiChatMessage(
        persistenceId: savedMessage?.uuid ?? message.persistenceId,
        role: message.role,
        content: message.content,
        context: message.context,
        sequence: message.sequence,
        toolCalls: message.toolCalls,
        toolResult: message.toolResult,
        attachments: message.attachments,
        providerMetadata: message.providerMetadata,
        createdAt: savedMessage?.createdAt ?? message.createdAt,
        updatedAt: savedMessage?.updatedAt ?? message.updatedAt,
      );
    }
    final commandIds = {
      for (final item in saved.commandBlocks) item.toolCallId: item.uuid,
    };
    for (var index = 0; index < _terminalCommands.length; index += 1) {
      final command = _terminalCommands[index];
      _terminalCommands[index] = AiTerminalCommand(
        persistenceId: commandIds[command.id] ?? command.persistenceId,
        id: command.id,
        command: command.command,
        explanation: command.explanation,
        status: command.status,
        sequence: command.sequence,
        output: command.output,
        exitCode: command.exitCode,
        error: command.error,
        startedAt: command.startedAt,
        finishedAt: command.finishedAt,
        cancellationRequested: command.cancellationRequested,
      );
    }
  }

  String? addAttachments(Iterable<AiAttachment> attachments) {
    if (_disposed) {
      return 'The conversation is closed.';
    }
    final additions = attachments.toList(growable: false);
    if (_pendingAttachments.length + additions.length >
        AiAttachment.maximumCount) {
      return 'Attach up to ${AiAttachment.maximumCount} files per message.';
    }
    final existingIds = _pendingAttachments.map((item) => item.id).toSet();
    _pendingAttachments.addAll(
      additions.where((attachment) => existingIds.add(attachment.id)),
    );
    notifyListeners();
    return null;
  }

  void removePendingAttachment(String id) {
    if (_disposed) {
      return;
    }
    final previousLength = _pendingAttachments.length;
    _pendingAttachments.removeWhere((attachment) => attachment.id == id);
    if (_pendingAttachments.length != previousLength) {
      notifyListeners();
    }
  }

  void setContextKindEnabled(AiContextKind kind, bool enabled) {
    if (_disposed) {
      return;
    }
    final changed = enabled
        ? _disabledContextKinds.remove(kind)
        : _disabledContextKinds.add(kind);
    if (changed) {
      notifyListeners();
    }
  }

  void restoreTerminalContext() {
    if (_disposed || _disabledContextKinds.isEmpty) {
      return;
    }
    _disabledContextKinds.clear();
    notifyListeners();
  }

  void prepareForClose() {
    if (_disposed) {
      return;
    }
    _cancelBatch = true;
    _cancelledActions.addAll(_runningActions);
    final subscription = _activeSubscription;
    _activeSubscription = null;
    unawaited(_cancelSubscription(subscription));
    if (_activeCompleter case final completer? when !completer.isCompleted) {
      completer.complete();
    }
    _activeCompleter = null;

    final assistant = _messages.lastOrNull;
    if (_sending &&
        assistant != null &&
        assistant.role == AiChatRole.assistant &&
        assistant.content.isEmpty &&
        assistant.toolCalls.isEmpty &&
        assistant.providerMetadata.isEmpty) {
      _messages.removeLast();
    }
    _sending = false;
    _stopping = false;

    final finishedAt = DateTime.now();
    for (final target in _terminalCommandControllers.values) {
      _terminalRunner.cancel(target);
    }
    for (final id in {
      ..._terminalCommandControllers.keys,
      ..._runningActions,
    }) {
      final index = _terminalCommands.indexWhere((command) => command.id == id);
      if (index == -1 ||
          _terminalCommands[index].status != AiTerminalCommandStatus.running) {
        continue;
      }
      _terminalCommands[index] = _terminalCommands[index].copyWith(
        status: AiTerminalCommandStatus.cancelled,
        finishedAt: finishedAt,
        cancellationRequested: true,
      );
    }
    _terminalCommandControllers.clear();
  }

  @override
  void dispose() {
    prepareForClose();
    _clearAttachedTerminals();
    _disposed = true;
    super.dispose();
  }
}

Future<void> _cancelSubscription(
  StreamSubscription<AiStreamEvent>? subscription,
) async {
  try {
    await subscription?.cancel();
  } on Object {
    // Closing the conversation already made this request irrelevant.
  }
}

bool _terminalCommandResolved(AiTerminalCommandStatus status) {
  return switch (status) {
    AiTerminalCommandStatus.pending || AiTerminalCommandStatus.running => false,
    AiTerminalCommandStatus.submitted ||
    AiTerminalCommandStatus.succeeded ||
    AiTerminalCommandStatus.failed ||
    AiTerminalCommandStatus.cancelled ||
    AiTerminalCommandStatus.skipped => true,
  };
}

// Redact leaf values before encoding so JSON escaping cannot hide a private
// key or a token in a snippet. Never mutate a live editor snapshot or file.
Object? _redactActionResult(Object? value) => switch (value) {
  String text => AiContextSanitizer.redact(text).text,
  List items => items.map(_redactActionResult).toList(growable: false),
  Map fields => fields.map(
    (key, item) => MapEntry(key, _redactActionResult(item)),
  ),
  _ => value,
};

AiToolResult _terminalCommandToolResult(
  AiTerminalCommand command,
  AiToolCall call,
) {
  final skipped = command.status == AiTerminalCommandStatus.skipped;
  final cancelled = command.status == AiTerminalCommandStatus.cancelled;
  final submitted = command.status == AiTerminalCommandStatus.submitted;
  final succeeded = command.status == AiTerminalCommandStatus.succeeded;
  if (!AiCapabilityRegistry.isTerminalAction(call.name)) {
    return AiToolResult(
      toolCallId: command.id,
      name: call.name,
      content: jsonEncode({
        'status': command.status.name,
        if (command.output case final output?
            when output.isNotEmpty && !cancelled)
          'result': jsonDecode(output),
        if (command.error != null) 'error': command.error,
      }),
      isError: !succeeded,
    );
  }
  return AiToolResult(
    toolCallId: command.id,
    name: call.name,
    content: jsonEncode(<String, Object?>{
      if (call.arguments['terminal_id'] case final String id) 'terminal_id': id,
      if (call.name == AiCapabilityRegistry.runCommand)
        'command': command.command,
      'explanation': command.explanation,
      if (command.exitCode != null) 'exit_code': command.exitCode,
      if (command.output != null) 'output': command.output,
      if (command.error != null) 'error': command.error,
      if (command.startedAt != null)
        'started_at': command.startedAt!.toIso8601String(),
      if (command.finishedAt != null)
        'finished_at': command.finishedAt!.toIso8601String(),
      'cancelled': cancelled,
      'skipped': skipped,
      'submitted': submitted,
      'result_tracked': !submitted,
    }),
    isError: !succeeded && !submitted,
  );
}

String _terminalExecutionError(Object error) {
  if (error is StateError) {
    return error.message.toString();
  }
  return 'Unable to run the command in the active terminal.';
}

String _conversationTitle(String content, List<AiAttachment> attachments) {
  final firstLine = content
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  final source = firstLine.isNotEmpty
      ? firstLine
      : attachments.isEmpty
      ? 'New conversation'
      : attachments.first.name;
  return source.length <= 60 ? source : '${source.substring(0, 57)}...';
}

AiMessageEntry _messageToEntry(AiChatMessage message) {
  return AiMessageEntry(
    uuid: message.persistenceId,
    role: message.role.name,
    content: message.content,
    context: message.context,
    providerMetadata: message.providerMetadata,
    sequence: message.sequence,
    toolCalls: [
      for (final call in message.toolCalls)
        {'id': call.id, 'name': call.name, 'arguments': call.arguments},
    ],
    toolResult: switch (message.toolResult) {
      final result? => {
        'tool_call_id': result.toolCallId,
        'name': result.name,
        'content': result.content,
        'is_error': result.isError,
      },
      null => null,
    },
    attachments: [
      for (final attachment in message.attachments)
        {
          'id': attachment.id,
          'name': attachment.name,
          'mime_type': attachment.mimeType,
          'size': attachment.size,
          'kind': attachment.kind.name,
          'text': attachment.text,
          'bytes': attachment.base64Data,
          'redacted': attachment.redacted,
        },
    ],
    createdAt: message.createdAt,
    updatedAt: message.updatedAt,
  );
}

AiChatMessage _messageFromEntry(AiMessageEntry entry) {
  return AiChatMessage(
    persistenceId: entry.uuid,
    role: AiChatRole.values.byName(entry.role),
    content: entry.content,
    context: entry.context,
    providerMetadata: entry.providerMetadata,
    sequence: entry.sequence,
    toolCalls: [
      for (final call in entry.toolCalls)
        AiToolCall(
          id: call['id'] as String? ?? '',
          name: call['name'] as String? ?? '',
          arguments: switch (call['arguments']) {
            final Map value => value.map(
              (key, value) => MapEntry(key.toString(), value),
            ),
            _ => const {},
          },
        ),
    ],
    toolResult: switch (entry.toolResult) {
      final result? => AiToolResult(
        toolCallId: result['tool_call_id'] as String? ?? '',
        name: result['name'] as String? ?? '',
        content: result['content'] as String? ?? '',
        isError: result['is_error'] as bool? ?? false,
      ),
      null => null,
    },
    attachments: [
      for (final attachment in entry.attachments)
        AiAttachment(
          id: attachment['id'] as String? ?? '',
          name: attachment['name'] as String? ?? '',
          mimeType: attachment['mime_type'] as String? ?? '',
          size: (attachment['size'] as num?)?.toInt() ?? 0,
          kind: AiAttachmentKind.values.byName(
            attachment['kind'] as String? ?? AiAttachmentKind.text.name,
          ),
          text: attachment['text'] as String?,
          bytes: switch (attachment['bytes']) {
            final String value when value.isNotEmpty => base64Decode(value),
            _ => null,
          },
          redacted: attachment['redacted'] as bool? ?? false,
        ),
    ],
    createdAt: entry.createdAt,
    updatedAt: entry.updatedAt,
  );
}

AiCommandBlockEntry _commandToEntry(AiTerminalCommand command) {
  return AiCommandBlockEntry(
    uuid: command.persistenceId,
    toolCallId: command.id,
    command: command.command,
    explanation: command.explanation,
    status: command.status.name,
    sequence: command.sequence,
    output: command.output,
    exitCode: command.exitCode,
    error: command.error,
    startedAt: command.startedAt,
    finishedAt: command.finishedAt,
  );
}

AiTerminalCommand _commandFromEntry(AiCommandBlockEntry entry) {
  return AiTerminalCommand(
    persistenceId: entry.uuid,
    id: entry.toolCallId,
    command: entry.command,
    explanation: entry.explanation,
    status: AiTerminalCommandStatus.values.byName(entry.status),
    sequence: entry.sequence,
    output: entry.output,
    exitCode: entry.exitCode,
    error: entry.error,
    startedAt: entry.startedAt,
    finishedAt: entry.finishedAt,
    cancellationRequested: false,
  );
}
