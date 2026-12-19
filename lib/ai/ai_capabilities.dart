import 'dart:convert';

import 'package:flutter/services.dart';

import '../terminal/terminal_controller.dart';
import 'ai_config.dart';

/// Live bindings are never persisted. Reopening a chat cannot grant access
/// to a different terminal with the same title or index.
class AiTerminalBinding {
  AiTerminalBinding(this.id, this.label, TerminalController controller)
    : _terminal = WeakReference(controller),
      _session = controller.nativeSessionId,
      _generation = controller.connectionGeneration;

  final String id;
  final String label;
  String get displayName => label.isEmpty ? id : '$label · $id';
  final WeakReference<TerminalController> _terminal;
  final int? _session;
  final int _generation;

  bool matchesSession(TerminalController controller) =>
      identical(controller, _terminal.target) &&
      controller.nativeSessionId == _session &&
      controller.connectionGeneration == _generation;

  TerminalController? get controller {
    final target = _terminal.target;
    if (target == null ||
        target.isDisposed ||
        !matchesSession(target) ||
        target.connectionStatus.phase != TerminalConnectionPhase.connected ||
        !target.snapshot.inputEchoEnabled ||
        target.snapshot.alternateScreen) {
      return null;
    }
    return target;
  }
}

enum AiCapabilityEffect { read, draft, execute, write }

/// Only explicitly registered handlers can receive approved application actions.
/// A snapshot is never reconstructed from model output or conversation history.
typedef AiActionHandler = Future<Object?> Function(
  Map<String, String> arguments,
  bool Function() cancelled,
);

/// One snapshot per model request. The protocol adapter and the approval
/// pipeline must use the same snapshot even if the user switches panes.
class AiCapabilityRegistry {
  const AiCapabilityRegistry.empty()
    : _tools = const {},
      targets = const {},
      _handlers = const {};

  AiCapabilityRegistry._(
    Map<String, Map<String, dynamic>> tools, [
    Map<String, AiTerminalBinding> terminals = const {},
    Map<String, AiActionHandler> handlers = const {},
  ]) : _tools = Map.unmodifiable(tools),
       targets = Map.unmodifiable(terminals),
       _handlers = Map.unmodifiable(handlers);

  static const asset = 'assets/config/ai-capabilities.json';
  static const runCommand = 'run_terminal_command';
  static const readContext = 'read_terminal_context';

  final Map<String, AiTerminalBinding> targets;
  final Map<String, AiActionHandler> _handlers;

  AiCapabilityRegistry withActions(Map<String, AiActionHandler> actions) {
    if (actions.isEmpty) return this;
    final tools = Map.of(_tools);
    for (final name in actions.keys) {
      if (isTerminalAction(name) || !_catalog.containsKey(name)) {
        throw ArgumentError.value(name);
      }
      tools[name] = _schema(name);
    }
    return AiCapabilityRegistry._(tools, targets, {..._handlers, ...actions});
  }

  static bool isTerminalAction(String name) =>
      name == runCommand || name == readContext;
  static String? labelKey(String name) {
    if (!_loaded) return null;
    return _catalog[name]?['label_key'] as String?;
  }

  static bool allowedInBalancedMode(String name) =>
      _loaded && _catalog[name]?['balanced'] == true;

  static AiCapabilityEffect? effect(String name) {
    if (!_loaded || !_catalog.containsKey(name)) return null;
    return AiCapabilityEffect.values.byName(_catalog[name]['effect'] as String);
  }

  AiActionHandler? action(String name, Map<String, Object?> args) =>
      validate(name, args) == null ? null : _handlers[name];

  static late final Map<String, dynamic> _catalog;
  static Future<void>? _loading;
  static bool _loaded = false;
  static bool get ready => _loaded;
  final Map<String, Map<String, dynamic>> _tools;

  static Future<void> load() async {
    if (_loaded) return;
    await (_loading ??= rootBundle
        .loadString(asset)
        .then(initialize)
        .whenComplete(() => _loading = null));
  }

  static void initialize(String data) {
    if (_loaded) return;
    _catalog = jsonDecode(data) as Map<String, dynamic>;
    // Both entry points edit the same fields. Only an already open draft
    // needs a token from a previous inspection.
    final patch = _schema('update_workspace_draft')['properties'] as Map;
    patch.remove('draft_token');
    (_catalog['open_workspace_editor']['parameters']['properties'] as Map)
        .addAll(patch);
    _loaded = true;
  }

  static Map<String, dynamic> _schema(String name) =>
      jsonDecode(jsonEncode(_catalog[name]['parameters']))
          as Map<String, dynamic>;

  factory AiCapabilityRegistry.currentTerminal([TerminalController? terminal]) {
    final parameters = _schema(runCommand);
    (parameters['properties'] as Map).remove('terminal_id');
    return AiCapabilityRegistry._(
      {runCommand: parameters},
      {if (terminal != null) '': AiTerminalBinding('', '', terminal)},
    );
  }

  factory AiCapabilityRegistry.attachedTerminals(
    Iterable<AiTerminalBinding> terminals, {
    required bool selection,
    required bool recentOutput,
  }) {
    final available = {
      for (final terminal in terminals)
        if (terminal.controller != null) terminal.id: terminal,
    };
    final targets = available.keys.toList(growable: false);
    if (targets.isEmpty) return const AiCapabilityRegistry.empty();
    final sources = [
      if (selection) 'selection',
      if (recentOutput) 'recent_output',
    ];
    final command = _schema(runCommand);
    command['properties']['terminal_id']['enum'] = targets;
    (command['required'] as List).add('terminal_id');
    final tools = {runCommand: command};
    if (sources.isNotEmpty) {
      final read = _schema(readContext);
      read['properties']['terminal_id']['enum'] = targets;
      read['properties']['source']['enum'] = sources;
      tools[readContext] = read;
    }
    return AiCapabilityRegistry._(tools, available);
  }

  /// A tool result can start a new request after a pane has closed. Keep
  /// only original live targets, never a replacement or the now-active pane.
  AiCapabilityRegistry forContinuation() {
    if (targets.values.every((target) => target.controller != null)) {
      return this;
    }
    final sources =
        _tools[readContext]?['properties']['source']['enum'] as List?;
    return AiCapabilityRegistry.attachedTerminals(
      targets.values,
      selection: sources?.contains('selection') ?? false,
      recentOutput: sources?.contains('recent_output') ?? false,
    ).withActions(_handlers);
  }

  bool get isEmpty => _tools.isEmpty;

  List<Map<String, dynamic>> definitions(AiApiProtocol protocol) {
    if (isEmpty) return const [];
    final functions = [
      for (final entry in _tools.entries)
        <String, dynamic>{
          'name': entry.key,
          'description': _catalog[entry.key]['description'],
          if (protocol == AiApiProtocol.anthropic)
            'input_schema': entry.value
          else
            'parameters': entry.value,
        },
    ];
    return switch (protocol) {
      AiApiProtocol.anthropic => functions,
      AiApiProtocol.google => [
        {'functionDeclarations': functions},
      ],
      AiApiProtocol.openAi || AiApiProtocol.ollama => [
        for (final function in functions)
          {'type': 'function', 'function': function},
      ],
    };
  }

  /// Only closed objects with string arguments are supported. An unknown
  /// schema or a provider-supplied field must not gain access to other tools.
  AiCapabilityEffect? validate(String name, Map<String, Object?> arguments) {
    final schema = _tools[name];
    if (schema == null) return null;
    if (name == 'open_workspace_editor' &&
        arguments.containsKey('resource_id') ==
            arguments.containsKey('resource_name')) {
      return null;
    }
    final required = (schema['required'] as List).cast<String>();
    if (!required.every(arguments.containsKey)) return null;
    for (final entry in arguments.entries) {
      final field = schema['properties'][entry.key];
      final value = entry.value;
      if (field == null ||
          field['type'] != 'string' ||
          value is! String ||
          // An empty previous file is distinct from a request to create it.
          (entry.key != 'before' && value.trim().isEmpty) ||
          utf8.encode(value).length > 65536 ||
          value.replaceAll('\r\n', '\n').contains(_controls) ||
          (field['enum'] is List && !(field['enum'] as List).contains(value))) {
        return null;
      }
    }
    return AiCapabilityEffect.values.byName(_catalog[name]['effect'] as String);
  }

  static final _controls = RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]');
}
